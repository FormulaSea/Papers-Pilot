import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/app_tour.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppTourController.instance.stop(completed: false, restoreNav: false);
    Api.tourSandboxActive = false;
  });

  tearDown(() {
    AppTourController.instance.stop(completed: false, restoreNav: false);
    Api.tourSandboxActive = false;
  });

  group('Mobile Interactive App Tour & Zero-Mutation Sandbox', () {
    test('sandbox mode intercepts all mutating API calls and returns synthetic 200', () async {
      final nav = NavController();
      final app = AppState();
      AppTourController.instance.attach(app, nav);

      AppTourController.instance.start();
      expect(AppTourController.instance.active, isTrue);
      expect(Api.tourSandboxActive, isTrue);
      expect(app.tourSandboxActive, isTrue);

      // Mutating calls must NOT hit network and must return synthetic sandbox OK
      final rPost = await Api.instance.post('/api/bank/question/1/attempt', {'status': 'correct'});
      expect(rPost, isA<Map>());
      expect((rPost as Map)['sandbox'], isTrue);

      final rPut = await Api.instance.put('/api/bank/question/1/scratchpad', {'objects': []});
      expect((rPut as Map)['sandbox'], isTrue);

      // Outbox write must be a no-op during tour
      await app.queueOfflineWrite(method: 'POST', path: '/api/bank/question/1/attempt', body: {'status': 'wrong'});
      expect(app.outboxCount, 0);

      // Theme preview during tour must NOT persist to SharedPreferences and must restore on stop
      final origTheme = app.theme;
      app.setTheme(PPTheme.midnight);
      expect(app.theme, PPTheme.midnight);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('ib_studio_theme'), isNull);

      // Stopping tour mid-way cleanly restores sandbox flag, theme, and original tab
      nav.go(2);
      AppTourController.instance.stop(completed: false);
      expect(AppTourController.instance.active, isFalse);
      expect(Api.tourSandboxActive, isFalse);
      expect(app.tourSandboxActive, isFalse);
      expect(app.theme, origTheme);
      expect(nav.index, 0);
    });

    for (final vp in const [
      ('phone_360x780', Size(360, 780)),
      ('landscape_844x390', Size(844, 390)),
      ('tablet_1280x800', Size(1280, 800)),
    ]) {
      testWidgets('Welcome prompt + all 8 tour steps render cleanly with zero overflow on ${vp.$1}', (tester) async {
        tester.view.physicalSize = vp.$2;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final nav = NavController();
        final app = AppState();
        AppTourController.instance.attach(app, nav);
        final keys = List.generate(4, (_) => GlobalKey());

        await tester.pumpWidget(MaterialApp(
          theme: buildTheme(PPTheme.plum, accentFor(PPTheme.plum, null)),
          home: AppTourOverlay(
            tabKeys: keys,
            child: Scaffold(
              body: const Center(child: Text('Workspace')),
              bottomNavigationBar: Row(
                children: [
                  for (var i = 0; i < 4; i++)
                    Expanded(
                      child: InkWell(
                        key: keys[i],
                        onTap: () {
                          nav.go(i);
                          AppTourController.instance.notifyTabTapped(i);
                        },
                        child: SizedBox(height: 56, child: Center(child: Text('Tab $i'))),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ));

        // 1. Show Welcome Prompt -> verify both choices visible & zero overflow
        AppTourController.instance.welcomeVisible = true;
        AppTourController.instance.notifyListeners();
        await tester.pumpAndSettle();
        expect(find.text('Start Interactive Tour'), findsOneWidget);
        expect(find.text('I\'ll explore on my own'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2. Tap Start Interactive Tour -> verify Step 0, then Step 1 interactive hit barrier!
        await tester.tap(find.text('Start Interactive Tour'));
        await tester.pumpAndSettle();
        expect(AppTourController.instance.active, isTrue);
        expect(AppTourController.instance.stepIndex, 0);
        expect(tester.takeException(), isNull);

        // Advance to Step 1 (interactive: Practice / Tab 1 spotlighted)
        AppTourController.instance.next();
        await tester.pumpAndSettle();
        expect(AppTourController.instance.stepIndex, 1);
        expect(tester.takeException(), isNull);

        // Tapping an UN-SPOTLIGHTED tab (Tab 3) must be strictly blocked by _SpotlightHitBarrier
        await tester.tap(find.text('Tab 3'), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 50));
        expect(nav.index, isNot(3), reason: 'Non-spotlighted tabs must be blocked during tour');

        // Tapping the SPOTLIGHTED tab (Tab 1) passes straight through and auto-advances to Step 2
        await tester.tap(find.text('Tab 1'));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(AppTourController.instance.stepIndex, 2);
        expect(tester.takeException(), isNull);

        for (var s = 2; s < AppTourController.steps.length - 1; s++) {
          AppTourController.instance.next();
          await tester.pumpAndSettle();
          expect(AppTourController.instance.stepIndex, s + 1);
          expect(tester.takeException(), isNull);
        }

        // Go back 1 step then finish cleanly
        AppTourController.instance.prev();
        await tester.pumpAndSettle();
        expect(AppTourController.instance.stepIndex, AppTourController.steps.length - 2);
        AppTourController.instance.next();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Finish'));
        await tester.pumpAndSettle();
        expect(AppTourController.instance.active, isFalse);
        expect(Api.tourSandboxActive, isFalse);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
