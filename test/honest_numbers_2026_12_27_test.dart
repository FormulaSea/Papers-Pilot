import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/bank_filters.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/topic_units.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/screens/plan_calendar_screen.dart';
import 'package:paperpilot/screens/questions_screen.dart';
import 'package:paperpilot/screens/today_screen.dart';
import 'package:paperpilot/screens/you_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';

Map<String, dynamic> _unit(String topic, String code, int order, String label, {int n = 10, int tried = 0, double? pct, bool prev = false, String? key}) => {
      'topic': topic,
      'subject_name': 'IB Physics',
      'unit_key': '${prev ? 'prev:phys-2016' : 'phys-2025'}:$order',
      'unit_label': '$label${prev ? ' (previous syllabus)' : ''}',
      'unit_order': order,
      'syllabus_code': code,
      'filter_key': key ?? 'u:${prev ? 'phys-2016' : 'phys-2025'}:$code',
      'previous': prev,
      'total_questions': n,
      'unit_listed': n * 2,
      'attempted': tried,
      'correct': tried,
      'mastery_pct': pct,
    };

final _units = [
  _unit('Kinematics', 'A.1', 1, 'A · Space, time and motion', tried: 4, pct: 60),
  _unit('Forces and momentum', 'A.2', 1, 'A · Space, time and motion'),
  _unit('Mixed subtopics', '', 1, 'A · Space, time and motion', tried: 2, pct: 90, key: 'u:phys-2025:A*'),
  _unit('Thermal energy transfers', 'B.1', 2, 'B · Particulate nature of matter', tried: 3, pct: 20),
  _unit('Mixed subtopics', '', 2, 'B · Particulate nature of matter', key: 'u:phys-2025:B*'),
  _unit('Measurement', '1', 101, '1 · Measurements', n: 7, tried: 5, pct: 50, prev: true),
];

