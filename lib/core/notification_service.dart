import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'api.dart';

/// User-configurable notification preferences (persisted locally & toggleable in Settings).
class NotificationPrefs {
  final bool enabled;
  final bool aiCoachArtifacts;
  final bool streakReminder;
  final String streakIntensity; // 'gentle' | 'persistent' | 'obsessive'
  final bool flashcardReminders;
  final bool examBriefing;
  final int reminderHour;
  final int reminderMinute;

  const NotificationPrefs({
    this.enabled = true,
    this.aiCoachArtifacts = true,
    this.streakReminder = true,
    this.streakIntensity = 'persistent',
    this.flashcardReminders = true,
    this.examBriefing = true,
    this.reminderHour = 19,
    this.reminderMinute = 30,
  });

  NotificationPrefs copyWith({
    bool? enabled,
    bool? aiCoachArtifacts,
    bool? streakReminder,
    String? streakIntensity,
    bool? flashcardReminders,
    bool? examBriefing,
    int? reminderHour,
    int? reminderMinute,
  }) =>
      NotificationPrefs(
        enabled: enabled ?? this.enabled,
        aiCoachArtifacts: aiCoachArtifacts ?? this.aiCoachArtifacts,
        streakReminder: streakReminder ?? this.streakReminder,
        streakIntensity: streakIntensity ?? this.streakIntensity,
        flashcardReminders: flashcardReminders ?? this.flashcardReminders,
        examBriefing: examBriefing ?? this.examBriefing,
        reminderHour: reminderHour ?? this.reminderHour,
        reminderMinute: reminderMinute ?? this.reminderMinute,
      );

  factory NotificationPrefs.fromJson(Map<String, dynamic> m) => NotificationPrefs(
        enabled: m['enabled'] == null ? true : m['enabled'] == true,
        aiCoachArtifacts: m['ai_coach_artifacts'] == null ? true : m['ai_coach_artifacts'] == true,
        streakReminder: m['streak_reminder'] == null ? true : m['streak_reminder'] == true,
        streakIntensity: const {'gentle', 'persistent', 'obsessive'}.contains('${m['streak_intensity'] ?? ''}')
            ? '${m['streak_intensity']}'
            : 'persistent',
        flashcardReminders: m['flashcard_reminders'] == null ? true : m['flashcard_reminders'] == true,
        examBriefing: m['exam_briefing'] == null ? true : m['exam_briefing'] == true,
        reminderHour: ((m['reminder_hour'] as num?)?.toInt() ?? 19).clamp(0, 23),
        reminderMinute: ((m['reminder_minute'] as num?)?.toInt() ?? 30).clamp(0, 59),
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'ai_coach_artifacts': aiCoachArtifacts,
        'streak_reminder': streakReminder,
        'streak_intensity': streakIntensity,
        'flashcard_reminders': flashcardReminders,
        'exam_briefing': examBriefing,
        'reminder_hour': reminderHour,
        'reminder_minute': reminderMinute,
      };

  String get formattedTime =>
      '${reminderHour.toString().padLeft(2, '0')}:${reminderMinute.toString().padLeft(2, '0')}';
}

/// Manages local scheduled Duolingo-style streak/briefing notifications and
/// internet-only PaperPilot Cloud AI Coach artifact nudges.
class NotificationService extends ChangeNotifier {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  static const _kPrefsKey = 'pp_notif_prefs_v1';
  static const _kLastCoachCheck = 'pp_last_coach_check_ms';
  static const _kChannelCoach = 'pp_cloud_ai_coach';
  static const _kChannelStreak = 'pp_streak_guardian';
  static const _kChannelBriefing = 'pp_exam_briefing';

  static const _idStreakPrimary = 4101;
  static const _idStreakSecond = 4102;
  static const _idStreakObsessive = 4103;
  static const _idMorningBrief = 4201;
  static const _idCloudCoachBase = 4300;

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool permissionGranted = true;
  NotificationPrefs prefs = const NotificationPrefs();
  Map<String, dynamic>? lastCloudCoachData;

