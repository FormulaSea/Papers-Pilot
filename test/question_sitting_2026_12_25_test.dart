import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/screens/question_pager.dart';
import 'package:paperpilot/screens/questions_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';

Map<String, dynamic> mcq(int id, {int marks = 1}) => {
      'db_id': id,
      'title': 'Q$id',
      'subject_name': 'IB Physics',
      'topic': 'Waves',
      'paper': 'Paper 1A',
      'level': 'SL',
      'marks': marks,
      'marks_verified': true,
      'is_mcq': true,
      'mcq_answer': 'B',
      'question_text': 'Question number $id',
      'mastery_status': '',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final asked = <http.Request>[];
  late Directory tmp;
  late DateTime now;
  http.Response json(Object body) => http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});

  AppState start([http.Response? Function(http.Request)? answer]) {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('pp_sit_');
    OfflineStore.instance
      ..configureTestDirectories(tmp)
      ..setUserScope(7);
    asked.clear();
    now = DateTime(2026, 12, 25, 10);
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient((r) async {
        asked.add(r);
        return answer?.call(r) ?? json({});
      });
    return AppState()
      ..clock = (() => now)
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({'id': 7, 'username': 'u', 'my_subjects': [{'subject': 'IB Physics', 'level': 'SL'}]});
  }

  tearDown(() {
    Api.instance.testClient = http.Client();
    tmp.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 40; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5))); // writes to the phone's storage take several turns
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> show(WidgetTester t, AppState s, Widget page) async {
    t.view.physicalSize = const Size(412, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider.value(value: s), ChangeNotifierProvider(create: (_) => NavController()..goPractice(0))],
      child: MaterialApp(theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')), home: Scaffold(body: page)),
    ));
    await settle(t);
  }

  List<Map> attempts() => [for (final r in asked) if (r.url.path.endsWith('/attempt')) jsonDecode(r.body) as Map];

  testWidgets('going back to a question shows its answer, and it cannot be answered again', (t) async {
    await show(t, start(), QuestionPager(questions: [Question(mcq(1)), Question(mcq(2))]));
    await t.tap(find.text('A').first);
    await settle(t);
    expect(attempts(), hasLength(1));
    await t.tap(find.byTooltip('Next question'));
    await settle(t);
    await t.tap(find.byTooltip('Previous question'));
    await settle(t);
    expect(find.textContaining('Official answer: B'), findsWidgets);
    await t.tap(find.text('B').first);
    await settle(t);
    expect(attempts(), hasLength(1));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a timed paper stays timed when its clock is tapped, and a quick one is logged', (t) async {
    await show(t, start(), QuestionPager(questions: [Question(mcq(1))], timedMinutes: 25));
    await t.tap(find.textContaining(RegExp(r'^2[45]:\d\d$')).first);
    await settle(t);
    await t.tap(find.text('B').first);
    await settle(t);
    await t.pumpWidget(const SizedBox());
    await settle(t);
    final log = asked.where((r) => r.url.path == '/api/sessions').toList();
    expect(log, hasLength(1));
    expect(jsonDecode(log.single.body), containsPair('mode', 'timed'));
  });

  testWidgets('the stopwatch starts at zero when it is switched on', (t) async {
    await show(t, start(), QuestionPager(questions: [Question(mcq(1))]));
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    await t.tap(find.text('Timer'));
    await t.pump();
    expect(find.text('00:00'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  test('the filter lists of the server and of the phone are read alike', () async {
    final f = readFacets({
      'subjects': [{'name': 'IB Physics', 'count': 3, 'group': 'G4'}],
      'subject_groups': [{'group': 'G4', 'subjects': [{'name': 'IB Physics', 'topics': [{'name': 'Waves', 'count': 3}]}]}],
      'papers': [['Paper 1A', 2], ['Paper 1B', 1]],
      'topics': [{'name': 'Waves', 'count': 3}],
    });
    expect([for (final p in f['papers'] as List) p['name']], ['Paper 1A', 'Paper 1B']);
    expect(((f['subjects'] as List).single['topics'] as List).single['name'], 'Waves');
    final s = start();
    await s.store.writeVaultQuestions([mcq(1), {...mcq(2), 'paper': 'Paper 2', 'topic': 'Heat'}]);
    final o = readFacets((await s.store.queryOfflineBank(mySubjects: s.user!.subjects))['facets']);
    expect([for (final p in o['papers'] as List) p['name']], ['Paper 1A', 'Paper 2']);
    expect([for (final x in o['topics'] as List) x['name']]..sort(), ['Heat', 'Waves']);
    expect((o['subjects'] as List).single['name'], 'IB Physics');
    expect((o['subjects'] as List).single['topics'], hasLength(2));
  });

  testWidgets('a timed paper is filled from the whole list, not from its first page', (t) async {
    final s = start((r) {
      if (r.url.path != '/api/bank') return null;
      final size = int.parse(r.url.queryParameters['page_size'] ?? '15');
      return json({'questions': [for (var i = 1; i <= (size > 60 ? 60 : size); i++) mcq(i)], 'total': 60, 'total_matching': 60, 'page': 1, 'total_pages': 4,
        'facets': {'subjects': [{'name': 'IB Physics', 'count': 60}]}});
    });
    s.timedMinutes = 60;
    await show(t, s, const QuestionsScreen());
    await t.tap(find.text('Timed').first);
    await settle(t);
    await t.tap(find.textContaining(RegExp(r'^Start \d+ minutes')));
    await settle(t);
    expect(find.text('1 / 50'), findsOneWidget); // 60 minutes at 1.2 minutes a mark
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });
}
