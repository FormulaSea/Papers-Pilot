import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/notification_service.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Regression (2026-12-11): the AI coach returns several days of copy but only the first slot was
/// scheduled (one repeating alarm); the device zone was guessed from the UTC offset (UK -> UTC).
void main() {
  setUpAll(tzdata.initializeTimeZones);

  tz.Location london() => tz.getLocation('Europe/London');
  (String, String) offline(bool morning, int d, tz.TZDateTime when) => ('off-${morning ? 'm' : 'd'}-$d', 'body');

  List<PlannedReminder> plan(
    NotificationPrefs prefs, {
    List<(String, String)> aiDaily = const [],
    List<(String, String)> aiMorning = const [],
    tz.TZDateTime? now,
  }) =>
      NotificationService.planSchedule(
        now: now ?? tz.TZDateTime(london(), 2026, 12, 11, 10, 0),
        prefs: prefs,
        aiDaily: aiDaily,
        aiMorning: aiMorning,
        offlineCopy: offline,
      );

  group('planSchedule', () {
    test('7 days, max 2 per day, morning and evening at the configured times', () {
      final r = plan(const NotificationPrefs(morningHour: 7, morningMinute: 45, reminderHour: 20, reminderMinute: 5));
      // 10:00 now: today's 07:45 already passed, so 6 mornings + 7 evenings.
      expect(r.where((e) => e.morning).length, 6);
      expect(r.where((e) => !e.morning).length, 7);
      final perDay = <String, int>{};
      for (final e in r) {
        perDay.update('${e.when.year}-${e.when.month}-${e.when.day}', (v) => v + 1, ifAbsent: () => 1);
      }
      expect(perDay.values.every((n) => n <= 2), isTrue);
      expect(perDay.length, 7);
      for (final e in r.where((e) => e.morning)) {
        expect((e.when.hour, e.when.minute), (7, 45));
      }
      for (final e in r.where((e) => !e.morning)) {
        expect((e.when.hour, e.when.minute), (20, 5));
      }
    });

    test('ids are distinct and inside the reserved ranges', () {
      final r = plan(const NotificationPrefs());
      final ids = r.map((e) => e.id).toList();
      expect(ids.toSet().length, ids.length);
      for (final e in r) {
        expect(e.id, e.morning ? inInclusiveRange(4201, 4207) : inInclusiveRange(4101, 4107));
      }
    });

    test('AI slots map to consecutive days, then offline templates fill the rest', () {
      final r = plan(
        const NotificationPrefs(),
        aiDaily: [('a1', 'x'), ('a2', 'x'), ('a3', 'x'), ('a4', 'x')],
        aiMorning: [('m1', 'x')],
      );
      final eve = r.where((e) => !e.morning).toList()..sort((a, b) => a.when.compareTo(b.when));
      expect(eve.take(4).map((e) => e.title), ['a1', 'a2', 'a3', 'a4']);
      expect(eve.skip(4).map((e) => e.title), everyElement(startsWith('off-d-')));
      expect(eve.length, 7, reason: 'reminders never stop: remaining days use offline copy');
      final morn = r.where((e) => e.morning).toList()..sort((a, b) => a.when.compareTo(b.when));
      expect(morn.first.title, 'm1');
      expect(morn.skip(1).map((e) => e.title), everyElement(startsWith('off-m-')));
    });

    test('no AI data at all -> every day uses offline templates', () {
      final r = plan(const NotificationPrefs());
      expect(r, isNotEmpty);
      expect(r.map((e) => e.title), everyElement(startsWith('off-')));
    });

    test('a slot that already passed today is skipped, a later one is kept', () {
      final r = plan(const NotificationPrefs(reminderHour: 23, reminderMinute: 0, morningHour: 6, morningMinute: 0));
      final todayEve = r.where((e) => !e.morning && e.when.day == 11);
      final todayMorn = r.where((e) => e.morning && e.when.day == 11);
      expect(todayEve.length, 1);
      expect(todayMorn, isEmpty);
    });

    test('last occurrence of each kind repeats daily so reminders survive a closed app', () {
      final r = plan(const NotificationPrefs());
      for (final morning in [true, false]) {
        final of = r.where((e) => e.morning == morning).toList()..sort((a, b) => a.when.compareTo(b.when));
        expect(of.last.repeating, isTrue);
        expect(of.take(of.length - 1).any((e) => e.repeating), isFalse);
      }
    });

    test('master toggle off schedules nothing', () {
      expect(plan(const NotificationPrefs(enabled: false), aiDaily: [('a', 'b')]), isEmpty);
    });

    test('per-kind off toggles drop only that kind', () {
      final noStreak = plan(const NotificationPrefs(streakReminder: false));
      expect(noStreak.any((e) => !e.morning), isFalse);
      expect(noStreak.any((e) => e.morning), isTrue);
      final noBrief = plan(const NotificationPrefs(examBriefing: false));
      expect(noBrief.any((e) => e.morning), isFalse);
      expect(noBrief.any((e) => !e.morning), isTrue);
      expect(plan(const NotificationPrefs(streakReminder: false, examBriefing: false)), isEmpty);
    });

    test('wall-clock time is kept across a DST change (London, last Sunday of March)', () {
      final r = plan(const NotificationPrefs(streakReminder: false, morningHour: 8, morningMinute: 15),
          now: tz.TZDateTime(london(), 2027, 3, 25, 12, 0));
      expect(r.map((e) => (e.when.hour, e.when.minute)).toSet(), {(8, 15)});
      final offsets = r.map((e) => e.when.timeZoneOffset.inHours).toSet();
      expect(offsets, {0, 1}, reason: 'GMT before 28 Mar, BST after');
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
