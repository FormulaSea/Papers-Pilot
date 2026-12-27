import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/screens/shell.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/motion.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/common.dart';
import 'package:paperpilot/widgets/data_booklet_edge.dart';

const bookletManifest = {
  'booklets': {
    'physics': {'id': 'physics', 'subject_keywords': ['physics'], 'pages': 30, 'accent': '#2563EB', 'v': '1', 'url': '/x'},
  },
};

Widget _app(Widget home, {bool still = false}) => MaterialApp(
      theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: still), child: child!),
      home: home,
    );

double _scaleOf(WidgetTester t, Finder button) =>
    t.widget<AnimatedScale>(find.descendant(of: button, matching: find.byType(AnimatedScale)).first).scale;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the data booklet tab has round corners', (t) async {
    DataBookletRegistry.instance.debugSeed(bookletManifest);
    await t.pumpWidget(_app(const Scaffold(body: Stack(children: [DataBookletEdge(subject: 'Physics', paper: 'Paper 2', year: 2025)]))));
    await t.pump();
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.text('PHYS DATA'), findsOneWidget);
    final box = t.widgetList<Container>(find.ancestor(of: find.text('PHYS DATA'), matching: find.byType(Container))).map((c) => c.decoration).whereType<BoxDecoration>().first;
    expect(box.border!.isUniform, isTrue, reason: 'a border of several colours is painted without its round corners');
    expect((box.borderRadius! as BorderRadius).topLeft.x, greaterThanOrEqualTo(12));
  });

  testWidgets('a button gives way while it is held, and not when animations are off', (t) async {
    var taps = 0;
    final b = find.byType(PPButton);
    await t.pumpWidget(_app(Scaffold(body: Center(child: PPButton('Start', trailingIcon: 'arrow-right', onPressed: () => taps++)))));
    final g = await t.startGesture(t.getCenter(b));
    await t.pump();
    expect(_scaleOf(t, b), PPMotion.pressScaleSmall);
    await g.up();
    await t.pumpAndSettle();
    expect((_scaleOf(t, b), taps), (1.0, 1));

    await t.pumpWidget(_app(Scaffold(body: Center(child: PPButton('Start', onPressed: () {}))), still: true));
    expect(find.descendant(of: b, matching: find.byType(AnimatedScale)), findsNothing);
  });

  for (final still in [false, true]) {
    testWidgets('the highlight of the bottom bar moves to the chosen tab${still ? ' at once without animations' : ''}', (t) async {
      t.view.physicalSize = const Size(412, 915);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final s = AppState()..user = User.fromJson({'id': 1, 'username': 'k'});
      addTearDown(s.dispose);
      await t.pumpWidget(MultiProvider(
        providers: [ChangeNotifierProvider.value(value: s), ChangeNotifierProvider(create: (_) => Updater())],
        child: _app(const AppShell(), still: still),
      ));
      await t.pump(const Duration(milliseconds: 100));
      final pill = find.descendant(of: find.byType(AnimatedAlign), matching: find.byType(DecoratedBox));
      double off(String label) => (t.getCenter(pill).dx - t.getCenter(find.text(label).last).dx).abs();
      expect(off('Today'), lessThan(2));
      await t.tap(find.text('Library').last);
      await t.pump();
      if (!still) {
        await t.pump(const Duration(milliseconds: 40));
        expect(off('Today'), greaterThan(5));
        expect(off('Library'), greaterThan(5));
        await t.pump(const Duration(milliseconds: 700));
      }
      await t.pump();
      expect(off('Library'), lessThan(2));
      expect(t.takeException(), isNull);
    });
  }
}
