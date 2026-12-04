import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'api.dart';

/// User-configurable notification toggles (always gentle; no aggressiveness tiers).
class NotificationPrefs {
  final bool enabled;
  final bool aiCoachArtifacts;
  final bool streakReminder;
  final bool flashcardReminders;
  final bool examBriefing;
  final int reminderHour;
  final int reminderMinute;

  const NotificationPrefs({
    this.enabled = true,
    this.aiCoachArtifacts = true,
    this.streakReminder = true,
    this.flashcardReminders = true,
    this.examBriefing = true,
    this.reminderHour = 19,
    this.reminderMinute = 30,
  });

  NotificationPrefs copyWith({
    bool? enabled,
    bool? aiCoachArtifacts,
    bool? streakReminder,
    bool? flashcardReminders,
    bool? examBriefing,
    int? reminderHour,
    int? reminderMinute,
  }) =>
      NotificationPrefs(
        enabled: enabled ?? this.enabled,
        aiCoachArtifacts: aiCoachArtifacts ?? this.aiCoachArtifacts,
        streakReminder: streakReminder ?? this.streakReminder,
        flashcardReminders: flashcardReminders ?? this.flashcardReminders,
        examBriefing: examBriefing ?? this.examBriefing,
        reminderHour: reminderHour ?? this.reminderHour,
        reminderMinute: reminderMinute ?? this.reminderMinute,
      );

  factory NotificationPrefs.fromJson(Map<String, dynamic> m) => NotificationPrefs(
        enabled: m['enabled'] == null ? true : m['enabled'] == true,
        aiCoachArtifacts: m['ai_coach_artifacts'] == null ? true : m['ai_coach_artifacts'] == true,
        streakReminder: m['streak_reminder'] == null ? true : m['streak_reminder'] == true,
        flashcardReminders: m['flashcard_reminders'] == null ? true : m['flashcard_reminders'] == true,
        examBriefing: m['exam_briefing'] == null ? true : m['exam_briefing'] == true,
        reminderHour: ((m['reminder_hour'] as num?)?.toInt() ?? 19).clamp(0, 23),
        reminderMinute: ((m['reminder_minute'] as num?)?.toInt() ?? 30).clamp(0, 59),
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'ai_coach_artifacts': aiCoachArtifacts,
        'streak_reminder': streakReminder,
        'flashcard_reminders': flashcardReminders,
        'exam_briefing': examBriefing,
        'reminder_hour': reminderHour,
        'reminder_minute': reminderMinute,
      };

  String get formattedTime =>
      '${reminderHour.toString().padLeft(2, '0')}:${reminderMinute.toString().padLeft(2, '0')}';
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

  static const _kChannelCoach = 'pp_cloud_ai_coach';
  static const _kChannelReminder = 'pp_gentle_reminder';
  static const _kChannelBriefing = 'pp_exam_briefing';

  static const _idDailyReminder = 4101;
  static const _idMorningBrief = 4201;
  static const _idCloudCoachBase = 4300;

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool permissionGranted = true;
  NotificationPrefs prefs = const NotificationPrefs();
  Map<String, dynamic>? lastCloudCoachData;

  (String, String)? _aiDailyCopy;
  (String, String)? _aiMorningCopy;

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

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        tzdata.initializeTimeZones();
        _configureLocalTimezone(DateTime.now().timeZoneOffset.inMinutes);

        const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
        const initSettings = InitializationSettings(android: androidInit);
        await _plugin.initialize(initSettings);

