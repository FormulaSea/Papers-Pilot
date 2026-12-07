import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'api.dart';
import 'local_analytics.dart';
import 'offline_store.dart';

/// User-configurable notification toggles (always gentle; no aggressiveness tiers).
class NotificationPrefs {
  final bool enabled;
  final bool aiCoachArtifacts;
  final bool streakReminder;
  final bool flashcardReminders;
  final bool examBriefing;
  final int reminderHour;
  final int reminderMinute;
  final int morningHour;
  final int morningMinute;

  const NotificationPrefs({
    this.enabled = true,
    this.aiCoachArtifacts = true,
    this.streakReminder = true,
    this.flashcardReminders = true,
    this.examBriefing = true,
    this.reminderHour = 19,
    this.reminderMinute = 30,
    this.morningHour = 8,
    this.morningMinute = 15,
  });

  NotificationPrefs copyWith({
    bool? enabled,
    bool? aiCoachArtifacts,
    bool? streakReminder,
    bool? flashcardReminders,
    bool? examBriefing,
    int? reminderHour,
    int? reminderMinute,
    int? morningHour,
    int? morningMinute,
  }) =>
      NotificationPrefs(
        enabled: enabled ?? this.enabled,
        aiCoachArtifacts: aiCoachArtifacts ?? this.aiCoachArtifacts,
        streakReminder: streakReminder ?? this.streakReminder,
        flashcardReminders: flashcardReminders ?? this.flashcardReminders,
        examBriefing: examBriefing ?? this.examBriefing,
        reminderHour: reminderHour ?? this.reminderHour,
        reminderMinute: reminderMinute ?? this.reminderMinute,
        morningHour: morningHour ?? this.morningHour,
        morningMinute: morningMinute ?? this.morningMinute,
      );

  factory NotificationPrefs.fromJson(Map<String, dynamic> m) => NotificationPrefs(
        enabled: m['enabled'] == null ? true : m['enabled'] == true,
        aiCoachArtifacts: m['ai_coach_artifacts'] == null ? true : m['ai_coach_artifacts'] == true,
        streakReminder: m['streak_reminder'] == null ? true : m['streak_reminder'] == true,
        flashcardReminders: m['flashcard_reminders'] == null ? true : m['flashcard_reminders'] == true,
        examBriefing: m['exam_briefing'] == null ? true : m['exam_briefing'] == true,
        reminderHour: ((m['reminder_hour'] as num?)?.toInt() ?? 19).clamp(0, 23),
        reminderMinute: ((m['reminder_minute'] as num?)?.toInt() ?? 30).clamp(0, 59),
        morningHour: ((m['morning_hour'] as num?)?.toInt() ?? 8).clamp(0, 23),
        morningMinute: ((m['morning_minute'] as num?)?.toInt() ?? 15).clamp(0, 59),
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'ai_coach_artifacts': aiCoachArtifacts,
        'streak_reminder': streakReminder,
        'flashcard_reminders': flashcardReminders,
        'exam_briefing': examBriefing,
        'reminder_hour': reminderHour,
        'reminder_minute': reminderMinute,
        'morning_hour': morningHour,
        'morning_minute': morningMinute,
      };

  String get formattedTime =>
      '${reminderHour.toString().padLeft(2, '0')}:${reminderMinute.toString().padLeft(2, '0')}';

  String get formattedMorningTime =>
      '${morningHour.toString().padLeft(2, '0')}:${morningMinute.toString().padLeft(2, '0')}';

  String get scheduleSummary {
    if (!enabled) return 'Off';
    final times = <String>[
      if (examBriefing) formattedMorningTime,
      if (streakReminder) formattedTime,
    ];
    if (times.isEmpty) return flashcardReminders ? 'Due flashcards only' : 'No daily reminders set';
    return 'Daily at ${times.join(' & ')}';
  }
}

/// Manages calm, gentle Android notifications:
/// - Online: dynamically written by PaperPilot Cloud AI from live student progress
///   (`GET /api/notifications/coach`) — never static repetitive text pools.
/// - Offline: falls back cleanly to a single simple reminder.
class NotificationService extends ChangeNotifier {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  static const _kPrefsKey = 'pp_notif_prefs_v1';
  static const _kLastCoachCheck = 'pp_last_coach_check_ms';
  static const _kCachedAiDaily = 'pp_ai_daily_copy_v1';
  static const _kCachedAiMorning = 'pp_ai_morning_copy_v1';
  static const _kCachedAiDailySlots = 'pp_ai_daily_slots_v1';
  static const _kCachedAiMorningSlots = 'pp_ai_morning_slots_v1';
  static const _kOfflineLastIdx = 'pp_offline_notif_idx_v1';

