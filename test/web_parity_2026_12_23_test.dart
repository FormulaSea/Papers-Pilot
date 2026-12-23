import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/languages.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/screens/coursework_steps.dart';
import 'package:paperpilot/screens/languages_screen.dart';
import 'package:paperpilot/screens/settings_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';

Widget _wrap(Widget child, AppState s, {PPTheme look = PPTheme.light}) => MultiProvider(
      providers: [ChangeNotifierProvider.value(value: s), ChangeNotifierProvider(create: (_) => Updater())],
      child: MaterialApp(theme: buildTheme(look, accentFor(look, 'clay')), home: child),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('language work edited in two places keeps the newer edit of each item', () {
    final m = LangStore.merge({
      'works': {
        'w1': {'u': 5, 'title': 'mine', 'quotes': {'q1': {'u': 1, 't': 'a'}}},
      },
      'vocab': {'x': {'u': 9, 'box': 3}},
      'oral': {'u': 7, 'issue': 'mine', 'runs': [{'at': 1}, {'at': 2}]},
    }, {
      'works': {
        'w1': {'u': 6, 'title': 'theirs', 'quotes': {'q2': {'u': 2, 't': 'b'}}},
      },
      'vocab': {'x': {'u': 4, 'box': 1}, 'y': {'u': 1, 'box': 2}},
      'oral': {'u': 3, 'issue': 'theirs', 'runs': [{'at': 2}, {'at': 3}]},
    });
    expect(m['works']['w1']['title'], 'theirs');
    expect((m['works']['w1']['quotes'] as Map).keys, containsAll(['q1', 'q2']));
    expect(m['vocab']['x']['box'], 3);
    expect(m['vocab']['y']['box'], 2);
    expect(m['oral']['issue'], 'mine');
    expect([for (final r in m['oral']['runs']) r['at']], [1, 2, 3]);
  });

  test('language answers ignore case and punctuation, and a true/false needs its reason', () {
    expect(langAnswerRight({'t': 'word', 'a': ['l’école']}, "L'école!", ''), isTrue);
    expect(langAnswerRight({'t': 'mc', 'a': 2}, '2', ''), isTrue);
    expect(langAnswerRight({'t': 'tf', 'a': true, 'j': ['every day']}, 't', ''), isFalse);
    expect(langAnswerRight({'t': 'tf', 'a': true, 'j': ['every day']}, 't', 'She goes every day.'), isTrue);
  });

  testWidgets('a coursework step can be ticked, and the count follows', (t) async {
    t.view.physicalSize = const Size(412, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(CWSteps.load);
    final s = AppState()
      ..auth = AuthStatus.signedOut
      ..user = User.fromJson({'id': 1, 'username': 'k', 'subjects': [{'subject': 'Physics', 'level': 'HL'}]});
    addTearDown(s.dispose);
    final doc = CWSteps.docs('IA', ['Physics']).single;
    expect(doc.key, 'ia_physics');
    await t.pumpWidget(_wrap(const Scaffold(body: SingleChildScrollView(child: CourseworkChecklist(kind: 'IA'))), s));
    await t.pump();
    expect(find.text('0 of ${doc.count}'), findsOneWidget);
    await t.tap(find.text(doc.steps.first.items.first));
    await t.pumpAndSettle();
    expect(find.text('1 of ${doc.count}'), findsOneWidget);
    expect(s.coursework['ia_physics']['done'], ['${doc.steps.first.id}0']);
  });

  testWidgets('history students pick their course, and each course keeps its own ticks', (t) async {
    t.view.physicalSize = const Size(412, 2200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(CWSteps.load);
    final s = AppState()
      ..auth = AuthStatus.signedOut
      ..user = User.fromJson({'id': 1, 'username': 'k', 'my_subjects': [{'subject': 'IB Physics', 'level': 'HL'}, {'subject': 'IB History', 'level': 'HL'}]});
    addTearDown(s.dispose);
    await t.pumpWidget(_wrap(const Scaffold(body: SingleChildScrollView(child: CourseworkChecklist(kind: 'IA'))), s));
    await t.pumpAndSettle();
    await t.tap(find.text('History'));
    await t.pumpAndSettle();
    await t.tap(find.text('One clear question, about events at least ten years ago'));
    await t.pumpAndSettle();
    await t.tap(find.text('2028 or later'));
    await t.pumpAndSettle();
    expect(find.textContaining('24 marks'), findsOneWidget);
    expect(find.text('0 of 16'), findsOneWidget);
    await t.tap(find.text('One focused question that needs a judgement, not a description'));
    await t.pumpAndSettle();
    expect(find.text('1 of 16'), findsOneWidget);
    expect((s.coursework['ia_history']['done'] as List).toSet(), {'q0', 'n2028'});
    expect(s.coursework['ia_history_2028']['done'], ['q0']);
    await t.tap(find.text('Up to 2027'));
    await t.pumpAndSettle();
    expect(find.textContaining('25 marks'), findsOneWidget);
    // By its name, and by itself once the old course has ended.
    expect(CWSteps.docs('IA', ['IB History (First Assessment 2028)']).single.key, 'ia_history_2028');
    List<Object> look(String subject, DateTime now, [Map<String, dynamic> found = const {}]) {
      final d = CWSteps.docs('IA', [subject], now: now, found: found).single;
      return [d.key, d.until, d.steps.isNotEmpty];
    }

    const maths = 'IB Mathematics: Analysis & Approaches';
    expect(look('IB History', DateTime(2028, 1, 1)), ['ia_history_2028', 0, true]);
    expect(look(maths, DateTime(2027, 5, 1)), ['ia_maths', 0, true]);
    expect(look(maths, DateTime(2027, 8, 20)), ['ia_maths', 2028, true]);
    expect(look(maths, DateTime(2029, 1, 2)), ['ia_maths_2029', 0, false]);
    final found = {
      'math': {'from': 2029, 'crit': [['Communication', 5], ['Reasoning', 15]], 'words': '2,500', 'sites': ['a.org', 'b.org', 'c.org']},
      'sci': {'from': 2032, 'crit': [['Design', 12], ['Conclusion', 12]], 'words': '', 'sites': ['a.org']},
    };
    expect(look(maths, DateTime(2029, 1, 2), found), ['ia_maths_2029', 0, true]);
    expect(CWSteps.docs('IA', [maths], now: DateTime(2029, 1, 2), found: found).single.facts, 'Up to 2,500 words · 20 marks');
    expect(look('IB Physics', DateTime(2030, 8, 1), found), ['ia_physics', 2031, true]);
    expect(look('IB Physics', DateTime(2032, 1, 5), found), ['ia_physics_2032', 0, true]);
  });

  testWidgets('the exam line of a checklist fits every screen and theme, with large text', (t) async {
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.runAsync(CWSteps.load);
    final s = AppState()
      ..auth = AuthStatus.signedOut
      ..user = User.fromJson({'id': 1, 'username': 'k', 'my_subjects': [{'subject': 'IB History', 'level': 'HL'}, {'subject': 'IB Physics', 'level': 'HL'}]});
    addTearDown(s.dispose);
    t.view.devicePixelRatio = 1;
    for (final look in PPTheme.values) {
      for (final size in const [Size(320, 640), Size(412, 915), Size(915, 412), Size(820, 1180), Size(1280, 800)]) {
        for (final scale in [1.0, 2.0]) {
          t.view.physicalSize = size;
          t.platformDispatcher.textScaleFactorTestValue = scale;
          await t.pumpWidget(_wrap(const Scaffold(body: SingleChildScrollView(child: CourseworkChecklist(kind: 'IA'))), s, look: look));
          await t.pumpAndSettle();
          expect(t.takeException(), isNull, reason: '$look $size x$scale');
          expect(find.text('2028 or later'), findsOneWidget, reason: '$look $size x$scale');
        }
      }
    }
  });

  testWidgets('settings can be searched, and every page of it opens without an error', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = AppState()..user = User.fromJson({'id': 1, 'username': 'k'});
    addTearDown(s.dispose);
    await t.pumpWidget(_wrap(const SettingsScreen(), s));
    await t.enterText(find.byType(TextField), 'password');
    await t.pump();
    expect(find.text('Security'), findsOneWidget);
    expect(find.text('Appearance'), findsNothing);
    for (final x in SettingsSection.values) {
      await t.pumpWidget(_wrap(SettingsScreen(key: ValueKey(x), section: x), s));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull, reason: x.name);
    }
  });
}
