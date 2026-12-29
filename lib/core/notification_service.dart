import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:workmanager/workmanager.dart';

import 'api.dart';
import 'day_query.dart';
import 'exam_cards.dart';
import 'local_analytics.dart';
import 'models.dart';
import 'offline_store.dart';

/// WorkManager task that runs shortly before each evening streak alert (see [NotificationService.checkStreakFromServer]).
const String kStreakCheckTask = 'pp_streak_check';

/// Entry point WorkManager starts (in a background engine when the app is closed).
@pragma('vm:entry-point')
void streakCheckDispatcher() {
  Workmanager().executeTask((task, _) async {
    if (task != kStreakCheckTask) return true;
    try {
      await NotificationService.instance.init(background: true);
      await NotificationService.instance.checkStreakFromServer();
    } catch (_) {}
    return true; // best effort: if this fails the alert simply rings, as it would without the check
  });
}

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

/// One planned one-shot reminder. [kind]: 'morning' (briefing), 'main' (the daily streak reminder at the
/// student's time), 'risk' (streak at risk, late evening) or 'last' (last call before midnight).
class PlannedReminder {
  final int id;
  final String kind;
  final tz.TZDateTime when;
  final String title;
  final String body;
  const PlannedReminder({
    required this.id,
    required this.kind,
    required this.when,
    required this.title,
    required this.body,
  });
  bool get morning => kind == 'morning';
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

  static const _idDailyBase = 4100; // 4101..4107: old daily reminders, only cancelled now (see _idStreakBase)
  static const _idMorningBase = 4200; // 4201..4207 (7-day rolling autonomous morning schedule)
  static const _idCloudCoachBase = 4300;
  static const _idStreakBase = 4500; // 4500 + day*10 + (0 main, 1 at risk, 2 last call), day 0..6
  // Streak alerts after the main reminder, Duolingo-style, only while the streak is not locked today.
  static const _kRiskHour = 22, _kRiskMinute = 0, _kLastHour = 23, _kLastMinute = 15;
  static const _kStreakDoneDay = 'pp_notif_streak_done_day'; // yyyy-mm-dd the streak was locked on this device
  static const _kPaused = 'pp_notif_paused'; // set on sign-out/disable so cold boot never schedules while signed out
  static const _kLastTimeZoneId = 'pp_notif_tz_id'; // remembered: the device channel is missing in a background engine
  static const _kExactPromptShown = 'pp_exact_alarm_prompt_shown'; // the exact-alarm explainer is shown once
  static const _kXiaomi = 'pp_device_xiaomi'; // remembered: the device channel is missing in a background engine
  static const _kCheckTag = 'pp_streak_check';
  static const _kCheckLead = Duration(minutes: 15); // the server check runs this long before a late alert
  static const _kHorizonDays = 7;

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  static const MethodChannel _powerChannel = MethodChannel('org.paperpilot/device_power');
  int? _userId;
  int? get userId => _userId;
  bool _initialized = false;
  bool _cancelledDuringBoot = false;
  bool _rescheduling = false;
  bool _rescheduleAgain = false;
  Future<bool>? _coachCheck; // boot, resume and sign-in can all ask at once: share one check
  StreamSubscription<String>? _progressSub;
  Timer? _progressDebounce;
  bool _progressHomeFresh = false;
  bool _workReady = false;
  bool _checking = false;
  bool permissionGranted = true;
  bool exactAlarmsGranted = false;
  bool batteryUnrestricted = true;
  bool isXiaomiDevice = false;
  int scheduledCount = 0;
  NotificationPrefs prefs = const NotificationPrefs();
  Map<String, dynamic>? lastCloudCoachData;

  (String, String)? _aiDailyCopy;
  (String, String)? _aiMorningCopy;
  List<(String, String)> _aiDailySlots = [];
  List<(String, String)> _aiMorningSlots = [];

  String _scopedKey(String base, {int? userId}) {
    final uid = userId ?? _userId;
    return (uid != null && uid > 0) ? 'u_${uid}_$base' : base;
  }

  static int? _readCachedUserId(SharedPreferences sp) {
    try {
      final rawU = sp.getString('pp_cached_user');
      if (rawU != null && rawU.isNotEmpty) {
        final uid = asInt(asMap(jsonDecode(rawU))['id']);
        if (uid > 0) return uid;
      }
    } catch (_) {}
    return null;
  }

  bool _hasSignedInAccount(SharedPreferences sp) {
    if (sp.getBool(_kPaused) ?? false) return false;
    final hasCookies = Api.instance.hasSession || (sp.getString('pp_cookies') ?? '').trim().isNotEmpty;
    if (!hasCookies) return false;
    final uid = _userId ?? _readCachedUserId(sp);
    return uid != null && uid > 0;
  }

  /// Sets the active signed-in user scope so reminder preferences, streak-lock days,
  /// and cached AI copy never bleed across accounts on a shared device.
  void setUserScope(int? userId) {
    final next = (userId != null && userId > 0) ? userId : null;
    if (_userId == next) return;
    _userId = next;
    prefs = const NotificationPrefs();
    _aiDailyCopy = null;
    _aiMorningCopy = null;
    _aiDailySlots = [];
    _aiMorningSlots = [];
    lastCloudCoachData = null;
    _prefsLoad = next == null ? Future.value() : reloadScopedPrefs(userId: next).catchError((_) {});
    notifyListeners();
  }