  Future<void> init() async {
    if (_initialized) return;
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_kPrefsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        prefs = NotificationPrefs.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      } catch (_) {}
    }

    // Skip platform plugin calls when running in headless Dart unit tests.
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        tzdata.initializeTimeZones();
        final offsetMin = DateTime.now().timeZoneOffset.inMinutes;
        _configureLocalTimezone(offsetMin);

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
      } catch (_) {
        // Never block app boot if notifications plugin is unavailable on host platform.
      }
    }
    notifyListeners();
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

  Future<void> rescheduleAll() async {
    if (!_initialized) return;
    try {
      await _plugin.cancel(_idStreakPrimary);
      await _plugin.cancel(_idStreakSecond);
      await _plugin.cancel(_idStreakObsessive);
      await _plugin.cancel(_idMorningBrief);
    } catch (_) {}

    if (!prefs.enabled) return;

    const streakDetails = NotificationDetails(
      android: AndroidNotificationDetails(
        _kChannelStreak,
        'Streak Guardian',
        channelDescription: 'Daily study streak reminders (Gentle, Persistent, or Obsessive)',
        importance: Importance.high,
        priority: Priority.high,
      ),
    );

    const briefDetails = NotificationDetails(
      android: AndroidNotificationDetails(
        _kChannelBriefing,
        'Flight Path & Exam Briefings',
        channelDescription: 'Morning exam readiness briefings and flashcard review reminders',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      ),
    );

    try {
      if (prefs.streakReminder) {
        final primaryCopy = switch (prefs.streakIntensity) {
          'gentle' => (
              'Time for a quick IB practice session',
              '5 past-paper questions keep your study rhythm smooth today.'
            ),
          'obsessive' => (
              'PaperPilot is watching your streak…',
              'Do NOT let your streak freeze tonight. Open a 3-minute drill right now!'
            ),
          _ => (
              'Keep your study streak alive!',
              'Knock out 5 quick IB questions before the day ends.'
            ),
        };
        await _plugin.zonedSchedule(
          _idStreakPrimary,
          primaryCopy.$1,
          primaryCopy.$2,
          _nextInstanceOf(prefs.reminderHour, prefs.reminderMinute),
          streakDetails,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: DateTimeComponents.time,
        );

        if (prefs.streakIntensity == 'persistent' || prefs.streakIntensity == 'obsessive') {
          final lateHour = (prefs.reminderHour + 2).clamp(0, 22);
          await _plugin.zonedSchedule(
            _idStreakSecond,
            prefs.streakIntensity == 'obsessive' ? 'Final warning: Streak in danger!' : 'Still time to save your streak',
            prefs.streakIntensity == 'obsessive'
                ? 'Your IB rivals are still solving Paper 2s. 5 minutes now saves everything.'
                : 'A quick 5-question sprint locks in today on your calendar.',
            _nextInstanceOf(lateHour, prefs.reminderMinute),
            streakDetails,
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
            uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
            matchDateTimeComponents: DateTimeComponents.time,
          );
        }

        if (prefs.streakIntensity == 'obsessive') {
          await _plugin.zonedSchedule(
            _idStreakObsessive,
            'Need to work harder — afternoon check-in',
            'Even 3 flashcards right now beats zero. Open PaperPilot and keep climbing.',
            _nextInstanceOf(15, 30),
            streakDetails,
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
            uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
            matchDateTimeComponents: DateTimeComponents.time,
          );
        }
      }

      if (prefs.examBriefing) {
        await _plugin.zonedSchedule(
          _idMorningBrief,
          'Your daily IB Flight Path is ready',
          'Check today\'s priority topics and due flashcards before class.',
          _nextInstanceOf(8, 15),
          briefDetails,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: DateTimeComponents.time,
        );
      }
    } catch (_) {}
  }

  /// Cloud-only AI Coach poll: fetches `GET /api/notifications/coach` when connected
  /// to PaperPilot Cloud and surfaces smart artifact & streak nudges (throttled to 6h).
  Future<void> checkCloudCoachNudges(Api api, {bool force = false}) async {
    if (!prefs.enabled || !api.hasSession) return;
    final sp = await SharedPreferences.getInstance();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final lastMs = sp.getInt(_kLastCoachCheck) ?? 0;
    if (!force && (nowMs - lastMs) < const Duration(hours: 6).inMilliseconds) {
      return;
    }

    try {
      final tzMin = DateTime.now().timeZoneOffset.inMinutes;
      final res = asMap(await api.get('/api/notifications/coach', query: {'tz_offset': '$tzMin'}));
      lastCloudCoachData = res;
      await sp.setInt(_kLastCoachCheck, nowMs);
      notifyListeners();

      if (!_initialized) return;
      final nudges = asList(res['nudges']).map(asMap).toList();
      var idx = 0;
      for (final n in nudges) {
        final cat = asStr(n['category']);
        if (cat == 'ai_coach' && !prefs.aiCoachArtifacts) continue;
        if (cat == 'streak' && !prefs.streakReminder) continue;
        if (cat == 'flashcards' && !prefs.flashcardReminders) continue;
        final title = asStr(n['title']);
        final body = asStr(n['body']);
        if (title.isEmpty) continue;
        await _showImmediate(
          id: _idCloudCoachBase + idx,
          channelId: cat == 'streak' ? _kChannelStreak : _kChannelCoach,
          channelName: cat == 'streak' ? 'Streak Guardian' : 'PaperPilot Cloud AI Coach',
          title: title,
          body: body,
        );
        idx++;
        if (idx >= 2) break; // Never spam more than 2 cloud nudges per wake.
      }
    } catch (_) {
      // Offline or server waking — silently skip; Cloud AI Coach only runs online.
    }
  }

  Future<void> sendTestNotification({String kind = 'ai_coach'}) async {
    if (!_initialized) await init();
    await requestPermission();
    if (kind == 'streak') {
      final title = switch (prefs.streakIntensity) {
        'gentle' => 'Gentle streak check-in',
        'obsessive' => 'Don\'t break your streak right now!',
        _ => 'Your IB streak is waiting!',
      };
      final body = switch (prefs.streakIntensity) {
        'gentle' => 'A quick 5-question warm-up keeps today green.',
        'obsessive' => 'You promised yourself a 7. Open PaperPilot and solve 3 questions before midnight!',
        _ => 'Solve 3 more questions today to keep your flame burning.',
      };
      await _showImmediate(
        id: 4901,
        channelId: _kChannelStreak,
        channelName: 'Streak Guardian',
        title: title,
        body: body,
      );
    } else {
      final weakTopic = asStr(lastCloudCoachData?['weakest_topic']);
      final title = weakTopic.isNotEmpty
          ? 'Need to work harder: $weakTopic'
          : 'Need to work harder: Practice artifact ready';
      const fallbackBody = 'Have compiled a helpful practice artifact for your weakest syllabus area — check it out!';
      final body = weakTopic.isNotEmpty
          ? 'Cloud AI compiled a targeted practice artifact for $weakTopic — check it out!'
          : fallbackBody;
      await _showImmediate(
        id: 4902,
        channelId: _kChannelCoach,
        channelName: 'PaperPilot Cloud AI Coach',
        title: title,
        body: body,
      );
    }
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
