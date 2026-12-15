import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/fcm_service.dart';
import 'package:paperpilot/core/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FCM remote push handling', () {
    test('streak_locked for today marks streak done and deduplicates repeats', () async {
      SharedPreferences.setMockInitialValues({});
      final now = DateTime(2026, 12, 15, 21, 10);

      final first = await NotificationService.instance.handleRemotePushData(
        {'type': 'streak_locked', 'day': '2026-12-15'},
        background: false,
        now: now,
      );
      expect(first, isTrue);

      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('pp_notif_streak_done_day'), '2026-12-15');

      // Duplicate push for the same day is ignored cleanly.
      final dup = await NotificationService.instance.handleRemotePushData(
        {'type': 'streak_locked', 'day': '2026-12-15'},
        background: false,
        now: now,
      );
      expect(dup, isFalse);
    });

    test('stale streak_locked from yesterday is ignored', () async {
      SharedPreferences.setMockInitialValues({});
      final now = DateTime(2026, 12, 15, 9, 0);

      final handled = await NotificationService.instance.handleRemotePushData(
        {'type': 'streak_locked', 'day': '2026-12-14'},
        background: false,
        now: now,
      );
      expect(handled, isFalse);

      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('pp_notif_streak_done_day'), isNull);
    });

    test('signed-out / paused state ignores incoming streak_locked push', () async {
      SharedPreferences.setMockInitialValues({'pp_notif_paused': true});
      final now = DateTime(2026, 12, 15, 21, 10);

      final handled = await NotificationService.instance.handleRemotePushData(
        {'type': 'streak_locked', 'day': '2026-12-15'},
        background: false,
        now: now,
      );
      expect(handled, isFalse);

      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('pp_notif_streak_done_day'), isNull);
    });

    test('FcmService is a safe no-op in headless Linux tests', () async {
      await FcmService.instance.init();
      expect(FcmService.instance.isReady, isFalse);
      await FcmService.instance.registerWithServer(Api.instance);
      await FcmService.instance.unregisterFromServer(Api.instance);
    });
  });
}
