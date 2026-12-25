import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/screens/questions_screen.dart';
import 'package:paperpilot/screens/settings_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/common.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final asked = <http.Request>[];

  http.Response json(Object body) => http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});

  AppState start(http.Response Function(http.Request) answer) {
    SharedPreferences.setMockInitialValues({});
    asked.clear();
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient((r) async {
        asked.add(r);
        return answer(r);
      });
    return AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({'id': 7, 'username': 'u', 'my_subjects': [
        {'subject': 'IB Physics', 'level': 'SL'},
        {'subject': 'IB Chemistry', 'level': 'HL'},
      ]});
  }

  tearDown(() => Api.instance.testClient = http.Client());

  Future<void> show(WidgetTester t, AppState s, Widget page) async {
    t.view.physicalSize = const Size(412, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(s.dispose);
    await t.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider.value(value: s), ChangeNotifierProvider(create: (_) => Updater())],
      child: MaterialApp(theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')), home: Scaffold(body: page)),
    ));
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  test('one subject keeps to the level the student takes it at', () {
    final mine = start((_) => json({})).user!.subjects;
    String? level(BankFilters f) => f.query(1, 15, true, myLevel: levelTaken(mine, f.subject))['level'];
    expect(level(BankFilters()..subject = 'IB Physics'), 'SL');
    expect(level(BankFilters()..subject = 'IB Chemistry'), 'HL');
    expect(level(BankFilters()..subject = 'IB History'), isNull); // not one of theirs: nothing is hidden
    expect(level(BankFilters()), isNull); // my subjects: the server knows each level
    expect(level(BankFilters()..subject = 'IB Physics'..level = 'ALL'), 'ALL');
    expect(level(BankFilters()..subject = 'IB Physics'..level = 'HL'), 'HL');
    expect(level(BankFilters()..subject = 'IB Physics'..myOnly = false), isNull);
    expect(levelChoices(mine, 'IB Physics').map((e) => e.$1), ['', 'ALL', 'HL', 'SL']);
    expect(levelChoices(mine, 'IB History').map((e) => e.$1), ['', 'HL', 'SL']);
  });

  testWidgets('topics chosen for an exam are shown and stay after a save', (t) async {
    final s = start((r) {
      if (r.url.path == '/api/topics') return json({'topics': ['A.1 Kinematics', 'A.2 Forces', 'A.3 Work']});
      return json({
        'enabled': true,
        'exam_calendar': [
          {'subject': 'IB Physics', 'exam_date': '2027-05-04', 'responsible_topics': ['A.1 Kinematics', 'A.2 Forces']},
        ],
      });
    });
    await show(t, s, const StudyPlanPage());
    expect(find.textContaining('2 topics'), findsOneWidget);
    await t.tap(find.textContaining('2 topics'));
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 300));
    }
    await t.tap(find.text('Save topics'));
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 300));
    }
    final sent = jsonDecode(asked.lastWhere((r) => r.method == 'PUT').body) as Map;
    expect(sent['responsible_topics'], {'IB Physics': ['A.1 Kinematics', 'A.2 Forces']});
  });
}