        final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        if (androidImpl != null) {
          final granted = await androidImpl.areNotificationsEnabled();
          if (granted != null) permissionGranted = granted;
        }
        _initialized = true;
        if (prefs.enabled) {
          unawaited(rescheduleAll());
        }
      } catch (_) {}
    }
    notifyListeners();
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

  void _configureLocalTimezone(int offsetMinutes) {
    try {
      final offsetMs = offsetMinutes * 60 * 1000;
      for (final loc in tz.timeZoneDatabase.locations.values) {
        if (loc.currentTimeZone.offset == offsetMs) {
          tz.setLocalLocation(loc);
          return;
        }
      }
    } catch (_) {}
    tz.setLocalLocation(tz.UTC);
  }

  Future<bool> requestPermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      final ok = await androidImpl?.requestNotificationsPermission();
      permissionGranted = ok ?? true;
      notifyListeners();
      return permissionGranted;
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
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.remove(_kCachedAiDaily);
      await sp.remove(_kCachedAiMorning);
    } catch (_) {}
    if (!_initialized) return;
    try {
      await _plugin.cancelAll();
    } catch (_) {}
  }

  tz.TZDateTime _nextInstanceOf(int hour, int minute) {
    final now = tz.TZDateTime.now(tz.local);
    var scheduled = tz.TZDateTime(tz.local, now.year, now.month, now.day, hour.clamp(0, 23), minute.clamp(0, 59));
    if (!scheduled.isAfter(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }
    return scheduled;
  }

  /// Schedules at most 1 gentle daily reminder (and 1 gentle morning briefing if enabled).
  /// Uses the freshest AI-written copy from Cloud if online recently; otherwise a single simple reminder.
  Future<void> rescheduleAll() async {
    if (!_initialized) return;
    try {
      await _plugin.cancel(_idDailyReminder);
      await _plugin.cancel(4102);
      await _plugin.cancel(4103);
      await _plugin.cancel(_idMorningBrief);
    } catch (_) {}

    if (!prefs.enabled) return;

    const reminderDetails = NotificationDetails(
      android: AndroidNotificationDetails(
        _kChannelReminder,
        'Daily Study Reminder',
        channelDescription: 'Gentle daily study reminder',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      ),
    );

    const briefDetails = NotificationDetails(
      android: AndroidNotificationDetails(
        _kChannelBriefing,
        'Morning Study Briefing',
        channelDescription: 'Gentle morning study check-in',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      ),
    );

    try {
      if (prefs.streakReminder) {
        final daily = _aiDailyCopy ??
            (
              'PaperPilot reminder',
              'Open PaperPilot when you\'re ready for a quick study session.',
            );
        await _plugin.zonedSchedule(
          _idDailyReminder,
          daily.$1,
          daily.$2,
          _nextInstanceOf(prefs.reminderHour, prefs.reminderMinute),
          reminderDetails,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: DateTimeComponents.time,
        );
      }

      if (prefs.examBriefing) {
        final morning = _aiMorningCopy ??
            (
              'PaperPilot morning reminder',
              'Check today\'s study plan whenever you have a few quiet minutes.',
            );
        await _plugin.zonedSchedule(
          _idMorningBrief,
          morning.$1,
          morning.$2,
          _nextInstanceOf(8, 15),
          briefDetails,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: DateTimeComponents.time,
        );
      }
    } catch (_) {}
  }

  /// Cloud-only AI notification sync: fetches freshly LLM-written notifications from
  /// `GET /api/notifications/coach` when online, updates scheduled gentle copy, and surfaces
  /// at most one live AI coach nudge per wake (throttled to 6h unless `force: true`).
  Future<bool> checkCloudCoachNudges(Api api, {bool force = false, bool fresh = false}) async {
    if (!prefs.enabled || !api.hasSession) return false;
    final sp = await SharedPreferences.getInstance();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final lastMs = sp.getInt(_kLastCoachCheck) ?? 0;
    if (!force && (nowMs - lastMs) < const Duration(hours: 6).inMilliseconds) {
      return false;
    }

    try {
      final tzMin = DateTime.now().timeZoneOffset.inMinutes;
      final res = asMap(await api.get('/api/notifications/coach', query: {
        'tz_offset': '$tzMin',
        if (fresh) 'fresh': '1',
      }));
      lastCloudCoachData = res;
      await sp.setInt(_kLastCoachCheck, nowMs);

      final aiGenerated = asBool(res['ai_generated']);
      final nudges = asList(res['nudges']).map(asMap).toList();

      // Persist fresh AI-written copy for tomorrow's gentle scheduled reminders.
      if (aiGenerated) {
        for (final n in nudges) {
          if (asStr(n['category']) == 'streak') {
            final t = asStr(n['title']);
            final b = asStr(n['body']);
            if (t.isNotEmpty && b.isNotEmpty) {
              _aiDailyCopy = (t, b);
              await sp.setString(_kCachedAiDaily, jsonEncode({'title': t, 'body': b}));
            }
          }
        }
        final mb = asMap(res['morning_brief']);
        final mt = asStr(mb['title']);
        final mbBody = asStr(mb['body']);
        if (mt.isNotEmpty && mbBody.isNotEmpty) {
          _aiMorningCopy = (mt, mbBody);
          await sp.setString(_kCachedAiMorning, jsonEncode({'title': mt, 'body': mbBody}));
        }
        unawaited(rescheduleAll());
      }
      notifyListeners();

      if (!_initialized) return aiGenerated;

      // Deliver at most 1 gentle AI notification immediately on check.
      for (final n in nudges) {
        final cat = asStr(n['category']);
        if (cat == 'ai_coach' && !prefs.aiCoachArtifacts) continue;
        if (cat == 'streak' && !prefs.streakReminder) continue;
        if (cat == 'flashcards' && !prefs.flashcardReminders) continue;
        final title = asStr(n['title']);
        final body = asStr(n['body']);
        if (title.isEmpty || body.isEmpty) continue;
        await _showImmediate(
          id: _idCloudCoachBase,
          channelId: _kChannelCoach,
          channelName: 'PaperPilot AI Coach',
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
            id: 4902,
            channelId: _kChannelCoach,
            channelName: 'PaperPilot AI Coach',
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
          id: 4902,
          channelId: _kChannelCoach,
          channelName: 'PaperPilot AI Coach',
          title: asStr(mb['title']),
          body: asStr(mb['body']),
        );
        notifyListeners();
        return aiGenerated;
      }
    } catch (_) {}

    // Offline fallback: simple, honest reminder (no fake AI text).
    await _showImmediate(
      id: 4901,
      channelId: _kChannelReminder,
      channelName: 'Daily Study Reminder',
      title: 'PaperPilot reminder',
      body: 'Open PaperPilot when you\'re ready for a quick study session.',
    );
    return false;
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
