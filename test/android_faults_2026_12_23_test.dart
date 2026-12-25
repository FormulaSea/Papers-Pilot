import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/local_analytics.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/pack_pdf_engine.dart';
import 'package:paperpilot/screens/question_card.dart';
import 'package:paperpilot/screens/question_pager.dart';
import 'package:paperpilot/screens/questions_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Unsent work, lists and the offline streak: the Android faults found on 22 December.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  final store = OfflineStore.instance;

  http.Response json(Object body, [int code = 200]) =>
      http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json'});

  AppState start(Future<http.Response> Function(http.Request) answer, {Map<String, Object> prefs = const {}, bool signedIn = true}) {
    SharedPreferences.setMockInitialValues(prefs);
    tmp = Directory.systemTemp.createTempSync('pp_faults_');
    store
      ..configureTestDirectories(tmp)
      ..setUserScope(signedIn ? 7 : null);
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient(answer);
    final s = AppState();
    if (signedIn) {
      s
        ..auth = AuthStatus.signedIn
        ..user = User.fromJson({'id': 7, 'username': 'u', 'display_name': 'U'});
    }
    return s;
  }

  tearDown(() {
    Api.instance.testClient = http.Client();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<void> queue(AppState s, String name) =>
      s.queueOfflineWrite(method: 'POST', path: '/api/$name', dedupeKey: name, body: {'n': name});

  test('a session without a known student is not shown as signed in', () async {
    final s = start((_) async => throw const SocketException('offline'), prefs: {'pp_session_cookie': 'my_session=x'}, signedIn: false);
    await s.refreshMe();
    expect(s.user, isNull);
    expect(s.auth, AuthStatus.signedOut);
  });

  group('no space left', () {
    Directory block() => Directory('${tmp.path}/support/pp_outbox/u_7.json')..createSync(recursive: true);

    test('changes are still sent, and stored again once there is room', () async {
      final sent = <String>[];
      final s = start((r) async {
        sent.add(r.url.path);
        return json({'ok': true});
      });
      final full = block();
      await queue(s, 'a');
      await queue(s, 'b');
      expect(store.outboxUnstored, isTrue);
      expect(s.outboxCount, 2);
      full.deleteSync(recursive: true);
      await queue(s, 'c');
      expect(store.outboxUnstored, isFalse);
      await s.drainOutbox();
      expect(sent, ['/api/a', '/api/b', '/api/c']);
    });

    test('Retry does not empty the refused list', () async {
      final s = start((_) async => json({'detail': 'no'}, 400));
      await queue(s, 'a');
      await s.drainOutbox();
      expect(await store.readDeadLetters(), hasLength(1));
      final f = File('${tmp.path}/support/pp_outbox/u_7.json');
      if (f.existsSync()) f.deleteSync();
      block();
      await store.retryDeadLetters();
      expect(await store.readDeadLetters(), hasLength(1));
    });
  });

  test('unsent work survives another student on the same phone', () async {
    final sent = <String>[];
    var id = 7;
    final s = start((r) async {
      if (r.url.path == '/api/auth/login') return json({'user': {'id': id, 'username': 'user$id', 'display_name': 'U'}});
      if (r.url.path == '/api/mine') sent.add('user$id');
      return json({'ok': true});
    }, prefs: {'pp_last_user_id': 7});
    await store.enqueueWrite(method: 'POST', path: '/api/mine', body: {});
    id = 8;
    await s.signIn('login', {'username': 'user8'});
    await s.drainOutbox();
    expect(await store.readOutbox(), isEmpty);
    await s.signOut();
    expect(sent, isEmpty);
    id = 7;
    await s.signIn('login', {'username': 'user7'});
    await s.drainOutbox();
    expect(sent, ['user7']);
  });

  test('one slow upload does not hold the others; two in a row stop', () async {
    final hits = <String>[];
    var slow = {'/api/a'};
    final s = start((r) async {
      hits.add(r.url.path);
      if (slow.contains(r.url.path)) throw TimeoutException('slow');
      return json({'ok': true});
    });
    for (final n in ['a', 'b', 'c']) {
      await queue(s, n);
    }
    await s.drainOutbox();
    expect(hits, ['/api/a', '/api/b', '/api/c']);
    expect((await store.readOutbox()).map((e) => e.path), ['/api/a']);
    slow = {'/api/a', '/api/d', '/api/e'};
    hits.clear();
    await queue(s, 'd');
    await queue(s, 'e');
    await s.drainOutbox(force: true);
    expect(hits, ['/api/a', '/api/d']);
    expect(await store.readOutbox(), hasLength(3));
  });

  test('a page from a proxy does not count as saved', () async {
    final s = start((_) async => http.Response('<html>Sign in to the Wi-Fi</html>', 200, headers: {'content-type': 'text/html'}));
    await queue(s, 'a');
    await s.drainOutbox();
    expect(await store.readOutbox(), hasLength(1));
  });

  test('a colour change sends only that colour', () async {
    final bodies = <Object?>[];
    final s = start((r) async {
      bodies.add(jsonDecode(r.body));
      return json({'ok': true});
    });
    s.setAccent('violet');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(bodies, [
      {'ui_prefs': {'accent': {'light': 'violet'}}},
    ]);
  });

  test('Saved and My subjects also work without a connection', () async {
    start((_) async => json({}));
    Map<String, dynamic> q(int id, String subject, String level, bool star) =>
        {'id': id, 'db_id': id, 'subject_name': subject, 'level': level, 'is_bookmarked': star, 'mastery_status': 'wrong'};
    await store.writeVaultQuestions([q(1, 'IB Physics', 'HL', true), q(2, 'IB Physics', 'SL', false), q(3, 'IB History', 'HL', false)]);
    Future<List<dynamic>> ids({String status = '', List<SubjectPref> mine = const []}) async =>
        ((await store.queryOfflineBank(status: status, mySubjects: mine))['questions'] as List).map((e) => (e as Map)['id']).toList();
    expect(await ids(status: 'bookmarked'), [1]);
    final physics = User.fromJson({'id': 7, 'username': 'u', 'my_subjects': [{'subject': 'IB Physics', 'level': 'HL'}]}).subjects;
    expect(physics, hasLength(1));
    expect(await ids(mine: physics), [1]);
    final online = (BankFilters()..status = 'bookmarked').query(1, 15, false);
    expect(online['bookmarked'], 'true');
    expect(online.containsKey('status'), isFalse);
  });

  group('offline streak', () {
    String day(int ago) {
      final d = DateTime.now().subtract(Duration(days: ago));
      return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    }

    Map<String, dynamic> streak(List<Map<String, dynamic>> attempts, {String paper = 'Paper 2', String subject = '', Map<String, dynamic>? home}) =>
        asMap(LocalAnalytics.buildOfflineHome([for (var i = 1; i < 9; i++) {'id': i, 'paper': paper, 'subject_name': subject}], attempts, cachedHome: home)['streak']);
    List<Map<String, dynamic>> today(int n) => [for (var i = 1; i <= n; i++) {'qid': i, 'at': DateTime.now().toIso8601String()}];

    test('counts Paper 1 as the server does', () {
      // written questions are 3 points, multiple choice 1; a day needs 3 questions and 5 points
      expect(streak(today(3), paper: 'Paper 1B', subject: 'IB Physics')['today_done'], isTrue);
      expect(streak(today(3), paper: 'Paper 1', subject: 'IB Mathematics AA')['today_done'], isTrue);
      expect(streak(today(3), paper: 'Paper 1', subject: 'IB Physics')['today_done'], isFalse);
      expect(streak(today(2), paper: 'Paper 1', subject: 'IB Mathematics AA')['today_done'], isFalse);
      expect(streak(today(3), paper: '1a')['today_done'], isFalse);
      expect(streak(today(3))['today_done'], isTrue);
    });

    test('a finished set of three counts', () {
      final set = {'qid': 0, 'set': 3, 'at': DateTime.now().toIso8601String()};
      expect(streak([...today(3), set], paper: 'Paper 1')['today_done'], isTrue);
      expect(streak([...today(2), set], paper: 'Paper 1')['today_done'], isFalse);
    });

    test('a broken streak is not kept', () {
      final home = {
        'calendar': [for (var i = 9; i >= 3; i--) {'date': day(i), 'count': 4, 'pack_completed': true}],
        'streak': {'current': 7, 'best': 7},
      };
      final s = streak(const [], home: home);
      expect(s['current'], 0);
      expect(s['best'], 7);
    });
  });

  Widget wrap(AppState s, Widget child) => ChangeNotifierProvider.value(
        value: s,
        child: MaterialApp(theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')), home: Scaffold(body: child)),
      );
  Future<void> settle(WidgetTester t, [int rounds = 12]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Question question({bool star = false}) => Question({
        'db_id': 5, 'id': 5, 'stable_key': 'k5', 'title': 'Q5', 'subject_name': 'IB Physics', 'marks': 2, 'question_text': 'Text',
        'is_bookmarked': star, 'mastery_status': 'wrong', 'error_tags': ['Concept gap'],
      });

  testWidgets('a list asked for before a star was saved does not remove the star', (t) async {
    final s = (await t.runAsync(() async => start((_) async => json({'ok': true}))))!;
    await t.pumpWidget(wrap(s, QuestionCard(q: question())));
    await settle(t, 3);
    await t.tap(find.byTooltip('More').evaluate().isEmpty ? find.byTooltip('More actions') : find.byTooltip('More'));
    await settle(t);
    await t.tap(find.text('Save question'));
    await settle(t);
    final late_ = question();
    await t.pumpWidget(wrap(s, QuestionCard(q: late_)));
    await settle(t, 3);
    expect(late_.bookmarked, isTrue);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  testWidgets('Next says so when more questions cannot be loaded', (t) async {
    final s = (await t.runAsync(() async => start((_) async => json({'ok': true}))))!;
    final key = GlobalKey();
    await t.pumpWidget(wrap(s, QuestionPager(key: key, questions: [question()], total: 9, loadMore: () async => const [])));
    await settle(t, 3);
    unawaited((key.currentState as dynamic).go(1) as Future<void>);
    await settle(t, 4);
    expect(find.text('Couldn\'t load more questions'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  testWidgets('a refused mistake tag goes back to what it was', (t) async {
    final s = (await t.runAsync(() async => start((r) async {
          final tag = r.method == 'POST' && r.url.path.endsWith('/attempt') && '${(jsonDecode(r.body) as Map)['error_tag'] ?? ''}'.isNotEmpty;
          return tag ? json({'detail': 'Not allowed'}, 400) : json({'ok': true});
        })))!;
    t.view.physicalSize = const Size(1200, 4000);
    addTearDown(t.view.reset);
    final q = question()..errorTags = [];
    await t.pumpWidget(wrap(s, SingleChildScrollView(child: QuestionCard(q: q))));
    await settle(t, 3);
    await t.tap(find.text('Markscheme'));
    await settle(t);
    await t.ensureVisible(find.text('Missed it'));
    await t.tap(find.text('Missed it'));
    await settle(t, 40);
    await t.tap(find.text(kErrorTags.first));
    await settle(t);
    expect(q.errorTags, isEmpty);
    expect(q.status, 'wrong');
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  test('a pack says where a picture is missing', () async {
    final s = start((r) async => r.url.path.endsWith('pack-manifest') ? json({'detail': 'later'}, 503) : json({'detail': 'gone'}, 404));
    Future<int> size(List<String> urls) async {
      final pdf = await PackPdfEngine.buildAndSave(api: s.api, store: store, questionIds: const [5], meta: {
        'pack_title': 'P',
      }, fallbackQuestions: [
        {'db_id': 5, 'title': 'Q5', 'subject_name': 'IB Physics', 'marks': 2, 'question_text': 'Text', 'answer_text': 'Answer', 'question_urls': urls, 'markscheme_urls': urls},
      ]);
      return File(pdf.filePath).lengthSync();
    }

    final complete = await size(const []);
    expect(await size(const ['/api/assets/x.png']), greaterThan(complete + 200));
  });
}