String _in(int days) => DateTime.now().add(Duration(days: days)).toIso8601String().substring(0, 10);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('syllabus lists', () {
    test('use the names of the syllabus, and count only the course as it is now', () {
      final all = syllabusTopics({'units': _units, 'analytics': [{'topic': 'Old name', 'subject_name': 'IB Physics'}, {'topic': 'Cells', 'subject_name': 'IB Biology'}]});
      expect(all.map((t) => t['topic']), contains('A.1 Kinematics'));
      expect(all.map((t) => t['topic']), isNot(contains('Old name')));
      expect(all.map((t) => t['topic']), contains('Cells'));
      expect(all.where((t) => t['subject_name'] == 'IB Physics' && isCourseTopic(t)).length, 3);
    });

    test('an older server keeps the stored names', () {
      final all = syllabusTopics({'analytics': [{'topic': 'Old name', 'subject_name': 'IB Physics'}]});
      expect(all.single['topic'], 'Old name');
      expect(isCourseTopic(all.single), isTrue);
      expect(syllabusUnits(const [], 'IB Physics'), isNull);
    });

    test('put the weakest first, then what was not started, and nothing of a previous syllabus', () {
      expect(focusTopics({'units': _units}).map((t) => t['topic']), ['B.1 Thermal energy transfers', 'A.1 Kinematics', 'A.2 Forces and momentum']);
      final r = topicRequest(focusTopics({'units': _units}).first);
      expect((r.topic, r.topicName), ('u:phys-2025:B.1', 'B.1 Thermal energy transfers'));
    });

    test('headings have their own filter, and the previous syllabus is apart', () {
      final now = syllabusUnits(_units, 'Physics HL')!;
      expect([for (final u in now) (u.key, u.count, u.seen, u.topics)], [('u:phys-2025:1', 20, 1, 2), ('u:phys-2025:2', 20, 1, 1)]);
      final old = syllabusUnits(_units, 'IB Physics', previous: true)!;
      expect((old.single.key, old.single.label), ('u:phys-2016:101', '1 · Measurements'));
    });
  });

  group('filters', () {
    test('ask for the current syllabus unless told otherwise', () {
      final f = BankFilters();
      expect(f.query(1, 15, true)['syllabus'], 'current');
      expect(f.packBody(mySubjects: const [])['syllabus'], 'current');
      f.previous = true;
      expect(f.query(1, 15, true).containsKey('syllabus'), isFalse);
      expect(f.packBody(mySubjects: const []).containsKey('syllabus'), isFalse);
      expect(f.count, 1);
      expect(BankFilters.fromJson(jsonDecode(jsonEncode(f.toJson()))).previous, isTrue);
      f.chips(() {}).single.$2();
      expect(f.previous, isFalse);
    });

    test('a pack of mistakes is from every syllabus', () {
      final f = BankFilters()..status = 'mistakes';
      expect(f.packBody(mySubjects: const []).containsKey('syllabus'), isFalse);
    });

    test('a topic of the list is shown by its name', () {
      final f = BankFilters()
        ..topics = {'u:phys-2025:A.1'}
        ..topicNames = {'u:phys-2025:A.1': 'A.1 Kinematics'};
      final g = BankFilters.fromJson(jsonDecode(jsonEncode(f.toJson())));
      expect(g.chips(() {}).single.$1, 'A.1 Kinematics');
      expect(g.query(1, 15, true)['topic'], 'u:phys-2025:A.1');
    });
  });

  test('a note is read once its last page was reached', () {
    expect(noteFinished({'max_page': 3, 'page_count': 8}), isFalse);
    expect(noteFinished({'max_page': 8, 'page_count': 8}), isTrue);
    expect(noteFinished({'max_page': 1, 'page_count': 1}), isTrue);
  });

  group('screens', () {
    late AppState app;
    late NavController nav;
    late Directory dir;
    late Map<String, dynamic> home;
    late Map<String, dynamic> plan;
    final asked = <Uri>[];

    setUp(() {
      asked.clear();
      home = {
        'totals': {'attempted': 12, 'cards_due': 0},
        'streak': {'current': 1},
        'recovery_key': true,
        'subject_cards': [
          {'subject': 'IB Physics', 'level': 'HL', 'attempted': 30, 'total_questions': 900, 'current_attempted': 9, 'current_questions': 400, 'topics_practised': 2, 'topics_total': 21},
        ],
      };
      plan = {
        'enabled': true,
        'today_schedule': [
          {'subject': 'IB Biology', 'topic': 'A1.1 Water', 'allocated_minutes': 20},
          {'subject': 'IB Physics', 'topic': 'A.1 Kinematics', 'allocated_minutes': 25},
        ],
        'exam_calendar': [
          {'subject': 'IB Biology', 'exam_date': _in(4), 'is_estimate': true},
          {'subject': 'IB Physics', 'exam_date': _in(9)},
        ],
      };
    });

    Future<void> load(WidgetTester t) async {
      for (var i = 0; i < 25; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 60));
      }
    }

    Future<void> open(WidgetTester t, Widget screen, {int tab = 0}) async {
      t.view.physicalSize = const Size(412, 3600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      SharedPreferences.setMockInitialValues({});
      await t.runAsync(() async {
        dir = Directory.systemTemp.createTempSync('pp_honest_');
        OfflineStore.instance
          ..configureTestDirectories(dir)
          ..setUserScope(7);
        Api.instance
          ..baseUrl = 'http://pp.test'
          ..testClient = MockClient((r) async {
            asked.add(r.url);
            final body = switch (r.url.path) {
              '/api/home' => home,
              '/api/study-plan' => plan,
              '/api/analytics' => {'units': _units, 'analytics': [], 'facets': {'statuses': {'correct': 9}}},
              '/api/bank' => {
                  'questions': [],
                  'total_matching': 40,
                  'facets': {
                    'total_questions': 40,
                    'total_global_questions': 40,
                    'subjects': [{'name': 'IB Physics', 'count': 40}],
                    'topics': [],
                  },
                },
              _ => <String, dynamic>{},
            };
            return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
          });
        app = AppState()
          ..auth = AuthStatus.signedIn
          ..user = User.fromJson({
            'id': 7,
            'username': 'u',
            'my_subjects': [{'subject': 'IB Physics', 'level': 'HL'}, {'subject': 'IB Biology', 'level': 'SL'}],
          });
      });
      addTearDown(() => dir.existsSync() ? dir.deleteSync(recursive: true) : null);
      nav = NavController()..go(tab);
      await t.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider<NavController>.value(value: nav),
          ChangeNotifierProvider(create: (_) => Updater()),
        ],
        child: MaterialApp(theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')), home: Scaffold(body: screen)),
      ));
      await load(t);
    }

    Future<void> close(WidgetTester t) async {
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
    }

    testWidgets('Today counts down to a known date and starts with its subject', (t) async {
      await open(t, const TodayScreen());
      expect(find.text('Exams in'), findsOneWidget);
      expect(find.textContaining('1 more date is an estimate'), findsOneWidget);
      expect(find.textContaining('exam in 9 days'), findsOneWidget);
      expect(find.text('2 of 21 topics'), findsOneWidget);
      expect(find.text('9 / 400 attempted'), findsOneWidget);
      expect(find.text('Save a recovery key'), findsOneWidget); // done, in the first steps
      await close(t);
    });

    testWidgets('with estimates only it says about, and the plan keeps its order', (t) async {
      (plan['exam_calendar'] as List).removeLast();
      await open(t, const TodayScreen());
      expect(find.text('Exams in about'), findsOneWidget);
      expect(find.textContaining('These dates are estimates'), findsOneWidget);
      expect(find.textContaining('exam in'), findsNothing);
      await close(t);
    });

    testWidgets('after the last exam it asks for new dates', (t) async {
      plan['exam_calendar'] = [{'subject': 'IB Physics', 'exam_date': _in(-2)}];
      await open(t, const TodayScreen());
      expect(find.text('Your exam dates have passed'), findsOneWidget);
      await close(t);
    });

    testWidgets('a student without a recovery key is asked for one until "Not now"', (t) async {
      home['recovery_key'] = false;
      (home['totals'] as Map)['attempted'] = 60;
      await open(t, const TodayScreen());
      expect(find.text('Getting started'), findsNothing);
      expect(find.text('Make a key'), findsOneWidget);
      await t.tap(find.text('Not now'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Make a key'), findsNothing);
      expect(app.onboarding['key_later'], isTrue);
      await close(t);
    });

    testWidgets('Questions asks for the current syllabus and keeps the older one apart', (t) async {
      await open(t, const QuestionsScreen(), tab: 1);
      expect(asked.where((u) => u.path == '/api/bank' && u.queryParameters['status'] != 'mistakes').every((u) => u.queryParameters['syllabus'] == 'current'), isTrue);
      expect(find.text('2/3'), findsOneWidget);
      expect(find.text('A · Space, time and motion'), findsOneWidget);
      await t.tap(find.text('Older · 14'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('1 · Measurements'), findsOneWidget);
      asked.clear();
      await t.tap(find.text('1 · Measurements'));
      await load(t);
      expect(asked.where((u) => u.path == '/api/bank').last.queryParameters['topic'], 'u:phys-2016:101');
      expect(find.textContaining('u:phys'), findsNothing);
      await close(t);
    });

    testWidgets('Progress counts the topics of the course', (t) async {
      await open(t, const YouScreen(), tab: 3);
      expect(find.text('2 of 3 syllabus topics practised'), findsOneWidget);
      expect(find.text('2/3'), findsWidgets);
      expect(find.textContaining('with full marks'), findsOneWidget);
      await close(t);
    });

    testWidgets('the calendar marks an estimate', (t) async {
      await open(t, PlanCalendarScreen(plan: plan, days: const [], onBlock: (_) {}, onSubject: (_) {}));
      expect(find.textContaining('first in 9 days'), findsOneWidget);
      expect(find.textContaining('about '), findsOneWidget);
      await close(t);
    });
  });
}
