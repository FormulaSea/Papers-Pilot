import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/notification_service.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Regression (2026-12-11): the AI coach returns several days of copy but only the first slot was
/// scheduled; the device zone was guessed from the UTC offset (UK -> UTC).
/// Regression (2026-12-14, double notifications): the last reminder repeated daily, and with
/// matchDateTimeComponents the plugin moves its first fire to the next matching time, so it rang next to
/// that day's one-shot. Now nothing repeats, and streak alerts stop once today's streak is locked.
void main() {
  setUpAll(tzdata.initializeTimeZones);

  tz.Location london() => tz.getLocation('Europe/London');
  (String, String) offline(bool morning, int d, tz.TZDateTime when) => ('off-${morning ? 'm' : 'd'}-$d', 'body');

  List<PlannedReminder> plan(
    NotificationPrefs prefs, {
    List<(String, String)> aiDaily = const [],
    List<(String, String)> aiMorning = const [],
    tz.TZDateTime? now,
    bool todayDone = false,
    int streak = 4,
  }) =>
      NotificationService.planSchedule(
        now: now ?? tz.TZDateTime(london(), 2026, 12, 11, 10, 0),
        prefs: prefs,
        aiDaily: aiDaily,
        aiMorning: aiMorning,
        offlineCopy: offline,
        todayDone: todayDone,
        streak: streak,
      );

  List<PlannedReminder> on(List<PlannedReminder> r, int day) => r.where((e) => e.when.day == day).toList();
  const prefs = NotificationPrefs(morningHour: 7, morningMinute: 45, reminderHour: 20, reminderMinute: 5);

  group('planSchedule (streak reminders, Duolingo-style)', () {
    test('streak not locked today: main reminder, then at risk 22:00 and last call 23:15', () {
      final today = on(plan(prefs), 11);
      expect(today.map((e) => (e.kind, e.when.hour, e.when.minute)).toList(),
          [('main', 20, 5), ('risk', 22, 0), ('last', 23, 15)],
          reason: '07:45 already passed at 10:00, so no morning today');
      final last = today.firstWhere((e) => e.kind == 'last');
      expect(last.title, contains('45 minutes'));
      expect(last.body, contains('4-day streak'));
      expect(today.firstWhere((e) => e.kind == 'risk').title, contains('4-day streak'));
    });

    test('streak locked today: nothing more today, tomorrow plans normally', () {
      final r = plan(prefs, todayDone: true);
      expect(on(r, 11), isEmpty);
      expect(on(r, 12).map((e) => e.kind).toList(), ['morning', 'main', 'risk', 'last']);
    });

    test('no streak to lose today: only the main reminder today, no alarm about a streak', () {
      final r = plan(prefs, streak: 0);
      expect(on(r, 11).map((e) => e.kind).toList(), ['main']);
      expect(r.where((e) => e.kind == 'risk' || e.kind == 'last'), isEmpty,
          reason: 'with no streak and nothing done today, later days have no streak to lose either');
    });

    test('later days do not claim a streak count they cannot know', () {
      for (final e in plan(prefs).where((e) => e.when.day > 11 && (e.kind == 'risk' || e.kind == 'last'))) {
        expect('${e.title} ${e.body}', isNot(contains('-day')));
      }
    });

    test('never two alarms at the same minute, at most one of each kind per day', () {
      final r = plan(prefs);
      final at = r.map((e) => e.when.millisecondsSinceEpoch).toList();
      expect(at.toSet().length, at.length);
      for (var d = 11; d <= 17; d++) {
        final kinds = on(r, d).map((e) => e.kind).toList();
        expect(kinds.toSet().length, kinds.length);
      }
    });

    test('nothing repeats: a week ahead, then it stops with a pause notice', () {
      final r = plan(prefs);
      expect(r.map((e) => e.when.day).reduce((a, b) => a > b ? a : b), 17);
      final lastMain = r.where((e) => e.kind == 'main').reduce((a, b) => a.when.isAfter(b.when) ? a : b);
      expect(lastMain.title, 'Reminders are pausing');
      expect(on(r, 17).where((e) => e.kind == 'risk' || e.kind == 'last'), isEmpty);
    });

    test('a late reminder time drops alerts closer than 30 minutes after it', () {
      final r = plan(const NotificationPrefs(reminderHour: 22, reminderMinute: 50, examBriefing: false));
      expect(on(r, 11).map((e) => e.kind).toList(), ['main']);
    });

    test('alerts already past today are skipped', () {
      final r = plan(prefs, now: tz.TZDateTime(london(), 2026, 12, 11, 22, 30));
      expect(on(r, 11).map((e) => e.kind).toList(), ['last']);
    });

    test('ids are distinct and inside the reserved ranges', () {
      final r = plan(prefs);
      final ids = r.map((e) => e.id).toList();
      expect(ids.toSet().length, ids.length);
      for (final e in r) {
        expect(e.id, e.morning ? inInclusiveRange(4201, 4207) : inInclusiveRange(4500, 4562));
      }
    });

    test('AI slots fill the main reminders in order, offline templates the rest', () {
      final r = plan(prefs, aiDaily: [('a1', 'x'), ('a2', 'x')], aiMorning: [('m1', 'x')]);
      final mains = r.where((e) => e.kind == 'main').toList()..sort((a, b) => a.when.compareTo(b.when));
      expect(mains.take(2).map((e) => e.title), ['a1', 'a2']);
      expect(mains.skip(2).take(4).map((e) => e.title), everyElement(startsWith('off-d-')));
      final morn = r.where((e) => e.morning).toList()..sort((a, b) => a.when.compareTo(b.when));
      expect(morn.first.title, 'm1');
    });

    test('master toggle off schedules nothing; per-kind toggles drop only that kind', () {
      expect(plan(const NotificationPrefs(enabled: false), aiDaily: [('a', 'b')]), isEmpty);
      expect(plan(const NotificationPrefs(streakReminder: false)).every((e) => e.morning), isTrue);
      expect(plan(const NotificationPrefs(examBriefing: false)).any((e) => e.morning), isFalse);
    });

    test('wall-clock time is kept across a DST change (London, last Sunday of March)', () {
      final r = plan(const NotificationPrefs(streakReminder: false, morningHour: 8, morningMinute: 15),
          now: tz.TZDateTime(london(), 2027, 3, 25, 12, 0));
      expect(r.map((e) => (e.when.hour, e.when.minute)).toSet(), {(8, 15)});
      expect(r.map((e) => e.when.timeZoneOffset.inHours).toSet(), {0, 1}, reason: 'GMT before 28 Mar, BST after');
    });
  });

  group('streakDoneToday', () {
    final now = DateTime(2026, 12, 11, 18, 0);
    Map<String, dynamic> home(bool done) => {'streak': {'today_done': done, 'daily_goal_questions': 5}};
    List<Map<String, dynamic>> answered(int n, {String day = '2026-12-11'}) =>
        [for (var i = 0; i < n; i++) {'qid': 100 + i, 'at': '${day}T1$i:00:00.000'}];

    test('a fresh /api/home saying today is done locks it', () {
      expect(NotificationService.streakDoneToday(home: home(true), homeFresh: true, localAttempts: const [], now: now), isTrue);
    });
    test('a cached /api/home may be yesterday\'s, so it is not trusted', () {
      expect(NotificationService.streakDoneToday(home: home(true), homeFresh: false, localAttempts: const [], now: now), isFalse);
    });
    test('enough distinct questions answered on this device today lock it', () {
      expect(NotificationService.streakDoneToday(home: home(false), homeFresh: true, localAttempts: answered(5), now: now), isTrue);
      expect(NotificationService.streakDoneToday(home: home(false), homeFresh: true, localAttempts: answered(4), now: now), isFalse);
      final dup = [...answered(4), {'qid': 100, 'at': '2026-12-11T19:00:00.000'}];
      expect(NotificationService.streakDoneToday(home: home(false), homeFresh: true, localAttempts: dup, now: now), isFalse,
          reason: 'the same question twice counts once');
      expect(NotificationService.streakDoneToday(home: home(false), homeFresh: true, localAttempts: answered(9, day: '2026-12-10'), now: now), isFalse,
          reason: 'yesterday does not count');
    });
  });

  group('pickOfflineReminder / flashcard toggle input', () {
    test('no due-card copy when dueCards is 0 (what the flashcards toggle passes when off)', () {
      for (var seed = 0; seed < 20; seed++) {
        for (final morning in [true, false]) {
          final (pair, _) = NotificationService.pickOfflineReminder(
              firstName: 'Ada', dueCards: 0, morning: morning, seed: seed, weakTopic: 'Vectors');
          expect('${pair.$1} ${pair.$2}'.toLowerCase().contains('flashcard'), isFalse);
          expect('${pair.$1} ${pair.$2}'.toLowerCase().contains('card'), isFalse);
        }
      }
    });
  });

  group('resolveLocalLocation', () {
    // Mid-winter: the UK is at UTC+0, where the old guess returned plain UTC.
    final winter = DateTime.utc(2026, 12, 11, 12).millisecondsSinceEpoch;

    test('a valid IANA id wins over the offset guess (UK in winter is Europe/London, not UTC)', () {
      expect(NotificationService.resolveLocalLocation('Europe/London', 0, nowMs: winter).name, 'Europe/London');
      expect(NotificationService.resolveLocalLocation('America/Chicago', -360, nowMs: winter).name, 'America/Chicago');
    });

    test('the real zone keeps the wall-clock time after DST (the old UTC guess shifted by an hour)', () {
      final loc = NotificationService.resolveLocalLocation('Europe/London', 0, nowMs: winter);
      final summer = tz.TZDateTime(loc, 2027, 7, 1, 8, 15);
      expect(summer.timeZoneOffset.inHours, 1);
      expect(summer.toUtc().hour, 7);
    });

    test('unknown, empty or null id falls back to the offset guess', () {
      expect(NotificationService.resolveLocalLocation('Mars/Olympus', 180, nowMs: winter).name, 'Europe/Istanbul');
      expect(NotificationService.resolveLocalLocation('', 0, nowMs: winter).name, 'UTC');
      expect(NotificationService.resolveLocalLocation(null, 330, nowMs: winter).name, 'Asia/Kolkata');
      expect(NotificationService.resolveLocalLocation('  ', 540, nowMs: winter).name, 'Asia/Tokyo');
    });

    test('an offset nobody uses still resolves to something valid', () {
      final loc = NotificationService.resolveLocalLocation(null, 765, nowMs: winter); // +12:45 Chatham (winter DST rules)
      expect(loc.timeZone(winter).offset, isIn([765 * 60000, 0]));
    });
  });
}
