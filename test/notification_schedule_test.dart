import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/local_analytics.dart';
import 'package:paperpilot/core/notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
    List<Map<String, dynamic>> papers(int n, String paper) => [for (var i = 0; i < n; i++) {'id': 100 + i, 'paper': paper}];
    bool done(List<Map<String, dynamic>> a, [List<Map<String, dynamic>> vq = const []]) => NotificationService.streakDoneToday(
        home: home(false), homeFresh: true, localAttempts: a, vaultQuestions: vq, now: now);

    test('the server\'s rule, as the offline Today screen applies it', () {
      expect(done(answered(5), papers(5, 'Paper 1')), isTrue, reason: 'the daily goal, any paper');
      expect(done(answered(4), papers(4, 'Paper 1')), isFalse, reason: '4 points');
      expect(done(answered(3), papers(3, 'Paper 2')), isTrue, reason: '3 different questions, 9 points');
      expect(done(answered(3), [...papers(2, 'Paper 1'), {'id': 102, 'paper': 'Paper 2'}]), isTrue, reason: '5 points');
      expect(done(answered(3), papers(3, 'Paper 1')), isFalse, reason: '3 points');
      expect(done(answered(2), papers(2, 'Paper 2')), isFalse, reason: 'fewer than 3 questions never lock it');
    });
    test('without offline vault, unknown/Paper 1 attempts stay conservative while Paper 2 attempts still count', () {
      expect(done(answered(3)), isFalse, reason: 'unknown paper without vault must not assume 3 pts per question');
      final p1NoVault = [for (var i = 0; i < 3; i++) {'qid': 200 + i, 'paper': 'Paper 1', 'at': '2026-12-11T1$i:00:00.000'}];
      expect(done(p1NoVault), isFalse, reason: '3 Paper 1 attempts = 3 pts without vault');
      final p2NoVault = [for (var i = 0; i < 3; i++) {'qid': 300 + i, 'paper': 'Paper 2', 'at': '2026-12-11T1$i:00:00.000'}];
      expect(done(p2NoVault), isTrue, reason: '3 Paper 2 attempts carry paper metadata = 9 pts without vault');
    });
    test('a written Paper 1 question counts 3, as on the server', () {
      int pts(String paper, String subject, [bool mcq = false]) => LocalAnalytics.streakPoints(paper: paper, subject: subject, isMcq: mcq);
      expect([pts('Paper 1', 'IB Physics'), pts('Paper 1A', 'IB Biology'), pts('1', 'IB Chemistry'), pts('Paper 1', ''), pts('Paper 1', 'IB Economics', true)], everyElement(1));
      expect([pts('Paper 1', 'IB Mathematics: Analysis and Approaches'), pts('Paper 1', 'IB Economics'), pts('Paper 1B', 'IB Physics'), pts('Paper 2', 'IB Physics', true), pts('Paper 3', '')], everyElement(3));
      final maths = [for (var i = 0; i < 3; i++) {'qid': 100 + i, 'paper': 'Paper 1', 'subject': 'IB Mathematics: Analysis and Approaches', 'at': '2026-12-11T1$i:00:00.000'}];
      expect(done(maths), isTrue, reason: '3 long questions, 9 points');
      final home2 = LocalAnalytics.buildOfflineHome(const [], [for (final a in maths) {...a, 'at': DateTime.now().toIso8601String()}]);
      expect(asBool(asMap(home2['streak'])['today_done']), isTrue, reason: 'Today without a connection');
    });
    test('repeats and other days do not count', () {
      final dup = [...answered(2), {'qid': 100, 'at': '2026-12-11T19:00:00.000'}];
      expect(done(dup), isFalse, reason: 'the same question twice counts once');
      expect(done(answered(9, day: '2026-12-10')), isFalse, reason: 'yesterday does not count');
      expect(NotificationService.todayQuestionIds(dup, now), {100, 101});
    });
  });

  group('server check before the late alerts', () {
    final now = tz.TZDateTime(tz.UTC, 2026, 12, 11, 18, 0);
    PlannedReminder r(String kind, int h, int m, [int d = 0]) =>
        PlannedReminder(id: 1, kind: kind, when: tz.TZDateTime(tz.UTC, 2026, 12, 11 + d, h, m), title: '', body: '');

    test('one check per late alert, 15 minutes before it, named by day and kind', () {
      final c = NotificationService.streakCheckDelays(
          [r('morning', 8, 0, 1), r('main', 19, 30), r('risk', 22, 0), r('last', 23, 15), r('risk', 22, 0, 1)], now);
      expect(c, [
        ('2026-12-11-risk', const Duration(hours: 3, minutes: 45)),
        ('2026-12-11-last', const Duration(hours: 5)),
        ('2026-12-12-risk', const Duration(hours: 27, minutes: 45)),
      ]);
    });
    test('a check whose moment has passed runs right away', () {
      expect(NotificationService.streakCheckDelays([r('last', 18, 5)], now), [('2026-12-11-last', Duration.zero)]);
    });

    group('checkStreakFromServer', () {
      final svc = NotificationService.instance;
      late int fetches, relocks;
      setUp(() {
        SharedPreferences.setMockInitialValues({});
        svc.prefs = const NotificationPrefs();
        fetches = 0;
        relocks = 0;
      });
      Future<bool> check(Object reply) => svc.checkStreakFromServer(
            fetchHome: () async {
              fetches++;
              if (reply is Exception) throw reply;
              return {'streak': {'today_done': reply}};
            },
            onLocked: () async => relocks++,
          );

      test('locked on the server (e.g. on the website): today\'s alerts are re-planned away, once', () async {
        expect(await check(true), isTrue);
        expect(relocks, 1);
        expect(await check(true), isTrue);
        expect((fetches, relocks), (1, 1), reason: 'already known for today: no second request');
      });
      test('not locked, or no answer: the alerts stay', () async {
        expect(await check(false), isFalse);
        expect(await check(Exception('offline')), isFalse);
        expect(relocks, 0);
      });
      test('streak reminders off: nothing is asked', () async {
        svc.prefs = const NotificationPrefs(streakReminder: false);
        expect(await check(true), isFalse);
        expect(fetches, 0);
      });
    });
  });

  group('offline home and a cached home from another day', () {
    final today = DateTime.now();
    String key(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    Map<String, dynamic> cached(DateTime day) => {
          'calendar': [{'date': key(day), 'count': 6, 'is_today': true}],
          'streak': {'today_done': true, 'today_distinct_questions': 6, 'daily_goal_questions': 5},
        };
    bool todayDone(Map<String, dynamic> h) => asBool(asMap(LocalAnalytics.buildOfflineHome(const [], const [], cachedHome: h)['streak'])['today_done']);

    test('yesterday\'s "done" is not today\'s', () {
      expect(todayDone(cached(today.subtract(const Duration(days: 1)))), isFalse);
    });
    test('a home fetched today still counts', () {
      expect(todayDone(cached(today)), isTrue);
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
