import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/ink.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pages(WidgetTester t, InkTools tools, List<InkDoc> docs) => t.pumpWidget(MaterialApp(
        theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
        home: Scaffold(
          body: Column(children: [
            for (final d in docs) SizedBox(width: 400, height: 250, child: InkLayer(doc: d, tools: tools, child: const SizedBox.expand())),
          ]),
        ),
      ));

  testWidgets('a pinch with one finger on each page leaves no ink', (t) async {
    final tools = InkTools()..tool = InkTool.pen;
    final a = InkDoc(), b = InkDoc();
    await pages(t, tools, [a, b]);
    final f1 = await t.startGesture(const Offset(200, 100), pointer: 1);
    final f2 = await t.startGesture(const Offset(200, 400), pointer: 2);
    tools.pinching.value = true; // the note reader sees both fingers
    await f1.moveBy(const Offset(0, -60));
    await f2.moveBy(const Offset(0, 60));
    await f1.up();
    tools.pinching.value = false;
    await f2.up();
    await t.pump(const Duration(seconds: 1));
    expect([a.objects, b.objects], [isEmpty, isEmpty]);
    // one finger draws as before
    final f = await t.startGesture(const Offset(100, 100), pointer: 3);
    await f.moveBy(const Offset(80, 20));
    await f.up();
    await t.pump(const Duration(seconds: 1));
    expect(a.objects, hasLength(1));
  });

  testWidgets('the eraser takes away a straight highlight anywhere along it', (t) async {
    final d = InkDoc(objects: [
      {'id': 'h', 'type': 'highlighter', 'points': [[0.1, 0.5], [0.9, 0.5]]},
      {'id': 'far', 'type': 'highlighter', 'points': [[0.1, 0.9], [0.9, 0.9]]},
    ]);
    await pages(t, InkTools()..tool = InkTool.eraser, [d]);
    await t.tapAt(const Offset(200, 125));
    await t.pump(const Duration(seconds: 1));
    expect([for (final o in d.objects) o['id']], ['far']);
  });
}
