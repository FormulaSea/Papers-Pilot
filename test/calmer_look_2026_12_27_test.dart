import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/common.dart';

/// The website's calmer look (Dec 2026): six text sizes, badges and dots only for exceptions, buttons that say
/// what they do, no coloured left edges.
void main() {
  test('every text size asked for becomes one of six', () {
    for (var s = 8.0; s <= 40; s += .5) {
      expect(PPType.steps, contains(PPType.step(s)), reason: '$s');
    }
    expect([11.0, 12.5, 13.5, 15.0, 17.0, 18.0, 22.0, 26.0, 32.0, 60.0].map(PPType.step), [12, 14, 14, 16, 16, 20, 20, 28, 34, 60]);
  });

  testWidgets('all four kinds of text keep to the six sizes', (t) async {
    late BuildContext c;
    await t.pumpWidget(MaterialApp(
        theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')), home: Builder(builder: (x) { c = x; return const SizedBox(); })));
    for (final st in [PPType.display(c, size: 19), PPType.body(c, size: 13), PPType.mono(c, size: 10.5), PPType.serif(c, size: 17)]) {
      expect(PPType.steps, contains(st.fontSize));
    }
  });

  test('a level is shown only when it is not the student\'s own', () {
    final mine = [SubjectPref('IB Physics', 'HL')];
    expect(otherLevel(mine, 'IB Physics', 'HL'), '');
    expect(otherLevel(mine, 'IB Physics', 'SL'), 'SL');
    expect(otherLevel(mine, 'IB Biology', 'HL'), 'HL');
  });

  testWidgets('the dot on the picture means offline or not saved', (t) async {
    late PPColors c;
    await t.pumpWidget(MaterialApp(
        theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')), home: Builder(builder: (x) { c = PPColors.of(x); return const SizedBox(); })));
    expect([syncColor(c, 0), syncColor(c, 1)], [null, null]);
    expect(syncColor(c, 2), isNotNull);
    expect(syncColor(c, 3), isNotNull);
  });

  testWidgets('what was cleared comes back with Undo', (t) async {
    var back = false;
    await t.pumpWidget(MaterialApp(
        theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
        home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => toastUndo(c, 'Pack cleared', () => back = true), child: const Text('go'))))));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    await t.tap(find.text('Undo'));
    expect(back, isTrue);
  });

  test('no arrows or bare words on buttons, no long dashes in what a student reads', () {
    final bare = RegExp(r"PPButton\(\s*'(OK|Yes|No|Start|Save|Reset|Clear|Delete|Remove|Continue|Retry|Submit)'");
    final arrow = RegExp(r"PPButton\([^\n]*(→|trailingIcon: 'arrow-right')");
    final dash = RegExp(r"'[^'\n]*\w — \w[^'\n]*'");
    final wrong = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final name = f.uri.pathSegments.last;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i].trimLeft();
        if (l.startsWith('//')) continue;
        final code = l.split(' // ').first;
        if (bare.hasMatch(code) || (arrow.hasMatch(code) && !code.contains('nextLabel')) || dash.hasMatch(code)) wrong.add('$name:${i + 1} ${code.trim()}');
      }
    }
    expect(wrong, isEmpty);
  });
}
