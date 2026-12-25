import 'dart:async';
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
import 'package:paperpilot/screens/question_card.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/common.dart';
import 'package:paperpilot/widgets/ink.dart';

Map<String, dynamic> stroke(String id) => {
      'id': id,
      'type': 'pen',
      'points': [
        [0.1, 0.1],
        [0.2, 0.2],
      ],
    };
List<String> ids(Object? objects) => [for (final o in objects as List) '${(o as Map)['id']}']..sort();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late AppState app;
  late List<Map<String, dynamic>> sent;
  late List<Completer<http.Response>> answers;
  late int attemptCode;
  http.Response json(Object b, [int code = 200]) => http.Response(jsonEncode(b), code, headers: {'content-type': 'application/json'});

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('pp_closed_');
    OfflineStore.instance
      ..configureTestDirectories(tmp)
      ..setUserScope(7);
    sent = [];
    answers = [];
    attemptCode = 200;
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient((r) {
        if (r.method != 'PUT') return Future.value(json({}, r.url.path.endsWith('/attempt') ? attemptCode : 200));
        sent.add(jsonDecode(r.body) as Map<String, dynamic>);
        answers.add(Completer());
        return answers.last.future;
      });
    app = AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({'id': 7, 'username': 'u'});
  });
  tearDown(() {
    Api.instance
      ..testClient = http.Client()
      ..onUnauthorized = null;
    tmp.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 20; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 8)));
      await t.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> show(WidgetTester t, PassState pass, {bool drawing = false}) async {
    t.view.physicalSize = const Size(412, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final q = Question({
      'db_id': 1, 'title': 'Q1', 'subject_name': 'IB Physics', 'topic': 'Waves', 'paper': 'Paper 1A', 'level': 'SL', 'marks': 1,
      'marks_verified': true, 'is_mcq': true, 'mcq_answer': 'B', 'question_text': 'Text', 'mastery_status': '', 'has_scratchpad': drawing,
    });
    await t.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(
        theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
        home: Scaffold(body: QuestionCard(key: const ValueKey('feed1'), q: q, pass: pass)),
      ),
    ));
    await settle(t);
  }

  Future<List<OutboxEntry>> waiting(WidgetTester t) async => (await t.runAsync(() => OfflineStore.instance.readOutbox()))!;

  testWidgets('a list that is read again starts the question anew', (t) async {
    final first = PassState(), second = PassState();
    await show(t, first);
    await t.tap(find.text('A').first);
    await settle(t);
    expect(first.pick, 'A');
    await show(t, second);
    await t.tap(find.text('B').first);
    await settle(t);
    expect(second.pick, 'B');
    expect(first.pick, 'A');
  });

  testWidgets('an answer given as the sign-in ends waits for the next one', (t) async {
    Api.instance.onUnauthorized = () => OfflineStore.instance.sessionEnded();
    attemptCode = 401;
    await show(t, PassState());
    await t.tap(find.text('A').first);
    await settle(t);
    await settle(t); // several writes to the phone's storage, one after another
    OfflineStore.instance.setUserScope(7);
    expect([for (final e in await waiting(t)) e.path], ['/api/bank/question/1/attempt']);
  });

  group('closing a question while its drawing is being saved', () {
    Future<InkDoc> open(WidgetTester t, void Function(InkDoc) change) async {
      await show(t, PassState(), drawing: true);
      final d = (t.state(find.byType(QuestionCard)) as dynamic).scratchpadForTest as InkDoc;
      change(d);
      await t.pump(const Duration(milliseconds: 1500));
      await settle(t);
      expect(sent, hasLength(1));
      return d;
    }

    void draw(InkDoc d, String id) {
      d.checkpoint();
      d.objects.add(stroke(id));
      d.changed();
    }

    testWidgets('a cleared page is cleared once', (t) async {
      await open(t, (d) {
        draw(d, 's1');
        d.clearSurface(null);
      });
      expect(sent.single['clear_all'], isTrue);
      await t.pumpWidget(const SizedBox());
      answers[0].complete(json({'updated_at': 'T2', 'merged': true, 'objects': [stroke('theirs')]}));
      await settle(t);
      expect(sent, hasLength(1));
      expect(await waiting(t), isEmpty);
    });

    testWidgets('a full page is not tried again and again', (t) async {
      final d = await open(t, (d) => draw(d, 's1'));
      draw(d, 's2');
      await t.pumpWidget(const SizedBox());
      answers[0].complete(json({'detail': 'full'}, 413));
      await settle(t);
      expect(sent, hasLength(1));
      expect(await waiting(t), isEmpty);
    });

    for (final code in [409, 503]) {
      testWidgets('a refusal ($code) keeps all strokes, once', (t) async {
        final d = await open(t, (d) => draw(d, 's1'));
        draw(d, 's2');
        await t.pumpWidget(const SizedBox());
        answers[0].complete(json({'detail': 'no'}, code));
        await settle(t);
        expect(sent, hasLength(1));
        final left = await waiting(t);
        expect(left, hasLength(1));
        expect(ids(left.single.body!['objects']), ['s1', 's2']);
      });
    }

    testWidgets('a stroke drawn meanwhile is sent after it', (t) async {
      final d = await open(t, (d) => draw(d, 's1'));
      draw(d, 's2');
      await t.pumpWidget(const SizedBox());
      answers[0].complete(json({'updated_at': 'T2'}));
      await settle(t);
      expect(sent, hasLength(2));
      expect(ids(sent[1]['objects']), ['s1', 's2']);
      answers[1].complete(json({'updated_at': 'T3'}));
      await settle(t);
      expect(await waiting(t), isEmpty);
    });
  });

  test('"Both" is dropped where nothing is my level', () {
    final mine = [SubjectPref('IB Physics', 'SL')];
    expect(levelIn(mine, 'IB Physics', 'ALL'), 'ALL');
    expect(levelIn(mine, '', 'ALL'), 'ALL');
    expect(levelIn(mine, 'IB History', 'ALL'), '');
    expect(levelIn(const [], '', 'ALL'), '');
    expect(levelIn(const [], '', 'HL'), 'HL');
  });
}
