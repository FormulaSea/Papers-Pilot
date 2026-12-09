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

  group('Mobile Live Guided Tour (Web Parity)', () {
    test('tour navigates to exact tab/subtab for every step and restores cleanly on cancel', () {
      final nav = NavController();
      final app = AppState();
      nav.go(2); // Start on Notes
      AppTourController.instance.attach(app, nav);

      AppTourController.instance.start();
      expect(AppTourController.instance.active, isTrue);
      expect(Api.tourSandboxActive, isFalse);
      expect(nav.index, 0); // Step 0 -> Today

      for (var i = 0; i < AppTourController.steps.length; i++) {
        final st = AppTourController.steps[i];
        expect(AppTourController.instance.stepIndex, i);
        expect(nav.index, st.navTab, reason: 'Step ${st.id} must show tab ${st.navTab}');
        if (st.practiceSubtab != null) {
          expect(nav.practiceTab, st.practiceSubtab, reason: 'Step ${st.id} must show practice subtab ${st.practiceSubtab}');
        }
        if (i < AppTourController.steps.length - 1) {
          AppTourController.instance.next();
        }
      }

      // Stepping backward restores exact previous tab
      AppTourController.instance.prev();
      expect(nav.index, AppTourController.steps[AppTourController.steps.length - 2].navTab);

      // Stopping mid-tour restores original tab (Notes = 2)
      AppTourController.instance.stop(completed: false);
      expect(AppTourController.instance.active, isFalse);
      expect(nav.index, 2);
    });

    for (final vp in const [
      ('phone_360x780', Size(360, 780)),
      ('landscape_844x390', Size(844, 390)),
      ('tablet_1280x800', Size(1280, 800)),
    ]) {
      testWidgets('Welcome sheet + all ${AppTourController.steps.length} steps render cleanly with zero overflow on ${vp.$1}', (tester) async {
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
              body: Column(
                children: [
                  Container(key: AppTourTargets.todayNextUp, height: 100, width: double.infinity, color: Colors.blue),
                  Container(key: AppTourTargets.todayQuickActions, height: 60, width: double.infinity, color: Colors.green),
                ],
              ),
              bottomNavigationBar: Row(
                children: [
                  for (var i = 0; i < 4; i++)
                    Expanded(
                      child: InkWell(
                        key: keys[i],
                        onTap: () => nav.go(i),
                        child: SizedBox(height: 56, child: Center(child: Text('Tab $i'))),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ));

        // 1. Welcome sheet
        AppTourController.instance.welcomeVisible = true;
        AppTourController.instance.notifyListeners();
        await tester.pumpAndSettle();
        expect(find.text('Show me around'), findsOneWidget);
        expect(find.text('Not now'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2. Start tour & step through every stop
        await tester.tap(find.text('Show me around'));
        await tester.pumpAndSettle();
        expect(AppTourController.instance.active, isTrue);
        expect(AppTourController.instance.stepIndex, 0);
        expect(tester.takeException(), isNull);

        for (var i = 0; i < AppTourController.steps.length - 1; i++) {
          await tester.tap(find.text('Next'));
          await tester.pumpAndSettle();
          expect(AppTourController.instance.stepIndex, i + 1);
          expect(nav.index, AppTourController.steps[i + 1].navTab);
          expect(tester.takeException(), isNull);
        }

        // Back then Finish
        await tester.tap(find.text('Back'));
        await tester.pumpAndSettle();
        expect(AppTourController.instance.stepIndex, AppTourController.steps.length - 2);
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Finish'));
        await tester.pumpAndSettle();
        expect(AppTourController.instance.active, isFalse);
        expect(nav.index, 0);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