  static const _kChannelCoach = 'pp_cloud_ai_coach';
  static const _kChannelReminder = 'pp_gentle_reminder';
  static const _kChannelBriefing = 'pp_exam_briefing';

  static const _idDailyBase = 4100; // 4101..4107 (7-day rolling autonomous daily schedule)
  static const _idMorningBase = 4200; // 4201..4207 (7-day rolling autonomous morning schedule)
  static const _idCloudCoachBase = 4300;
  static const _kHorizonDays = 7;

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  static const MethodChannel _powerChannel = MethodChannel('org.paperpilot/device_power');
  bool _initialized = false;
  bool _rescheduling = false;
  bool _rescheduleAgain = false;
  bool permissionGranted = true;
  bool exactAlarmsGranted = true;
  bool batteryUnrestricted = true;
  bool isXiaomiDevice = false;
  int scheduledCount = 0;
  NotificationPrefs prefs = const NotificationPrefs();
  Map<String, dynamic>? lastCloudCoachData;

  (String, String)? _aiDailyCopy;
  (String, String)? _aiMorningCopy;
  List<(String, String)> _aiDailySlots = [];
  List<(String, String)> _aiMorningSlots = [];

  Future<void> init() async {
    if (_initialized) return;
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_kPrefsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        prefs = NotificationPrefs.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      } catch (_) {}
    }
    _aiDailyCopy = _decodePair(sp.getString(_kCachedAiDaily));
    _aiMorningCopy = _decodePair(sp.getString(_kCachedAiMorning));
    _aiDailySlots = _decodePairList(sp.getString(_kCachedAiDailySlots));
    _aiMorningSlots = _decodePairList(sp.getString(_kCachedAiMorningSlots));

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        tzdata.initializeTimeZones();
        _configureLocalTimezone(DateTime.now().timeZoneOffset.inMinutes);

        const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
        const darwinInit = DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        );
        const initSettings = InitializationSettings(android: androidInit, iOS: darwinInit);
        await _plugin.initialize(initSettings);

        final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        if (androidImpl != null) {
          final granted = await androidImpl.areNotificationsEnabled();
          if (granted != null) permissionGranted = granted;
          final exact = await androidImpl.canScheduleExactNotifications();
          if (exact != null) exactAlarmsGranted = exact;
        }
        await refreshDevicePowerState();
        _initialized = true;
        if (prefs.enabled) {
          unawaited(rescheduleAll());
        }
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> refreshDevicePowerState() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (androidImpl != null) {
        final granted = await androidImpl.areNotificationsEnabled();
        if (granted != null) permissionGranted = granted;
        final exact = await androidImpl.canScheduleExactNotifications();
        if (exact != null) exactAlarmsGranted = exact;
      }
    } catch (_) {}
    try {
      final mfg = ((await _powerChannel.invokeMethod<String>('deviceManufacturer')) ?? '').toLowerCase();
      isXiaomiDevice = mfg.contains('xiaomi') || mfg.contains('redmi') || mfg.contains('poco');
    } catch (_) {}
    try {
      final ignoring = await _powerChannel.invokeMethod<bool>('isIgnoringBatteryOptimizations');
      if (ignoring != null) batteryUnrestricted = ignoring;
    } catch (_) {}
    notifyListeners();
  }

  Future<bool> requestExactAlarms() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      final ok = await androidImpl?.requestExactAlarmsPermission();
      if (ok != null) exactAlarmsGranted = ok;
      await refreshDevicePowerState();
      if (prefs.enabled) await rescheduleAll();
      return exactAlarmsGranted;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestBatteryUnrestricted() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _powerChannel.invokeMethod<bool>('requestIgnoreBatteryOptimizations');
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await refreshDevicePowerState();
  }

  Future<void> openAutostartSettings() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _powerChannel.invokeMethod<bool>('openMiuiAutostart');
    } catch (_) {}
  }

  Future<AndroidScheduleMode> _zonedScheduleReliable({
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime when,
    required NotificationDetails details,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    // Xiaomi HyperOS / MIUI aggressively drops inexact alarms in background.
    // Use alarmClock on Xiaomi (never throttled by MIUI PowerKeeper) and exactAllowWhileIdle elsewhere,
    // falling back cleanly if exact alarm permission is denied.
    final candidates = <AndroidScheduleMode>[
      if (isXiaomiDevice && exactAlarmsGranted) AndroidScheduleMode.alarmClock,
      if (exactAlarmsGranted) AndroidScheduleMode.exactAllowWhileIdle,
      AndroidScheduleMode.inexactAllowWhileIdle,
    ];
    for (final mode in candidates) {
      try {
        await _plugin.zonedSchedule(
          id,
          title,
          body,
          when,
          details,
          androidScheduleMode: mode,
          uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: matchDateTimeComponents,
        );
        return mode;
      } catch (_) {}
    }
    return AndroidScheduleMode.inexactAllowWhileIdle;
  }

  static (String, String)? _decodePair(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final m = jsonDecode(raw);
      if (m is Map) {
        final t = '${m['title'] ?? ''}'.trim();
        final b = '${m['body'] ?? ''}'.trim();
        if (t.isNotEmpty && b.isNotEmpty) return (t, b);
      }
    } catch (_) {}
    return null;
  }

  static List<(String, String)> _decodePairList(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw);
      if (list is List) {
        final out = <(String, String)>[];
        for (final item in list) {
          if (item is Map) {
            final t = '${item['title'] ?? ''}'.trim();
            final b = '${item['body'] ?? ''}'.trim();
            if (t.isNotEmpty && b.isNotEmpty) out.add((t, b));
          }
        }
        return out;
      }
    } catch (_) {}
    return [];
  }

  void _configureLocalTimezone(int offsetMinutes) {
    try {
      final targetMs = offsetMinutes * 60 * 1000;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      // Prefer canonical non-DST / high-population IANA zones first so offsets like UTC+3 (Türkiye)
      // never pick an unrelated zone with different DST rules.
      const preferredByOffset = <int, List<String>>{
        0: ['UTC', 'Europe/London'],
        60: ['Europe/Berlin', 'Europe/Paris'],
        120: ['Europe/Athens', 'Africa/Cairo'],
        180: ['Europe/Istanbul', 'Asia/Riyadh'],
        240: ['Asia/Dubai'],
        330: ['Asia/Kolkata'],
        480: ['Asia/Singapore', 'Asia/Hong_Kong'],
        540: ['Asia/Tokyo'],
        -300: ['America/New_York'],
        -240: ['America/New_York'],
        -480: ['America/Los_Angeles'],
        -420: ['America/Los_Angeles'],
      };
      for (final name in (preferredByOffset[offsetMinutes] ?? const <String>[])) {
        final loc = tz.timeZoneDatabase.locations[name];
        if (loc != null && loc.timeZone(nowMs).offset == targetMs) {
          tz.setLocalLocation(loc);
          return;
        }
      }
      // Fallback: match any real IANA timezone whose actual current offset equals device offset.
      for (final loc in tz.timeZoneDatabase.locations.values) {
        if (loc.timeZone(nowMs).offset == targetMs) {
          tz.setLocalLocation(loc);
          return;
        }
      }
    } catch (_) {}
    tz.setLocalLocation(tz.UTC);
  }

  Future<bool> requestPermission() async {
    if (kIsWeb) return true;
    try {
      if (Platform.isAndroid) {
        final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        final ok = await androidImpl?.requestNotificationsPermission();
        permissionGranted = ok ?? true;
        notifyListeners();
        return permissionGranted;
      }
      if (Platform.isIOS) {
        final iosImpl = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
        final ok = await iosImpl?.requestPermissions(alert: true, badge: true, sound: true);
        permissionGranted = ok ?? true;
        notifyListeners();
        return permissionGranted;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> updatePrefs(NotificationPrefs next) async {
    prefs = next;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kPrefsKey, jsonEncode(next.toJson()));
    } catch (_) {}
    if (next.enabled) {
      await requestPermission();
      await rescheduleAll();
    } else {
      await cancelAll();
    }
    notifyListeners();
  }

  Future<void> cancelAll() async {
    _aiDailyCopy = null;
    _aiMorningCopy = null;
    _aiDailySlots = [];
    _aiMorningSlots = [];
    scheduledCount = 0;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.remove(_kCachedAiDaily);
      await sp.remove(_kCachedAiMorning);
      await sp.remove(_kCachedAiDailySlots);
      await sp.remove(_kCachedAiMorningSlots);
      await sp.remove(_kLastCoachCheck);
    } catch (_) {}
    if (_initialized) {
      try {
        await _plugin.cancelAll();
      } catch (_) {}
    }
    notifyListeners();
  }

  tz.TZDateTime _nextInstanceOf(int hour, int minute) {
    final now = tz.TZDateTime.now(tz.local);
    var scheduled = tz.TZDateTime(tz.local, now.year, now.month, now.day, hour.clamp(0, 23), minute.clamp(0, 59));
    if (!scheduled.isAfter(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }
    return scheduled;
  }

  /// Builds a rich, warm, Duolingo-style gentle offline reminder that directly calls the
  /// student by first name and weaves in their real local vault topic/streak/mistakes.
  /// Never repeats the same entry back-to-back.
  static ((String, String), int) pickOfflineReminder({
    required String firstName,
    String weakTopic = '',
    String weakSubject = '',
    int mistakes = 0,
    int dueCards = 0,
    int streak = 0,
    bool morning = false,
    int lastIndex = -1,
    int? seed,
  }) {
    final name = firstName.trim();
    final hi = name.isNotEmpty ? 'Hey $name' : 'Hey there';
    final call = name.isNotEmpty ? '$name, ' : '';
    final callCap = name.isNotEmpty ? name : 'Quick check-in';
    final topic = weakTopic.trim();
    final subj = weakSubject.trim();

    final pool = <(String, String)>[];
    if (morning) {
      if (topic.isNotEmpty) {
        pool.add((
          'Morning, ${name.isNotEmpty ? name : 'pilot'} — quick game plan',
          'Today\'s easiest win: 10 calm minutes on $topic before the day gets noisy.',
        ));
        pool.add((
          'Good morning${name.isNotEmpty ? ', $name' : ''}',
          'A tiny warm-up on $topic sets the tone for the whole day.',
        ));
      }
      if (subj.isNotEmpty) {
        pool.add((
          '$hi, coffee + one question?',
          'Your offline vault has $subj ready whenever you get a quiet 5 minutes.',
        ));
      }
      if (mistakes > 0) {
        pool.add((
          'Rise and shine${name.isNotEmpty ? ', $name' : ''}',
          '$mistakes flagged mistake${mistakes == 1 ? '' : 's'} from your vault ${mistakes == 1 ? 'is' : 'are'} ready for a calm rematch today.',
        ));
      }
      if (dueCards > 0) {
        pool.add((
          '$hi, today\'s gentle focus',
          'Start light with $dueCards flashcard${dueCards == 1 ? '' : 's'} before class.',
        ));
      }
      pool.add((
        'Morning check-in${name.isNotEmpty ? ', $name' : ''}',
        'Five focused minutes this morning beats cramming the night before mocks.',
      ));
      pool.add((
        '$hi, fresh day ahead',
        'Pick one small topic in your offline vault and knock out an early win.',
      ));
    } else {
      if (topic.isNotEmpty) {
        pool.add((
          '$hi, your desk misses you',
          '5 minutes on $topic beats pretending it isn\'t on the exam.',
        ));
        pool.add((
          '${call}future exam-day you called',
          'Said thanks in advance for reviewing $topic tonight.',
        ));
        pool.add((
          '$hi, evening pit stop',
          'A calm 5-minute check-in keeps $topic fresh without burning out.',
        ));
      }
      if (subj.isNotEmpty) {
        pool.add((
          '${call}don\'t leave $subj hanging',
          streak > 0
              ? 'One short sprint keeps your $streak-day rhythm moving smoothly.'
              : 'One short $subj sprint tonight is all it takes to build momentum.',
        ));
        pool.add((
          'No pressure${name.isNotEmpty ? ', $name' : ''} — just a nudge',
          'Open one $subj question. If you want to stop after one, fair deal.',
        ));
      }
      if (mistakes > 0) {
        pool.add((
          'Psst${name.isNotEmpty ? ', $name' : ''}…',
          '$mistakes mistake${mistakes == 1 ? '' : 's'} ${mistakes == 1 ? 'is' : 'are'} sitting in your vault waiting for a rematch.',
        ));
        pool.add((
          '${call}one small win before bed?',
          'Clear a single mistake from your vault and call it a solid day.',
        ));
      }
      if (dueCards > 0) {
        pool.add((
          '$hi, quick brain stretch?',
          '$dueCards flashcard${dueCards == 1 ? '' : 's'} ${dueCards == 1 ? 'is' : 'are'} ready for a 2-minute flip before you wind down.',
        ));
      }
      if (streak > 0) {
        pool.add((
          '${call}your $streak-day streak is waving',
          'Keep the momentum alive with a quick 5-minute past-paper drill tonight.',
        ));
      }
      pool.add((
        '$callCap, quick favor?',
        'Knock out 3 quick questions before the day slips away — future you will love this.',
      ));
      pool.add((
        '$hi, still got 4 minutes?',
        'Just a few past-paper questions tonight — gentle pace, real progress.',
      ));
      pool.add((
        '${call}tiny study check-in',
        'Your offline vault is packed and ready. One question breaks the inertia.',
      ));
    }

    final base = seed ?? DateTime.now().millisecondsSinceEpoch;
    var idx = base.abs() % pool.length;
    if (pool.length > 1 && idx == lastIndex) {
      idx = (idx + 1) % pool.length;
    }
    return (pool[idx], idx);
  }

  Future<(String, String)> _nextLocalOfflineCopy({required bool morning}) async {
    final sp = await SharedPreferences.getInstance();
    final ctx = await _readLocalStudentContext();
    final idxKey = '${_kOfflineLastIdx}_${morning ? 'm' : 'd'}';
    final lastIdx = sp.getInt(idxKey) ?? -1;
    final (pair, pickedIdx) = pickOfflineReminder(
      firstName: ctx.firstName,
      weakTopic: ctx.weakTopic,
      weakSubject: ctx.weakSubject,
      mistakes: ctx.mistakes,
      dueCards: ctx.dueCards,
      streak: ctx.streak,
      morning: morning,
      lastIndex: lastIdx,
    );
    await sp.setInt(idxKey, pickedIdx);
    return pair;
  }

  Future<int> refreshPendingCount() async {
    if (!_initialized) return 0;
    try {
      final list = await _plugin.pendingNotificationRequests();
      scheduledCount = list.length;
      notifyListeners();
      return scheduledCount;
    } catch (_) {
      return scheduledCount;
    }
  }

  /// Schedules a 7-day rolling sequence of autonomous gentle reminders (max 1 daily + 1 morning/day).
  /// When online, all available days use fresh Cloud AI-written copy from `_aiDailySlots`/`_aiMorningSlots`;
  /// when offline, upcoming days rotate cleanly through personal direct-address reminders from the local Vault.
  Future<void> rescheduleAll() async {
    if (!_initialized) return;
    if (_rescheduling) {
      _rescheduleAgain = true;
      return;
    }
    _rescheduling = true;
    try {
      do {
        _rescheduleAgain = false;
        await _rescheduleAllLocked();
      } while (_rescheduleAgain);
    } finally {
      _rescheduling = false;
    }
  }

  Future<void> _rescheduleAllLocked() async {
    try {
      // Cancel all legacy 7-day rolling slots cleanly so upgrading users never get duplicates.
      for (var d = 1; d <= _kHorizonDays; d++) {
        await _plugin.cancel(_idDailyBase + d);
        await _plugin.cancel(_idMorningBase + d);
      }
    } catch (_) {}

    if (!prefs.enabled) {
      scheduledCount = 0;
      notifyListeners();
      return;
    }

    try {
      final firstDaily = _nextInstanceOf(prefs.reminderHour, prefs.reminderMinute);
      final firstMorning = _nextInstanceOf(prefs.morningHour, prefs.morningMinute);
      final ctx = await _readLocalStudentContext();

      // 1 permanent repeating daily alarm per enabled slot (stays active until manually toggled off).
      if (prefs.streakReminder) {
        final copy = _aiDailySlots.isNotEmpty
            ? _aiDailySlots.first
            : (_aiDailyCopy ??
                pickOfflineReminder(
                  firstName: ctx.firstName,
                  weakTopic: ctx.weakTopic,
                  weakSubject: ctx.weakSubject,
                  mistakes: ctx.mistakes,
                  dueCards: ctx.dueCards,
                  streak: ctx.streak,
                  morning: false,
                  seed: firstDaily.day * 31 + firstDaily.month * 7,
                ).$1);
        await _zonedScheduleReliable(
          id: _idDailyBase + 1,
          title: copy.$1,
          body: copy.$2,
          when: firstDaily,
          matchDateTimeComponents: DateTimeComponents.time,
          details: NotificationDetails(
            android: AndroidNotificationDetails(
              _kChannelReminder,
              'Daily Study Reminder',
              channelDescription: 'Gentle daily study reminder',
              importance: Importance.high,
              priority: Priority.high,
              styleInformation: BigTextStyleInformation(copy.$2),
            ),
            iOS: const DarwinNotificationDetails(),
          ),
        );
      }

      if (prefs.examBriefing) {
        final copy = _aiMorningSlots.isNotEmpty
            ? _aiMorningSlots.first
            : (_aiMorningCopy ??
                pickOfflineReminder(
                  firstName: ctx.firstName,
                  weakTopic: ctx.weakTopic,
                  weakSubject: ctx.weakSubject,
                  mistakes: ctx.mistakes,
                  dueCards: ctx.dueCards,
                  streak: ctx.streak,
                  morning: true,
                  seed: firstMorning.day * 17 + firstMorning.month * 13,
                ).$1);
        await _zonedScheduleReliable(
          id: _idMorningBase + 1,
          title: copy.$1,
          body: copy.$2,
          when: firstMorning,
          matchDateTimeComponents: DateTimeComponents.time,
          details: NotificationDetails(
            android: AndroidNotificationDetails(
              _kChannelBriefing,
              'Morning Study Briefing',
              channelDescription: 'Gentle morning study check-in',
              importance: Importance.high,
              priority: Priority.defaultPriority,
              styleInformation: BigTextStyleInformation(copy.$2),
            ),
            iOS: const DarwinNotificationDetails(),
          ),
        );
      }
      await refreshPendingCount();
    } catch (_) {}
  }

  Future<({String firstName, String weakTopic, String weakSubject, int mistakes, int dueCards, int streak})>
      _readLocalStudentContext() async {
    final sp = await SharedPreferences.getInstance();
    var firstName = '';
    try {
      final rawU = sp.getString('pp_cached_user');
      if (rawU != null && rawU.isNotEmpty) {
        final u = asMap(jsonDecode(rawU));
        final full = asStr(u['display_name'], asStr(u['username'])).trim();
        if (full.isNotEmpty) firstName = full.split(RegExp(r'\s+')).first;
      }
    } catch (_) {}

    var weakTopic = '';
    var weakSubj = '';
    var mistakes = 0;
    var streak = 0;
    var dueCards = 0;
    try {
      final store = OfflineStore.instance;
      final vq = await store.readVaultQuestions();
      final la = await store.readLocalAttempts();
      if (vq.isNotEmpty) {
        final an = LocalAnalytics.buildOfflineAnalytics(vq);
        final recs = asList(an['recommendations']).map(asMap).toList();
        if (recs.isNotEmpty) {
          weakTopic = asStr(recs.first['topic']);
          weakSubj = asStr(recs.first['subject_name']);
        }
        mistakes = asInt(asMap(an['kpis'])['mistakes']);
        final cachedHome = await store.readJson('home');
        final h = LocalAnalytics.buildOfflineHome(vq, la, cachedHome: cachedHome is Map ? asMap(cachedHome) : null);
        streak = asInt(asMap(h['streak'])['current']);
      } else {
        final cachedHome = await store.readJson('home');
        if (cachedHome is Map) {
          streak = asInt(asMap(asMap(cachedHome)['streak'])['current']);
        }
      }
      final due = await store.queryOfflineConcepts(dueOnly: true);
      dueCards = due.length;
    } catch (_) {}

    return (
      firstName: firstName,
      weakTopic: weakTopic,
      weakSubject: weakSubj,
      mistakes: mistakes,
      dueCards: dueCards,
      streak: streak,
    );
  }

  /// Cloud-only AI notification sync: fetches freshly LLM-written, time-aware notifications from
  /// `GET /api/notifications/coach` when online and updates the rolling scheduled notification slots.
  /// Never double-fires non-AI fallback nudges alongside scheduled alarms.
  Future<bool> checkCloudCoachNudges(Api api, {bool force = false, bool fresh = false}) async {
    if (!_initialized) await init();
    if (!prefs.enabled || !api.hasSession) return false;
    final sp = await SharedPreferences.getInstance();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final lastMs = sp.getInt(_kLastCoachCheck) ?? 0;
    if (!force && (nowMs - lastMs) < const Duration(hours: 6).inMilliseconds) {
      return false;
    }

    try {
      final now = DateTime.now();
      final tzMin = now.timeZoneOffset.inMinutes;
      final res = asMap(await api.get('/api/notifications/coach', query: {
        'tz_offset': '$tzMin',
        'reminder_hour': '${prefs.reminderHour}',
        'reminder_minute': '${prefs.reminderMinute}',
        'morning_hour': '${prefs.morningHour}',
        'morning_minute': '${prefs.morningMinute}',
        if (fresh) 'fresh': '1',
      }));
      lastCloudCoachData = res;
      final aiGenerated = asBool(res['ai_generated']);
      // Only throttle for 6h when AI actually succeeded (if backend AI was temporarily unreachable,
      // retry on next session instead of locking out AI sync for 6h!).
      if (aiGenerated) {
        await sp.setInt(_kLastCoachCheck, nowMs);
      }

      final nudges = asList(res['nudges']).map(asMap).toList();

      // Persist fresh AI-written multi-day schedule so ALL upcoming scheduled alarms use live AI copy!
      if (aiGenerated) {
        final nextDailySlots = <(String, String)>[];
        for (final item in asList(res['daily_schedule']).map(asMap)) {
          final t = asStr(item['title']);
          final b = asStr(item['body']);
          if (t.isNotEmpty && b.isNotEmpty) nextDailySlots.add((t, b));
        }
        for (final n in nudges) {
          if (asStr(n['category']) == 'streak') {
            final t = asStr(n['title']);
            final b = asStr(n['body']);
            if (t.isNotEmpty && b.isNotEmpty) {
              _aiDailyCopy = (t, b);
              await sp.setString(_kCachedAiDaily, jsonEncode({'title': t, 'body': b}));
              if (nextDailySlots.isEmpty) nextDailySlots.add((t, b));
            }
          }
        }
        if (nextDailySlots.isNotEmpty) {
          _aiDailySlots = nextDailySlots;
          _aiDailyCopy = nextDailySlots.first;
          await sp.setString(
            _kCachedAiDailySlots,
            jsonEncode(nextDailySlots.map((p) => {'title': p.$1, 'body': p.$2}).toList()),
          );
          await sp.setString(
            _kCachedAiDaily,
            jsonEncode({'title': nextDailySlots.first.$1, 'body': nextDailySlots.first.$2}),
          );
        }

        final nextMorningSlots = <(String, String)>[];
        for (final item in asList(res['morning_schedule']).map(asMap)) {
          final t = asStr(item['title']);
          final b = asStr(item['body']);
          if (t.isNotEmpty && b.isNotEmpty) nextMorningSlots.add((t, b));
        }
        final mb = asMap(res['morning_brief']);
        final mt = asStr(mb['title']);
        final mbBody = asStr(mb['body']);
        if (mt.isNotEmpty && mbBody.isNotEmpty) {
          _aiMorningCopy = (mt, mbBody);
          await sp.setString(_kCachedAiMorning, jsonEncode({'title': mt, 'body': mbBody}));
          if (nextMorningSlots.isEmpty) nextMorningSlots.add((mt, mbBody));
        }
        if (nextMorningSlots.isNotEmpty) {
          _aiMorningSlots = nextMorningSlots;
          _aiMorningCopy = nextMorningSlots.first;
          await sp.setString(
            _kCachedAiMorningSlots,
            jsonEncode(nextMorningSlots.map((p) => {'title': p.$1, 'body': p.$2}).toList()),
          );
          await sp.setString(
            _kCachedAiMorning,
            jsonEncode({'title': nextMorningSlots.first.$1, 'body': nextMorningSlots.first.$2}),
          );
        }
        unawaited(rescheduleAll());
      }
      notifyListeners();

      // CRITICAL: Never pop an immediate fallback notification when AI was unavailable (prevents
      // duplicate simultaneous notifications stacking with scheduled reminders!).
      if (!_initialized || !aiGenerated) return aiGenerated;

      // Avoid colliding with a scheduled reminder firing within ±15 minutes of right now.
      final nowMins = now.hour * 60 + now.minute;
      final remMins = prefs.reminderHour * 60 + prefs.reminderMinute;
      final mornMins = prefs.morningHour * 60 + prefs.morningMinute;
      final nearScheduled = (nowMins - remMins).abs() <= 15 || (nowMins - mornMins).abs() <= 15;
      if (!force && nearScheduled) return aiGenerated;

      // Only deliver an immediate live banner for an explicit force check or genuine AI coach/flashcard nudge.
      for (final n in nudges) {
        final cat = asStr(n['category']);
        if (!force && cat == 'streak') continue; // Streak copy already lives in the scheduled daily slot!
        if (cat == 'ai_coach' && !prefs.aiCoachArtifacts) continue;
        if (cat == 'streak' && !prefs.streakReminder) continue;
        if (cat == 'flashcards' && !prefs.flashcardReminders) continue;
        final title = asStr(n['title']);
        final body = asStr(n['body']);
        if (title.isEmpty || body.isEmpty) continue;
        await _showImmediate(
          id: _idCloudCoachBase,
          channelId: _kChannelCoach,
          channelName: 'Study Coach',
          title: title,
          body: body,
        );
        return aiGenerated;
      }
      return aiGenerated;
    } catch (_) {
      // Offline or server unavailable — keep simple offline reminder scheduled.
      return false;
    }
  }

  /// Sends a live notification: requests freshly AI-written copy from Cloud if online,
  /// or falls back honestly to a simple offline reminder. Returns true if AI-written.
  Future<bool> sendLiveTestNotification(Api api) async {
    if (!_initialized) await init();
    await requestPermission();

    try {
      final tzMin = DateTime.now().timeZoneOffset.inMinutes;
      final res = asMap(await api.get('/api/notifications/coach', query: {
        'tz_offset': '$tzMin',
        'reminder_hour': '${prefs.reminderHour}',
        'reminder_minute': '${prefs.reminderMinute}',
        'morning_hour': '8',
        'fresh': '1',
      }));
      lastCloudCoachData = res;
      final aiGenerated = asBool(res['ai_generated']);
      final nudges = asList(res['nudges']).map(asMap).toList();
      if (nudges.isNotEmpty) {
        final first = nudges.first;
        final title = asStr(first['title']);
        final body = asStr(first['body']);
        if (title.isNotEmpty && body.isNotEmpty) {
          await _showImmediate(
            id: 4901,
            channelId: _kChannelCoach,
            channelName: 'Study Coach',
            title: title,
            body: body,
          );
          notifyListeners();
          return aiGenerated;
        }
      }
      final mb = asMap(res['morning_brief']);
      if (asStr(mb['title']).isNotEmpty && asStr(mb['body']).isNotEmpty) {
        await _showImmediate(
          id: 4901,
          channelId: _kChannelCoach,
          channelName: 'Study Coach',
          title: asStr(mb['title']),
          body: asStr(mb['body']),
        );
        notifyListeners();
        return aiGenerated;
      }
    } catch (_) {}

    // Offline fallback: pick a personal, direct-address gentle reminder from the local pool.
    final offlinePair = await _nextLocalOfflineCopy(morning: false);
    await _showImmediate(
      id: 4901,
      channelId: _kChannelReminder,
      channelName: 'Daily Study Reminder',
      title: offlinePair.$1,
      body: offlinePair.$2,
    );
    return false;
  }

  /// Schedules a REAL autonomous AlarmManager notification [delaySeconds] from now
  /// so the student can background the app or lock their phone and verify delivery.
  Future<AndroidScheduleMode> scheduleBackgroundTest(Api api, {int delaySeconds = 15}) async {
    if (!_initialized) await init();
    await requestPermission();
    await refreshDevicePowerState();
    final copy = _aiDailySlots.isNotEmpty
        ? _aiDailySlots.first
        : (_aiDailyCopy ?? await _nextLocalOfflineCopy(morning: false));
    final when = tz.TZDateTime.now(tz.local).add(Duration(seconds: delaySeconds));
    final body = '${copy.$2} (Test alert)';
    final mode = await _zonedScheduleReliable(
      id: 4902,
      title: copy.$1,
      body: body,
      when: when,
      details: NotificationDetails(
        android: AndroidNotificationDetails(
          _kChannelReminder,
          'Daily Study Reminder',
          channelDescription: 'Gentle daily study reminder',
          importance: Importance.high,
          priority: Priority.high,
          styleInformation: BigTextStyleInformation(body),
        ),
        iOS: const DarwinNotificationDetails(),
      ),
    );
    await refreshPendingCount();
    return mode;
  }

  Future<void> _showImmediate({
    required int id,
    required String channelId,
    required String channelName,
    required String title,
    required String body,
  }) async {
    if (!_initialized) return;
    try {
      await _plugin.show(
        id,
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            channelName,
            importance: Importance.high,
            priority: Priority.high,
            styleInformation: BigTextStyleInformation(body),
          ),
        ),
      );
    } catch (_) {}
  }
}
