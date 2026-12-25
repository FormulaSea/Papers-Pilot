import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/screens/packs_screen.dart';
import 'package:paperpilot/screens/shell.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The pack builder has its own button in the phone bar and in the tablet rail.
void main() {
  Finder button(String label) =>
      find.byWidgetPredicate((w) => w is Semantics && w.properties.button == true && w.properties.label == label && w.properties.selected != null);
  bool lit(WidgetTester t, String label) => t.widget<Semantics>(button(label)).properties.selected!;

  for (final (name, size, scale) in const [
    ('small phone', Size(320, 640), 1.0),
    ('small phone, large text', Size(320, 640), 2.0),
    ('phone', Size(360, 780), 1.0),
    ('large phone', Size(430, 932), 1.0),
    ('small tablet', Size(700, 500), 1.0),
    ('tablet', Size(800, 1280), 1.0),
    ('wide tablet', Size(1280, 800), 1.0),
  ]) {
    testWidgets('Packs in the menu: $name', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = AppState();
      addTearDown(state.dispose);
      await tester.pumpWidget(MultiProvider(
        providers: [ChangeNotifierProvider.value(value: state), ChangeNotifierProvider(create: (_) => Updater())],
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          builder: (context, child) =>
              MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
          home: const AppShell(),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));

      Future<void> tap(String label) async {
        await tester.ensureVisible(button(label));
        await tester.tap(button(label));
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull, reason: label);
      }

      for (final l in ['Today', 'Questions', 'Packs', 'Cards', 'Notes', 'Progress']) {
        expect(button(l), findsOneWidget, reason: l);
        final r = tester.getSize(button(l));
        expect(r.height, greaterThanOrEqualTo(48), reason: '$l is tall enough to touch');
        expect(r.width, greaterThanOrEqualTo(44), reason: '$l is wide enough to touch');
      }

      if (size.width < 700) {
        // All six labels have one size and one line, so the icons line up.
        final heights = [
          for (final l in ['Today', 'Questions', 'Packs', 'Cards', 'Notes', 'Progress'])
            tester.getRect(find.descendant(of: button(l), matching: find.text(l))).height
        ]..sort();
        expect(heights.last - heights.first, lessThan(.3), reason: 'label heights: $heights');
      }

      await tap('Packs');
      expect(find.byType(PacksScreen).hitTestable(), findsOneWidget);
      expect((lit(tester, 'Packs'), lit(tester, 'Questions')), (true, false));

      // Leaving with the pack builder open: Questions opens the questions, Packs comes back to the builder.
      await tap('Cards');
      expect((lit(tester, 'Packs'), lit(tester, 'Cards')), (false, true));
      await tap('Questions');
      expect(find.byType(PacksScreen).hitTestable(), findsNothing);
      expect((lit(tester, 'Packs'), lit(tester, 'Questions')), (false, true));
      await tap('Packs');
      final nav = Provider.of<NavController>(tester.element(find.byType(PacksScreen)), listen: false);
      expect((nav.index, nav.practiceTab), (1, 2));

      // The phone's back button goes from the pack builder to the questions.
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 400));
      expect((nav.index, nav.practiceTab), (1, 0));
    });
  }
}