  /// This student's own settings are still being read: until then [prefs] holds the defaults, with reminders on.
  Future<void> _prefsLoad = Future.value();

  /// Reloads preferences and cached AI slots for the active user scope from disk.
  Future<void> reloadScopedPrefs({int? userId, bool reloadFromDisk = false}) async {
    final uid = userId ?? _userId;
    final sp = await SharedPreferences.getInstance();
    if (reloadFromDisk) {
      try {
        await sp.reload();
      } catch (_) {}
    }
    if (uid != _userId) return; // someone else has signed in or out meanwhile
    await _loadScopedPrefs(sp, userId: uid);
    notifyListeners();
  }

  Future<void> _loadScopedPrefs(SharedPreferences sp, {int? userId}) async {
    final uid = userId ?? _userId;
    final prefsKey = _scopedKey(_kPrefsKey, userId: uid);
    var raw = sp.getString(prefsKey);
    // One-time migration from legacy unscoped prefs for upgrading installs.
    if ((raw == null || raw.isEmpty) && uid != null && uid > 0) {
      final legacy = sp.getString(_kPrefsKey);
      if (legacy != null && legacy.isNotEmpty) {
        raw = legacy;
        try {
          await sp.setString(prefsKey, legacy);
          await sp.remove(_kPrefsKey);
        } catch (_) {}
        if (uid != _userId) return;
      }
    }
    if (raw != null && raw.isNotEmpty) {
      try {
        prefs = NotificationPrefs.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      } catch (_) {
        prefs = const NotificationPrefs();
      }
    } else {
      prefs = const NotificationPrefs();
    }
    _aiDailyCopy = _decodePair(sp.getString(_scopedKey(_kCachedAiDaily, userId: uid)));
    _aiMorningCopy = _decodePair(sp.getString(_scopedKey(_kCachedAiMorning, userId: uid)));
    _aiDailySlots = _decodePairList(sp.getString(_scopedKey(_kCachedAiDailySlots, userId: uid)));
    _aiMorningSlots = _decodePairList(sp.getString(_scopedKey(_kCachedAiMorningSlots, userId: uid)));
  }

  /// Pure schedule-mode selection (Play-policy compliant: uses exact alarms only when
  /// runtime `SCHEDULE_EXACT_ALARM` permission is granted, otherwise falls back to
  /// `inexactAllowWhileIdle` so reminders still fire within a few minutes).
  @visibleForTesting
  static List<AndroidScheduleMode> selectScheduleModes({
    required bool isXiaomi,
    required bool exactAlarmsGranted,
  }) =>
      <AndroidScheduleMode>[
        if (isXiaomi && exactAlarmsGranted) AndroidScheduleMode.alarmClock,
        if (exactAlarmsGranted) AndroidScheduleMode.exactAllowWhileIdle,
        AndroidScheduleMode.inexactAllowWhileIdle,
      ];

  /// [background]: started by WorkManager with no UI. Only loads prefs and the plugin; no re-plan and no
  /// progress listener (a re-plan from there would keep pushing the 7-day horizon forward on its own).
  Future<void> init({bool background = false}) {
    if (_initialized) return Future.value();
    // Single-flight: concurrent callers share one run (plugin initialize / Workmanager / reschedule once).
    return _initFlight ??= _init(background: background).whenComplete(() => _initFlight = null);
  }

  Future<void>? _initFlight;

  /// Test hook: lets [rescheduleAll] run without the platform boot in [init].
  @visibleForTesting
  void debugMarkInitialized(bool value) => _initialized = value;

  /// Test hook: how many times the init body ran.
  @visibleForTesting
  int initRuns = 0;

