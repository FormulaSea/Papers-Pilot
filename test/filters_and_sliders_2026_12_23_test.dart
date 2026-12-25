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
import 'package:paperpilot/screens/flashcards_screen.dart';
import 'package:paperpilot/screens/packs_screen.dart';
import 'package:paperpilot/screens/question_card.dart';
import 'package:paperpilot/screens/questions_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/common.dart';

http.Response _json(Object body) => http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Directory? tmp;
  var scope = 400;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('pp_filters_');
    OfflineStore.instance
      ..configureTestDirectories(tmp!)
      ..setUserScope(scope++);
  });

  tearDown(() {
    Api.instance.testClient = http.Client();
    if (tmp?.existsSync() ?? false) tmp!.deleteSync(recursive: true);
  });

  AppState signedIn(Future<http.Response> Function(http.Request) answer) {
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient(answer);
    return AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({'id': 7, 'username': 'u', 'display_name': 'U'});
  }

  Widget wrap(AppState s, Widget child, {double scale = 1}) => MultiProvider(
        providers: [ChangeNotifierProvider.value(value: s), ChangeNotifierProvider(create: (_) => NavController()..goPractice(0))],
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
          home: Scaffold(body: child),
        ),
      );

  Future<void> settle(WidgetTester t, [int rounds = 12]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> tapOn(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settle(t, 6);
  }

  void phone(WidgetTester t, {double width = 412, double height = 900}) {
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  test('several values toggle on and off, and every known one is the same as none', () {
    var v = pickToggled('paper', '', 'Paper 2');
    v = pickToggled('paper', v, 'Paper 1');
    expect(v, 'Paper 1,Paper 2');
    expect(pickToggled('paper', v, 'Paper 1'), 'Paper 2');
    expect(pickToggled('paper', v, 'Paper 3'), '');
    expect(pickToggled('status', 'bookmarked,unseen', 'mistakes'), 'unseen,mistakes,bookmarked');
    final f = BankFilters()..toggleStatus('unseen');
    f
      ..toggleStatus('bookmarked')
      ..toggleStatus('mistakes');
    expect([f.status, f.bookmarked, f.count], ['unseen,mistakes', true, 3]);
    f.toggleStatus('');
    expect([f.status, f.saved, f.count], ['', false, 0]);
  });

  test('the query carries both values, with Saved sent on its own', () {
    final f = BankFilters()
      ..paper = 'Paper 1,Paper 2'
      ..difficulty = 'easy,hard'
      ..status = 'unseen,mistakes,bookmarked';
    final q = f.query(1, 15, false);
    expect(q['paper'], 'Paper 1,Paper 2');
    expect(q['difficulty'], 'easy,hard');
    expect(q['status'], 'unseen,mistakes');
    expect(q['bookmarked'], 'true');
    expect(f.count, 7);
  });

  test('offline, a question needs one of each set of values', () async {
    final store = OfflineStore.instance;
    Map<String, dynamic> q(int id, String paper, String rating, String status, {bool star = false}) =>
        {'id': id, 'db_id': id, 'paper': paper, 'rating': rating, 'mastery_status': status, 'is_bookmarked': star};
    await store.writeVaultQuestions([
      q(1, 'Paper 1A', 'easy', '', star: true),
      q(2, 'Paper 2', 'hard', 'partial'),
      q(3, 'Paper 2', 'medium', 'wrong'),
      q(4, 'Paper 3', 'hard', 'unseen'),
      q(5, 'Paper 2', '', 'correct'),
    ]);
    Future<Set<dynamic>> ids({String paper = '', String difficulty = '', String status = ''}) async => {
          for (final m in (await store.queryOfflineBank(paper: paper, difficulty: difficulty, status: status))['questions'] as List) (m as Map)['id']
        };
    expect(await ids(paper: 'Paper 1,Paper 2'), {1, 2, 3, 5});
    expect(await ids(difficulty: 'easy,hard'), {1, 2, 4});
    expect(await ids(difficulty: 'medium,unrated'), {3, 5});
    expect(await ids(status: 'unseen,mistakes'), {1, 2, 3, 4});
    expect(await ids(status: 'unseen,bookmarked'), {1});
    expect(await ids(paper: 'Paper 2,Paper 3', difficulty: 'hard,medium', status: 'mistakes,correct'), {2, 3});
    await store.writeVaultQuestions([for (final y in [2018, 2019, 2022, 2023]) {...q(y, 'Paper 1', '', ''), 'year': y}]);
    final span = (await store.queryOfflineBank(yearMin: 2019, yearMax: 2022))['questions'] as List;
    expect({for (final m in span) (m as Map)['id']}, {2019, 2022});
  });

  testWidgets('the sheet stays open for a second choice, and a chip removes one of two', (t) async {
    phone(t, height: 1800);
    final asked = <Map<String, String>>[];
    final s = (await t.runAsync(() async => signedIn((r) async {
          if (r.url.path == '/api/bank') asked.add(r.url.queryParameters);
          return _json({'questions': [], 'total_matching': 0, 'facets': {'total_questions': 9}});
        })))!;
    await t.pumpWidget(wrap(s, const QuestionsScreen()));
    await settle(t);
    await tapOn(t, find.byTooltip('Filters'));
    await tapOn(t, find.widgetWithText(PPChip, 'Paper 1'));
    await tapOn(t, find.widgetWithText(PPChip, 'Paper 2'));
    expect(find.text('Show questions'), findsOneWidget);
    expect(t.widget<PPChip>(find.widgetWithText(PPChip, 'Paper 1')).selected, isTrue);
    expect(t.widget<PPChip>(find.widgetWithText(PPChip, 'Paper 2')).selected, isTrue);
    await tapOn(t, find.text('Show questions'));
    expect(asked.last['paper'], 'Paper 1,Paper 2');
    expect(find.text('Paper 2'), findsOneWidget);
    await tapOn(t, find.text('Paper 1'));
    expect(asked.last['paper'], 'Paper 2');
    expect(find.text('Paper 1'), findsNothing);
    expect(find.text('Paper 2'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  test('a from–to choice reads as words, and offline keeps to both ends', () async {
    expect(rangeWords(null, null), 'Any');
    expect(rangeWords(2020, null), 'from 2020');
    expect(rangeWords(2019, 2022), '2019–2022');
    expect(rangeWords(1, 1, unit: 'mark'), '1 mark');
    expect(rangeWords(4, 8, unit: 'mark'), '4–8 marks');
    expect(rangeWords(9, null, unit: 'mark'), '9 marks or more');
    expect(rangeWords(null, 3, unit: 'mark'), 'up to 3 marks');
    final q = (BankFilters()
          ..yearMin = 2019
          ..yearMax = 2022)
        .query(1, 15, false);
    expect([q['year_min'], q['year_max']], ['2019', '2022']);
  });

  testWidgets('an end left at its limit stays open', (t) async {
    phone(t, width: 320, height: 700);
    final got = <(int?, int?)>[];
    final s = (await t.runAsync(() async => signedIn((_) async => _json({}))))!;
    await t.pumpWidget(wrap(s, Scaffold(body: SpanSlider(title: 'Marks per question', unit: 'mark', min: 1, max: 25, onChanged: (a, b) => got.add((a, b))))));
    final r = t.getRect(find.byType(RangeSlider));
    await t.dragFrom(Offset(r.left + 24, r.center.dy), Offset(r.width * 0.4, 0));
    await t.pump();
    expect(got, hasLength(1));
    expect(got.single.$1, greaterThan(5));
    expect(got.single.$2, isNull);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  testWidgets('a pack can ask for two papers and unseen with saved', (t) async {
    phone(t, height: 2600);
    final bodies = <Map<String, dynamic>>[];
    final s = (await t.runAsync(() async => signedIn((r) async {
          if (r.url.path == '/api/packs/autofill-preview') bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
          return _json({});
        })))!;
    await t.pumpWidget(wrap(s, const PacksScreen()));
    await settle(t);
    await tapOn(t, find.text('More options'));
    await tapOn(t, find.widgetWithText(PPChip, 'P1'));
    await tapOn(t, find.widgetWithText(PPChip, 'P2'));
    await tapOn(t, find.widgetWithText(PPChip, 'Unseen'));
    await tapOn(t, find.widgetWithText(PPChip, 'Saved'));
    await settle(t, 8);
    expect(bodies.last['paper'], 'Paper 1,Paper 2');
    expect(bodies.last['status'], 'unseen,bookmarked');
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  testWidgets('the minutes slider fits a small screen and its value is remembered', (t) async {
    phone(t, width: 320, height: 640);
    final s = signedIn((_) async => _json({}));
    await t.runAsync(s.init);
    await t.pumpWidget(wrap(s, StatefulBuilder(builder: (_, setSt) => MinutesSlider(value: s.timedMinutes, onChanged: (v) => setSt(() => s.setTimedMinutes(v)))), scale: 1.3));
    expect(find.text('25 min · about 20 marks'), findsOneWidget);
    await t.drag(find.byType(Slider), const Offset(400, 0));
    await t.pump();
    expect(find.text('120 min · about 100 marks'), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getInt('pp_timed_minutes'), 120);
    final again = AppState();
    await t.runAsync(again.init);
    expect(again.timedMinutes, 120);
  });

  group('partly', () {
    Question question() => Question({'db_id': 5, 'id': 5, 'title': 'Q5', 'subject_name': 'IB Physics', 'marks': 6, 'question_text': 'Text'});

    Future<void> markPartly(WidgetTester t) async {
      await tapOn(t, find.text('Markscheme').first);
      await tapOn(t, find.text('Partly'));
      await settle(t, 20);
    }

    Future<void> slideTo(WidgetTester t, double dx) async {
      await t.pump(const Duration(seconds: 6)); // any toast is gone
      await settle(t, 6);
      await t.ensureVisible(find.byType(Slider));
      await t.pump();
      await t.drag(find.byType(Slider), Offset(dx, 0));
      await settle(t, 30);
    }

    testWidgets('the slider sends the same pass again with its marks', (t) async {
      phone(t, width: 320);
      final sent = <Map<String, dynamic>>[];
      final s = (await t.runAsync(() async => signedIn((r) async {
            if (r.url.path.endsWith('/attempt')) sent.add(jsonDecode(r.body) as Map<String, dynamic>);
            return _json({'ok': true});
          })))!;
      final q = question();
      await t.pumpWidget(wrap(s, SingleChildScrollView(child: QuestionCard(q: q)), scale: 1.3));
      await settle(t);
      await markPartly(t);
      expect(find.text('Marks you got'), findsOneWidget);
      expect(find.text('3 / 6'), findsOneWidget);
      expect(sent.single['marks_earned'], 3);
      await slideTo(t, 400);
      expect(sent, hasLength(2));
      expect(sent[1]['status'], 'partial');
      expect(sent[1]['marks_earned'], 5);
      expect(sent[1]['update_latest'], isTrue);
      expect(sent[1]['pass_id'], sent[0]['pass_id']);
      expect(q.partMarks, 5);
      // A tag chosen afterwards keeps the marks.
      await tapOn(t, find.widgetWithText(PPChip, kErrorTags.first));
      expect(sent[2]['marks_earned'], 5);
      await t.pumpWidget(const SizedBox());
      await settle(t, 3);
    });

    testWidgets('offline, the change waits behind its attempt, also once the line is back', (t) async {
      phone(t);
      var online = false;
      final sent = <Map<String, dynamic>>[];
      final s = (await t.runAsync(() async => signedIn((r) async {
            if (!online) throw const SocketException('no network');
            if (r.url.path.endsWith('/attempt')) sent.add(jsonDecode(r.body) as Map<String, dynamic>);
            return _json({'ok': true});
          })))!;
      await t.pumpWidget(wrap(s, SingleChildScrollView(child: QuestionCard(q: question()))));
      await settle(t);
      await markPartly(t);
      await slideTo(t, 400);
      var waiting = (await t.runAsync(OfflineStore.instance.readOutbox))!.where((e) => e.path.endsWith('/attempt')).toList();
      expect([for (final e in waiting) e.body!['marks_earned']], [3, 5]);
      expect([for (final e in waiting) e.body!['update_latest']], [false, true]);
      expect(waiting[1].dedupeKey, waiting[0].dedupeKey);
      expect(waiting[1].body!['pass_id'], waiting[0].body!['pass_id']);

      online = true;
      await slideTo(t, -400);
      await settle(t, 100);
      expect([for (final b in sent) b['marks_earned']], [3, 5, 1]);
      waiting = (await t.runAsync(OfflineStore.instance.readOutbox))!.where((e) => e.path.endsWith('/attempt')).toList();
      expect(waiting, isEmpty);
      await t.pumpWidget(const SizedBox());
      await settle(t, 3);
    });
  });

  testWidgets('a turned card swipes right for Good and left for Again; a short swipe does nothing', (t) async {
    phone(t, width: 320, height: 500);
    final rated = <String>[];
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var turned = false;
    late StateSetter turn;
    final s = signedIn((_) async => _json({}));
    await t.pumpWidget(wrap(
      s,
      StatefulBuilder(builder: (_, setSt) {
        turn = setSt;
        return ListView(controller: scroll, children: [
          SwipeToRate(enabled: turned, onRate: rated.add, child: const SizedBox(height: 300, child: ColoredBox(color: Colors.white, child: Text('card')))),
          const SizedBox(height: 600),
        ]);
      }),
      scale: 1.3,
    ));
    await t.drag(find.text('card'), const Offset(200, 0));
    await t.pumpAndSettle();
    expect(rated, isEmpty);
    turn(() => turned = true);
    await t.pump();

    final home = t.getTopLeft(find.text('card')).dx;
    var g = await t.startGesture(t.getCenter(find.byType(SwipeToRate)));
    await g.moveBy(const Offset(40, 0));
    await g.moveBy(const Offset(20, 0));
    await t.pump();
    expect(t.getTopLeft(find.text('card')).dx, greaterThan(home));
    expect(find.text('Good'), findsNothing);
    await g.up();
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text('card')).dx, home);
    expect(rated, isEmpty);

    for (final (dx, label) in const [(150.0, 'Good'), (-150.0, 'Again')]) {
      g = await t.startGesture(t.getCenter(find.byType(SwipeToRate)));
      await g.moveBy(Offset(dx.sign * 30, 0));
      await g.moveBy(Offset(dx, 0));
      await t.pump();
      expect(find.text(label), findsOneWidget);
      await g.up();
      await t.pumpAndSettle();
    }
    expect(rated, ['good', 'again']);

    await t.drag(find.text('card'), const Offset(0, -200));
    await t.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
  });

  testWidgets('the set card and the timed paper share one slider and fit 320 px', (t) async {
    phone(t, width: 320, height: 700);
    Map<String, dynamic> bank(bool front) => {
          'questions': [
            {'db_id': 1, 'id': 1, 'marks': 4, 'topic': 'A.1 Kinematics', 'subject_name': 'IB Physics'}
          ],
          'total_matching': 1,
          'facets': {
            'total_questions': 1,
            if (front)
              'subjects': [
                {'name': 'IB Physics', 'count': 1, 'topics': [{'name': 'A.1 Kinematics', 'count': 1}]}
              ],
          },
        };
    for (final front in [true, false]) {
      final s = (await t.runAsync(() async => signedIn((r) async => _json(r.url.path == '/api/bank' ? bank(front) : {}))))!;
      if (!front) {
        s.timedMinutes = 90;
      }
      await t.pumpWidget(wrap(s, QuestionsScreen(key: ValueKey(front)), scale: 1.3));
      await settle(t);
      if (front) {
        await tapOn(t, find.text('Timed'));
        expect(find.text('25 min · about 20 marks'), findsOneWidget);
      } else {
        await tapOn(t, find.byTooltip('Practice: timed paper, mistake drill, unseen set'));
        await tapOn(t, find.text('Timed paper'));
        expect(find.text('90 min · about 75 marks'), findsOneWidget);
        expect(find.text('1 question · 4 marks'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await settle(t, 3);
    }
  });

  testWidgets('the filter sheet and the pack options fit 320 px with large text', (t) async {
    phone(t, width: 320, height: 700);
    final s = (await t.runAsync(() async => signedIn((_) async => _json({'facets': {'total_questions': 9, 'rated_questions': 3}}))))!;
    await t.pumpWidget(wrap(s, const QuestionsScreen(), scale: 1.3));
    await settle(t);
    await tapOn(t, find.byTooltip('Filters'));
    for (var i = 0; i < 8; i++) {
      await t.drag(find.byType(ListView).last, const Offset(0, -350));
      await t.pump();
    }
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(wrap(s, const PacksScreen(), scale: 1.3));
    await settle(t);
    await tapOn(t, find.text('More options'));
    for (var i = 0; i < 8; i++) {
      await t.drag(find.byType(ListView).first, const Offset(0, -350));
      await t.pump();
    }
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });
}