  Future<void> _init({bool background = false}) async {
    if (_initialized) return;
    initRuns++;
    final sp = await SharedPreferences.getInstance();
    if (background) {
      try {
        await sp.reload();
      } catch (_) {}
    }
    if (_userId == null) {
      final hasCookies = Api.instance.hasSession || (sp.getString('pp_cookies') ?? '').trim().isNotEmpty;
      if (hasCookies) {
        _userId = _readCachedUserId(sp);
        if (_userId != null && _userId! > 0) {
          OfflineStore.instance.setUserScope(_userId);
        }
      }
    }
    await _loadScopedPrefs(sp, userId: _userId);

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        tzdata.initializeTimeZones();
        await _configureLocalTimezone();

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
          // Pre-create channels so background/terminated FCM pushes targeting PaperPilot channels are never dropped on Android 8+.
          try {
            await androidImpl.createNotificationChannel(const AndroidNotificationChannel(
              _kChannelCoach,
              'Studylantern Study Coach',
              description: 'Personalized study coach reminders',
              importance: Importance.high,
            ));
            await androidImpl.createNotificationChannel(const AndroidNotificationChannel(
              _kChannelReminder,
              'Studylantern Daily Reminder',
              description: 'Daily streak and practice reminders',
              importance: Importance.high,
            ));
            await androidImpl.createNotificationChannel(const AndroidNotificationChannel(
              _kChannelBriefing,
              'Studylantern Morning Briefing',
              description: 'Morning study plan briefing',
              importance: Importance.defaultImportance,
            ));
          } catch (_) {}
          final granted = await androidImpl.areNotificationsEnabled();
          if (granted != null) permissionGranted = granted;
          final exact = await androidImpl.canScheduleExactNotifications();
          if (exact != null) exactAlarmsGranted = exact;
        }
        await refreshDevicePowerState();
        if (Platform.isAndroid && !background) {
          try {
            await Workmanager().initialize(streakCheckDispatcher);
            _workReady = true;
          } catch (_) {}
        } else if (Platform.isAndroid) {
          _workReady = true; // already initialized by the engine that runs this task
        }
        _initialized = true;
        if (background) return;
        // Every answered question and every fresh /api/home may lock today's streak: then today's
        // remaining streak alerts are cancelled.
        _progressSub ??= OfflineStore.instance.progressEvents.listen((what) {
          if (what == 'home') _progressHomeFresh = true;
          _progressDebounce?.cancel();
          _progressDebounce = Timer(const Duration(seconds: 2), () {
            final fresh = _progressHomeFresh;
            _progressHomeFresh = false;
            unawaited(onStudyProgress(homeFresh: fresh));
          });
        });
        if (_cancelledDuringBoot) {
          _cancelledDuringBoot = false;
          try {
            await _plugin.cancelAll();
          } catch (_) {}
          await _scheduleStreakChecks(const []);
          scheduledCount = 0;
        } else if (prefs.enabled && _hasSignedInAccount(sp)) {
          unawaited(rescheduleAll());
        } else {
          scheduledCount = 0;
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
      unawaited(SharedPreferences.getInstance().then((sp) => sp.setBool(_kXiaomi, isXiaomiDevice)));
    } catch (_) {
      try {
        isXiaomiDevice = (await SharedPreferences.getInstance()).getBool(_kXiaomi) ?? isXiaomiDevice;
      } catch (_) {}
    }
    try {
      final ignoring = await _powerChannel.invokeMethod<bool>('isIgnoringBatteryOptimizations');
      if (ignoring != null) batteryUnrestricted = ignoring;
    } catch (_) {}
    notifyListeners();
  }

  /// True at most once per install: on Android 12+ when exact alarms are not allowed, so the settings screen can
  /// explain why they help before sending the student to the system page. Declining keeps inexact alarms.
  /// [isAndroid] and [exactGranted] are for tests.
  Future<bool> claimExactAlarmPrompt({bool? isAndroid, bool? exactGranted}) async {
    if (!(isAndroid ?? (!kIsWeb && Platform.isAndroid))) return false;
    try {
      var granted = exactGranted;
      if (granted == null) {
        final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        granted = await androidImpl?.canScheduleExactNotifications();
      }
      if (granted ?? true) return false;
      final sp = await SharedPreferences.getInstance();
      if (sp.getBool(_kExactPromptShown) ?? false) return false;
      await sp.setBool(_kExactPromptShown, true);
      return true;
    } catch (_) {
      return false;
    }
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
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        final exact = await androidImpl?.canScheduleExactNotifications();
        if (exact != null) exactAlarmsGranted = exact;
      } catch (_) {}
    }
    // Use exact alarms only when runtime SCHEDULE_EXACT_ALARM permission is granted;
    // otherwise fall back cleanly to inexactAllowWhileIdle (fires within a few minutes).
    final candidates = selectScheduleModes(
      isXiaomi: isXiaomiDevice,
      exactAlarmsGranted: exactAlarmsGranted,
    );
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

  /// Asks the platform for its real IANA zone id (Android: `TimeZone.getDefault().id`), validates it
  /// against the bundled timezone database and falls back to the offset guess only if that fails.
  Future<void> _configureLocalTimezone() async {
    String? id;
    final offsetMin = DateTime.now().timeZoneOffset.inMinutes;
    if (!kIsWeb && Platform.isAndroid) {
      try {
        id = await _powerChannel.invokeMethod<String>('timeZoneId');
      } catch (_) {}
    }
    try {
      final sp = await SharedPreferences.getInstance();
      if (id != null && id.trim().isNotEmpty && tz.timeZoneDatabase.locations.containsKey(id.trim())) {
        await sp.setString(_kLastTimeZoneId, id.trim());
      } else {
        final saved = (sp.getString(_kLastTimeZoneId) ?? '').trim();
        final loc = saved.isNotEmpty ? tz.timeZoneDatabase.locations[saved] : null;
        if (loc != null && loc.timeZone(DateTime.now().millisecondsSinceEpoch).offset == offsetMin * 60 * 1000) {
          id = saved;
        }
      }
    } catch (_) {}
    tz.setLocalLocation(resolveLocalLocation(id, offsetMin));
  }

  /// Pure zone resolution (testable): a valid IANA [ianaId] wins; otherwise guess from the UTC offset.
  @visibleForTesting
  static tz.Location resolveLocalLocation(String? ianaId, int offsetMinutes, {int? nowMs}) {
    try {
      final id = (ianaId ?? '').trim();
      if (id.isNotEmpty) {
        final loc = tz.timeZoneDatabase.locations[id];
        if (loc != null) return loc;
      }
    } catch (_) {}
    return _guessLocationByOffset(offsetMinutes, nowMs ?? DateTime.now().millisecondsSinceEpoch);
  }

  static tz.Location _guessLocationByOffset(int offsetMinutes, int nowMs) {
    try {
      final targetMs = offsetMinutes * 60 * 1000;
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
        if (loc != null && loc.timeZone(nowMs).offset == targetMs) return loc;
      }
      // Fallback: match any real IANA timezone whose actual current offset equals device offset.
      for (final loc in tz.timeZoneDatabase.locations.values) {
        if (loc.timeZone(nowMs).offset == targetMs) return loc;
      }
    } catch (_) {}
    return tz.UTC;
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
    SharedPreferences? sp;
    try {
      sp = await SharedPreferences.getInstance();
      await sp.setString(_scopedKey(_kPrefsKey), jsonEncode(next.toJson()));
    } catch (_) {}
    if (next.enabled) {
      if (sp != null) {
        try {
          await sp.remove(_kPaused);
        } catch (_) {}
      }
      if (sp != null && _hasSignedInAccount(sp)) {
        await requestPermission();
        await rescheduleAll();
      }
    } else {
      await cancelAll();
    }
    notifyListeners();
  }

  /// Raised by [cancelAll], so a re-plan already running stops instead of adding the previous student's reminders.
  int _cancelCount = 0;

  Future<void> cancelAll() async {
    _cancelCount++;
    _aiDailyCopy = null;
    _aiMorningCopy = null;
    _aiDailySlots = [];
    _aiMorningSlots = [];
    scheduledCount = 0;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_kPaused, true);
      for (final base in const [
        _kCachedAiDaily,
        _kCachedAiMorning,
        _kCachedAiDailySlots,
        _kCachedAiMorningSlots,
        _kLastCoachCheck,
        _kStreakDoneDay,
      ]) {
        await sp.remove(_scopedKey(base));
        await sp.remove(base);
      }
    } catch (_) {}
    if (_initialized) {
      try {
        await _plugin.cancelAll();
      } catch (_) {}
    } else {
      _cancelledDuringBoot = true;
    }
    await _scheduleStreakChecks(const []);
    notifyListeners();
  }

  /// Today's work was reset: tonight's streak reminder may come again.
  Future<void> forgetStreakDay() async {
    try {
      await (await SharedPreferences.getInstance()).remove(_scopedKey(_kStreakDoneDay));
      if (_initialized && prefs.enabled) await rescheduleAll();
    } catch (_) {}
  }

  /// Handles a silent or display FCM data payload from the PaperPilot backend.
  /// Returns true when the payload caused a state/notification update, false if ignored.
  Future<bool> handleRemotePushData(
    Map<String, dynamic> data, {
    bool background = false,
    DateTime? now,
  }) async {
    final type = '${data['type'] ?? ''}'.trim().toLowerCase();
    if (type.isEmpty) return false;
    final sp = await SharedPreferences.getInstance();
    try {
      await sp.reload();
    } catch (_) {}
    if (sp.getBool(_kPaused) ?? false) return false;

    if (type == 'streak_locked') {
      final uid = _userId ?? _readCachedUserId(sp);
      final doneKey = _scopedKey(_kStreakDoneDay, userId: uid);
      final today = _dayKey(now ?? DateTime.now());
      final pushedDay = '${data['day'] ?? ''}'.trim();
      // Ignore stale delayed pushes from earlier days so they never silence today's reminders.
      if (pushedDay.isNotEmpty && pushedDay != today) return false;
      if (sp.getString(doneKey) == today) return false;
      await sp.setString(doneKey, today);
      if (background && !_initialized) {
        await init(background: true);
      }
      if (_initialized && prefs.enabled) {
        await rescheduleAll();
      }
      return true;
    }

    if (type == 'coach_nudge') {
      final title = '${data['title'] ?? ''}'.trim();
      final body = '${data['body'] ?? ''}'.trim();
      if (title.isEmpty || body.isEmpty) return false;
      if (background && !_initialized) {
        await init(background: true);
      }
      if (!prefs.enabled || !_initialized) return false;
      await _showImmediate(
        id: _idCloudCoachBase + 1,
        channelId: _kChannelCoach,
        channelName: 'Studylantern Study Coach',
        title: title,
        body: body,
      );
      return true;
    }
    return false;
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
    final pfx = name.isNotEmpty ? '$name · ' : '';
    final topic = weakTopic.trim();
    final subj = weakSubject.trim();

    final pool = <(String, String)>[];
    if (morning) {
      if (topic.isNotEmpty) {
        pool.add((
          '${pfx}Today\'s focus: $topic',
          'Start with 10 minutes on $topic before class.',
        ));
        pool.add((
          'Morning study plan${name.isNotEmpty ? ', $name' : ''}',
          'A short warm-up on $topic keeps it sharp.',
        ));
      }
      if (subj.isNotEmpty) {
        pool.add((
          '$pfx$subj warm-up',
          'Do a few $subj questions when you have 5 minutes.',
        ));
      }
      if (mistakes > 0) {
        pool.add((
          '$pfx$mistakes mistake${mistakes == 1 ? '' : 's'} to review',
          'Clear a few missed questions in Mistake drill today.',
        ));
      }
      if (dueCards > 0) {
        pool.add((
          '$pfx$dueCards card${dueCards == 1 ? '' : 's'} due today',
          'Review your due flashcards before class.',
        ));
      }
      pool.add((
        '${pfx}Daily study check',
        'Solve 3 past-paper questions today to keep your streak.',
      ));
    } else {
      if (topic.isNotEmpty) {
        pool.add((
          '${pfx}Quick review: $topic',
          '5 minutes on $topic tonight keeps it fresh.',
        ));
        pool.add((
          '$pfx$topic check-in',
          'Try 2 or 3 questions on $topic before wrapping up.',
        ));
      }
      if (subj.isNotEmpty) {
        pool.add((
          '$pfx$subj practice',
          streak > 0
              ? '3 questions keeps your $streak-day streak going.'
              : 'Do a quick set of $subj questions tonight.',
        ));
      }
      if (mistakes > 0) {
        pool.add((
          '$pfx$mistakes mistake${mistakes == 1 ? '' : 's'} left to redo',
          'Open Mistake drill when you have 5 minutes.',
        ));
      }
      if (dueCards > 0) {
        pool.add((
          '$pfx$dueCards flashcard${dueCards == 1 ? '' : 's'} due',
          'Flip through your due cards before you finish.',
        ));
      }
      if (streak > 0) {
        pool.add((
          '${pfx}Keep your $streak-day streak',
          'Finish 3 distinct questions today to lock in your streak.',
        ));
      }
      pool.add((
        '${pfx}3 questions today',
        'A short past-paper session keeps your progress steady.',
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
    final idxKey = _scopedKey('${_kOfflineLastIdx}_${morning ? 'm' : 'd'}');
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

  /// Schedules a 7-day rolling sequence of one-shot gentle reminders (max 1 morning + 1 evening per day).
  /// Day N uses the N-th Cloud AI slot from `_aiDailySlots`/`_aiMorningSlots`; once the AI list runs out
  /// (or is unavailable) the remaining days use personal offline templates from the local Vault.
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
        await _prefsLoad;
        await _rescheduleAllLocked();
      } while (_rescheduleAgain);
    } finally {
      _rescheduling = false;
    }
  }

  /// Pure planner (testable). One-shot reminders for the next `horizonDays` days, nothing repeating:
  /// the plan is rebuilt whenever the app opens or the streak gets locked, and it runs out if the student
  /// stays away for a week (the last main reminder says so). Per day:
  /// - morning briefing (if on);
  /// - streak (if on), only while today's streak is not locked: the main reminder at the student's time,
  ///   then "at risk" (22:00) and "last call" (23:15) when there is a streak to lose; an alert closer than
  ///   30 minutes after the main one is dropped.
  /// AI slots fill the main reminders in order, offline copy the rest.
  @visibleForTesting
  static List<PlannedReminder> planSchedule({
    required tz.TZDateTime now,
    required NotificationPrefs prefs,
    required List<(String, String)> aiDaily,
    required List<(String, String)> aiMorning,
    required (String, String) Function(bool morning, int dayIndex, tz.TZDateTime when) offlineCopy,
    bool todayDone = false,
    int streak = 0,
    int horizonDays = _kHorizonDays,
  }) {
    if (!prefs.enabled) return const [];
    if (!prefs.aiCoachArtifacts) aiDaily = aiMorning = const []; // "Personalized copy" is off
    final out = <PlannedReminder>[];
    tz.TZDateTime at(int d, int h, int m) =>
        tz.TZDateTime(now.location, now.year, now.month, now.day + d, h.clamp(0, 23), m.clamp(0, 59));

    if (prefs.examBriefing) {
      var aiIdx = 0;
      for (var d = 0; d < horizonDays; d++) {
        if (d == 0 && todayDone) continue;
        final when = at(d, prefs.morningHour, prefs.morningMinute);
        if (!when.isAfter(now)) continue;
        final copy = aiIdx < aiMorning.length ? aiMorning[aiIdx] : offlineCopy(true, d, when);
        aiIdx++;
        out.add(PlannedReminder(id: _idMorningBase + 1 + d, kind: 'morning', when: when, title: copy.$1, body: copy.$2));
      }
    }

    if (prefs.streakReminder) {
      var aiIdx = 0;
      for (var d = 0; d < horizonDays; d++) {
        if (d == 0 && todayDone) continue; // locked: nothing more today
        final main = at(d, prefs.reminderHour, prefs.reminderMinute);
        final lastDay = d == horizonDays - 1;
        if (main.isAfter(now)) {
          final copy = lastDay
              ? ('Reminders are pausing', 'We have not seen you for a week. Open Studylantern to pick your streak back up.')
              : aiIdx < aiDaily.length
                  ? aiDaily[aiIdx]
                  : offlineCopy(false, d, main);
          aiIdx++;
          out.add(PlannedReminder(id: _idStreakBase + d * 10, kind: 'main', when: main, title: copy.$1, body: copy.$2));
        }
        // A streak to lose: today's current one, or (later days) the one today's practice would start.
        final atStake = d == 0 ? streak > 0 : (streak > 0 || todayDone);
        if (!atStake || lastDay) continue;
        final known = d == 0 ? streak : 0; // later days: the count is not known yet
        for (final (k, kind, h, m) in [(1, 'risk', _kRiskHour, _kRiskMinute), (2, 'last', _kLastHour, _kLastMinute)]) {
          final when = at(d, h, m);
          if (!when.isAfter(now) || when.difference(main).inMinutes < 30) continue;
          final copy = streakAlertCopy(kind: kind, streak: known, minutesLeft: 24 * 60 - (h * 60 + m));
          out.add(PlannedReminder(id: _idStreakBase + d * 10 + k, kind: kind, when: when, title: copy.$1, body: copy.$2));
        }
      }
    }
    return out;
  }

  /// Copy for the late streak alerts. [streak] 0 = count not known (a later day).
  @visibleForTesting
  static (String, String) streakAlertCopy({required String kind, required int streak, required int minutesLeft}) {
    final s = streak > 0 ? '$streak-day streak' : 'streak';
    if (kind == 'last') {
      return (
        'Last call: $minutesLeft minutes left',
        'Answer 3 questions now or your $s ends at midnight.',
      );
    }
    return (
      'Your $s is at risk',
      'You have not practised today. 3 questions before midnight keeps it alive.',
    );
  }

  /// Whether today's streak is locked, from what this device knows: a freshly fetched /api/home
  /// (`streak.today_done`; a cached one may be yesterday's, so only when [homeFresh]) or the questions
  /// answered on this device today, by the server's rule as the offline Today screen applies it: at least
  /// 3 different questions worth 5 points ([LocalAnalytics.streakPoints]), or the daily goal (5) of any kind.
  @visibleForTesting
  static bool streakDoneToday({
    required Map<String, dynamic> home,
    required bool homeFresh,
    required List<Map<String, dynamic>> localAttempts,
    List<Map<String, dynamic>> vaultQuestions = const [],
    required DateTime now,
  }) {
    final st = asMap(home['streak']);
    if (homeFresh && asBool(st['today_done'])) return true;
    final goal = math.max(3, asInt(st['daily_goal_questions'], 5));
    final qids = todayQuestionIds(localAttempts, now);
    if (qids.length >= goal) return true;
    if (qids.length < 3) return false;
    final known = <int, (String, String, bool)>{
      for (final a in localAttempts)
        if (asInt(a['qid']) > 0 && asStr(a['paper']).isNotEmpty) asInt(a['qid']): (asStr(a['paper']), asStr(a['subject']), false),
      for (final q in vaultQuestions)
        if (asStr(q['paper']).isNotEmpty) asInt(q['id'], asInt(q['db_id'])): (asStr(q['paper']), asStr(q['subject_name']), asBool(q['is_mcq'])),
    };
    var points = 0;
    for (final id in qids) {
      final k = known[id];
      // Conservative when paper is unknown (no offline vault): count as 1 pt so 3 Paper 1 MCQs never
      // prematurely cancel tonight's streak alerts; online onStudyProgress still confirms via /api/home.
      points += k == null ? 1 : LocalAnalytics.streakPoints(paper: k.$1, subject: k.$2, isMcq: k.$3);
    }
    return points >= 5;
  }

  /// Different questions answered on this device today.
  @visibleForTesting
  static Set<int> todayQuestionIds(List<Map<String, dynamic>> localAttempts, DateTime now) {
    final day = _dayKey(now);
    return {
      for (final a in localAttempts)
        if (asStr(a['at']).startsWith(day) && asInt(a['qid']) > 0) asInt(a['qid']),
    };
  }

  static String _dayKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Called (debounced) after an answered question or a fresh /api/home: once today's streak is locked,
  /// re-plan so today's remaining streak alerts are gone.
  Future<void> onStudyProgress({bool homeFresh = false}) async {
    if (!_initialized || !prefs.enabled) return;
    try {
      final sp = await SharedPreferences.getInstance();
      try {
        await sp.reload();
      } catch (_) {}
      final now = DateTime.now();
      final doneKey = _scopedKey(_kStreakDoneDay);
      if (sp.getString(doneKey) == _dayKey(now)) return; // already locked and re-planned
      if (!_hasSignedInAccount(sp)) return;
      final store = OfflineStore.instance;
      final home = await store.readJson('home');
      final attempts = await store.readLocalAttempts();
      var done = streakDoneToday(
        home: home is Map ? asMap(home) : const <String, dynamic>{},
        homeFresh: homeFresh,
        localAttempts: attempts,
        vaultQuestions: await store.readVaultQuestions(),
        now: now,
      );
      // Close to it by this device's count (the server can also see other devices and packs): ask it.
      if (!done && !homeFresh && Api.instance.hasSession && todayQuestionIds(attempts, now).length >= 3) {
        try {
          final h = asMap(await Api.instance
              .get('/api/home', query: await dayQuery(), timeout: const Duration(seconds: 30)));
          done = asBool(asMap(h['streak'])['today_done']) && _dayKey(DateTime.now()) == _dayKey(now);
        } catch (_) {}
      }
      if (!done) return;
      await sp.setString(doneKey, _dayKey(now));
      await rescheduleAll();
    } catch (_) {}
  }

  Future<void> _rescheduleAllLocked() async {
    final cancelCount = _cancelCount;
    try {
      // Cancel every reserved range before re-planning, incl. the old 4101..4107 daily reminders (the last
      // of which repeated daily and rang next to that day's one-shot).
      for (var d = 1; d <= _kHorizonDays; d++) {
        await _plugin.cancel(_idDailyBase + d);
        await _plugin.cancel(_idMorningBase + d);
      }
      for (var d = 0; d < _kHorizonDays; d++) {
        for (var k = 0; k < 3; k++) {
          await _plugin.cancel(_idStreakBase + d * 10 + k);
        }
      }
    } catch (_) {}

    final sp = await SharedPreferences.getInstance();
    try {
      await sp.reload();
    } catch (_) {}
    if (!prefs.enabled || !_hasSignedInAccount(sp)) {
      await _scheduleStreakChecks(const []);
      scheduledCount = 0;
      notifyListeners();
      return;
    }

    try {
      final ctx = await _readLocalStudentContext();
      // "Due flashcards" toggle off -> never write due-card copy into scheduled reminders.
      final dueForCopy = prefs.flashcardReminders ? ctx.dueCards : 0;
      final lastIdx = <bool, int>{true: -1, false: -1};
      final aiDaily = _aiDailySlots.isNotEmpty ? _aiDailySlots : [if (_aiDailyCopy != null) _aiDailyCopy!];
      final aiMorning = _aiMorningSlots.isNotEmpty ? _aiMorningSlots : [if (_aiMorningCopy != null) _aiMorningCopy!];

      final plan = planSchedule(
        now: tz.TZDateTime.now(tz.local),
        prefs: prefs,
        aiDaily: aiDaily,
        aiMorning: aiMorning,
        todayDone: sp.getString(_scopedKey(_kStreakDoneDay)) == _dayKey(DateTime.now()),
        streak: ctx.streak,
        offlineCopy: (morning, dayIndex, when) {
          final (pair, idx) = pickOfflineReminder(
            firstName: ctx.firstName,
            weakTopic: ctx.weakTopic,
            weakSubject: ctx.weakSubject,
            mistakes: ctx.mistakes,
            dueCards: dueForCopy,
            streak: ctx.streak,
            morning: morning,
            lastIndex: lastIdx[morning]!,
            seed: when.day * (morning ? 17 : 31) + when.month * (morning ? 13 : 7) + dayIndex,
          );
          lastIdx[morning] = idx;
          return pair;
        },
      );

      for (final r in plan) {
        if (cancelCount != _cancelCount) return;
        await _zonedScheduleReliable(
          id: r.id,
          title: r.title,
          body: r.body,
          when: r.when,
          details: NotificationDetails(
            android: AndroidNotificationDetails(
              r.morning ? _kChannelBriefing : _kChannelReminder,
              r.morning ? 'Morning Study Briefing' : 'Daily Study Reminder',
              channelDescription: r.morning ? 'Gentle morning study check-in' : 'Gentle daily study reminder',
              importance: Importance.high,
              priority: r.morning ? Priority.defaultPriority : Priority.high,
              styleInformation: BigTextStyleInformation(r.body),
              category: r.kind == 'risk' || r.kind == 'last' ? AndroidNotificationCategory.reminder : null,
            ),
            iOS: const DarwinNotificationDetails(),
          ),
        );
        // This one may have been added just after everything was cancelled.
        if (cancelCount != _cancelCount) {
          await _plugin.cancel(r.id);
          return;
        }
      }
      if (cancelCount != _cancelCount) return;
      await _scheduleStreakChecks(plan);
      await refreshPendingCount();
    } catch (_) {}
  }

  /// One server check per late streak alert: named by date and kind, due [_kCheckLead] earlier (or right
  /// away if that moment has passed).
  @visibleForTesting
  static List<(String, Duration)> streakCheckDelays(List<PlannedReminder> plan, DateTime now) {
    final out = <(String, Duration)>[];
    for (final r in plan) {
      if (r.kind != 'risk' && r.kind != 'last') continue;
      final d = r.when.subtract(_kCheckLead).difference(now);
      out.add(('${_dayKey(r.when)}-${r.kind}', d.isNegative ? Duration.zero : d));
    }
    return out;
  }

  /// Registers one WorkManager check per late streak alert (Android) in place of the earlier set.
  Future<void> _scheduleStreakChecks(List<PlannedReminder> plan) async {
    if (!_workReady) return;
    try {
      // Inside a running check, cancelling the tag would stop that very task mid re-plan. Names are per
      // date and kind, so re-registering replaces; a check left for an alert no longer planned just finds
      // today locked and ends.
      if (!_checking) await Workmanager().cancelByTag(_kCheckTag);
      for (final (name, delay) in streakCheckDelays(plan, DateTime.now())) {
        await Workmanager().registerOneOffTask(
          '$_kCheckTag-$name',
          kStreakCheckTask,
          tag: _kCheckTag,
          initialDelay: delay,
          constraints: Constraints(networkType: NetworkType.connected),
          existingWorkPolicy: ExistingWorkPolicy.replace,
        );
      }
    } catch (_) {}
  }

  /// Run by the background check before an evening alert: if the server says today's streak is locked
  /// (practice on the website or another device counts too), remember it and drop today's remaining alerts.
  /// Returns whether the streak is locked. [fetchHome] and [onLocked] are for tests.
  Future<bool> checkStreakFromServer({
    Future<Map<String, dynamic>> Function()? fetchHome,
    Future<void> Function()? onLocked,
  }) async {
    final sp = await SharedPreferences.getInstance();
    try {
      await sp.reload();
    } catch (_) {}
    if (sp.getBool(_kPaused) ?? false) return false;
    final uid = _readCachedUserId(sp) ?? _userId;
    if (uid != null && uid > 0) {
      OfflineStore.instance.setUserScope(uid);
      _userId = uid;
      await _loadScopedPrefs(sp, userId: uid);
    } else if (fetchHome == null) {
      // Signed out (no cached user): never query or schedule under the anonymous scope.
      return false;
    }
    if (!prefs.enabled || !prefs.streakReminder) return false;
    final now = DateTime.now();
    final doneKey = _scopedKey(_kStreakDoneDay, userId: uid);
    if (sp.getString(doneKey) == _dayKey(now)) return true;
    Map<String, dynamic> home;
    try {
      if (fetchHome != null) {
        home = await fetchHome();
      } else {
        final api = Api.instance;
        if (!api.hasSession) await api.load();
        if (!api.hasSession) return false; // signed out: never run background checks
        home = asMap(await api.get('/api/home', query: await dayQuery()));
      }
    } catch (_) {
      return false;
    }
    if (!asBool(asMap(home['streak'])['today_done'])) return false;
    // The answer is for the day it was asked on; a reply that lands after midnight is not today's.
    if (_dayKey(DateTime.now()) != _dayKey(now)) return false;
    await sp.setString(doneKey, _dayKey(now));
    _checking = true;
    try {
      await (onLocked ?? rescheduleAll)();
    } finally {
      _checking = false;
    }
    return true;
  }

  Future<({String firstName, String weakTopic, String weakSubject, int mistakes, int dueCards, int streak})>
      _readLocalStudentContext() async {
    final sp = await SharedPreferences.getInstance();
    var firstName = '';
    User? me;
    try {
      final rawU = sp.getString('pp_cached_user');
      if (rawU != null && rawU.isNotEmpty) {
        final u = asMap(jsonDecode(rawU));
        me = User.fromJson(u);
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
        final an = LocalAnalytics.buildOfflineAnalytics(vq, user: me);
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
      dueCards = await ExamCards.dueOnThisPhone(store, me?.subjects ?? const []);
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
  Future<bool> checkCloudCoachNudges(Api api, {bool force = false, bool fresh = false}) {
    // Two checks in flight would both pass the 6h throttle (it is written after the reply) and both
    // pop a live notification.
    if (!force && _coachCheck != null) return _coachCheck!;
    final f = _checkCloudCoachNudges(api, force: force, fresh: fresh);
    if (force) return f;
    _coachCheck = f;
    return f.whenComplete(() => _coachCheck = null);
  }

  Future<bool> _checkCloudCoachNudges(Api api, {bool force = false, bool fresh = false}) async {
    if (!_initialized) await init();
    await _prefsLoad;
    if (!prefs.enabled || !api.hasSession) return false;
    final sp = await SharedPreferences.getInstance();
    if (sp.getBool(_kPaused) ?? false) {
      await sp.remove(_kPaused);
      unawaited(rescheduleAll());
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final lastCheckKey = _scopedKey(_kLastCoachCheck);
    final lastMs = sp.getInt(lastCheckKey) ?? 0;
    if (!force && (nowMs - lastMs) < const Duration(hours: 6).inMilliseconds) {
      return false;
    }

    try {
      final now = DateTime.now();
      final res = asMap(await api.get('/api/notifications/coach', query: {
        ...await dayQuery(),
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
        await sp.setInt(lastCheckKey, nowMs);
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
              await sp.setString(_scopedKey(_kCachedAiDaily), jsonEncode({'title': t, 'body': b}));
              if (nextDailySlots.isEmpty) nextDailySlots.add((t, b));
            }
          }
        }
        if (nextDailySlots.isNotEmpty) {
          _aiDailySlots = nextDailySlots;
          _aiDailyCopy = nextDailySlots.first;
          await sp.setString(
            _scopedKey(_kCachedAiDailySlots),
            jsonEncode(nextDailySlots.map((p) => {'title': p.$1, 'body': p.$2}).toList()),
          );
          await sp.setString(
            _scopedKey(_kCachedAiDaily),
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
          await sp.setString(_scopedKey(_kCachedAiMorning), jsonEncode({'title': mt, 'body': mbBody}));
          if (nextMorningSlots.isEmpty) nextMorningSlots.add((mt, mbBody));
        }
        if (nextMorningSlots.isNotEmpty) {
          _aiMorningSlots = nextMorningSlots;
          _aiMorningCopy = nextMorningSlots.first;
          await sp.setString(
            _scopedKey(_kCachedAiMorningSlots),
            jsonEncode(nextMorningSlots.map((p) => {'title': p.$1, 'body': p.$2}).toList()),
          );
          await sp.setString(
            _scopedKey(_kCachedAiMorning),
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
      final res = asMap(await api.get('/api/notifications/coach', query: {
        ...await dayQuery(),
        'reminder_hour': '${prefs.reminderHour}',
        'reminder_minute': '${prefs.reminderMinute}',
        'morning_hour': '${prefs.morningHour}',
        'morning_minute': '${prefs.morningMinute}',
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
