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
import 'package:paperpilot/screens/note_reader.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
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

  test('Undo after a merge takes back only the own stroke', () {
    final d = InkDoc();
    d.checkpoint();
    d.objects.add(stroke('mine'));
    d.changed();
    d.replaceFromCloud([stroke('theirs'), stroke('mine')], 'T2');
    d.undo();
    expect(ids(d.objects), ['theirs']);
    expect(d.deletedIds, {'mine'});
    d.redo();
    expect(ids(d.objects), ['mine', 'theirs']);
  });

  test('what is sent after a merged save has the strokes of both devices, without the erased ones', () {
    final d = InkDoc(objects: [stroke('a'), stroke('b')], baseUpdatedAt: 'T1')..deletedIds.add('gone');
    final body = d.payloadAfter({'updated_at': 'T2', 'merged': true, 'objects': [stroke('a'), stroke('theirs'), stroke('gone')]});
    expect(ids(body['objects']), ['a', 'b', 'theirs']);
    expect(body['base_updated_at'], 'T2');
    expect(ids(d.payloadAfter({})['objects']), ['a', 'b']);
  });

  group('closing a note while its page is being saved', () {
    late Directory tmp;
    late List<Map<String, dynamic>> sent;
    late List<Completer<http.Response>> answers;
    late AppState app;
    http.Response json(Object b, [int code = 200]) => http.Response(jsonEncode(b), code, headers: {'content-type': 'application/json'});

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      tmp = Directory.systemTemp.createTempSync('pp_draw_');
      OfflineStore.instance
        ..configureTestDirectories(tmp)
        ..setUserScope(7);
      sent = [];
      answers = [];
      Api.instance
        ..baseUrl = 'http://pp.test'
        ..testClient = MockClient((r) {
          if (r.method != 'PUT') return Future.value(json({}));
          sent.add(jsonDecode(r.body) as Map<String, dynamic>);
          answers.add(Completer());
          return answers.last.future;
        });
      app = AppState()
        ..auth = AuthStatus.signedIn
        ..user = User.fromJson({'id': 7, 'username': 'u'});
    });
    tearDown(() {
      Api.instance.testClient = http.Client();
      tmp.deleteSync(recursive: true);
    });

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 8; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    void draw(InkDoc d, String id) {
      d.checkpoint();
      d.objects.add(stroke(id));
      d.changed();
    }

    Future<InkDoc> open(WidgetTester t) async {
      await t.pumpWidget(ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: NoteReader(note: Note({'id': 5, 'title': 'N', 'subject_name': 'IB Physics'})),
        ),
      ));
      await settle(t);
      final d = (t.state(find.byType(NoteReader)) as dynamic).pageForTest(1) as InkDoc;
      draw(d, 's1');
      await t.pump(const Duration(milliseconds: 1500));
      await settle(t);
      expect(ids(sent.single['objects']), ['s1']);
      return d;
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await settle(t);
    }

    Future<List<dynamic>> waiting(WidgetTester t) async =>
        (await t.runAsync(() async => [for (final e in await OfflineStore.instance.readOutbox()) e.body]))!;

    testWidgets('a stroke drawn meanwhile is sent after it, with the other device\'s', (t) async {
      final d = await open(t);
      draw(d, 's2');
      await close(t);
      answers[0].complete(json({'updated_at': 'T2', 'merged': true, 'objects': [stroke('s1'), stroke('theirs')]}));
      await settle(t);
      expect(sent, hasLength(2));
      expect(ids(sent[1]['objects']), ['s1', 's2', 'theirs']);
      expect(sent[1]['base_updated_at'], 'T2');
      answers[1].complete(json({'updated_at': 'T3'}));
      await settle(t);
      expect(await waiting(t), isEmpty);
    });

    for (final code in [409, 401, 503]) {
      testWidgets('a refusal ($code) keeps both strokes on the phone', (t) async {
        final d = await open(t);
        draw(d, 's2');
        await close(t);
        answers[0].complete(json({'detail': 'no'}, code));
        await settle(t);
        for (var i = 0; i < 20 && app.outboxCount == 0; i++) {
          await settle(t); // it is written to the phone's storage
        }
        final left = await waiting(t);
        expect(left, hasLength(1));
        expect(ids((left.single as Map)['objects']), ['s1', 's2']);
      });
    }

    testWidgets('a sign-in that ends while a page is saved keeps the drawing for the next sign-in', (t) async {
      await t.runAsync(app.init);
      app
        ..auth = AuthStatus.signedIn
        ..user = User.fromJson({'id': 7, 'username': 'u'});
      OfflineStore.instance.setUserScope(7);
      final mine = OfflineStore.instance.userScope;
      final d = await open(t);
      draw(d, 's2');
      await close(t);
      answers[0].complete(json({'detail': 'Sign in'}, 401));
      await settle(t);
      Future<int> kept() async => (await t.runAsync(() => OfflineStore.instance.readOutbox(scope: mine)))!.length;
      for (var i = 0; i < 40 && (app.auth != AuthStatus.signedOut || await kept() == 0); i++) {
        await settle(t); // it is written to the phone's storage
      }
      expect(app.auth, AuthStatus.signedOut);
      expect(app.outboxCount, 0); // nobody is signed in: nothing to show
      OfflineStore.instance.setUserScope(8);
      expect(await waiting(t), isEmpty); // not another student's
      OfflineStore.instance.setUserScope(7);
      final left = await waiting(t);
      expect(left, hasLength(1));
      expect(ids((left.single as Map)['objects']), ['s1', 's2']);
    });

    testWidgets('Undo works on the page drawn on last', (t) async {
      final first = await open(t);
      final second = (t.state(find.byType(NoteReader)) as dynamic).pageForTest(2) as InkDoc;
      InkDoc? bar() => (t.state(find.byType(NoteReader)) as dynamic).toolbarPageForTest as InkDoc?;
      draw(first, 's2');
      await t.pump();
      expect(bar(), first);
      draw(second, 'p2'); // within the time the first page is saving
      expect(bar(), second);
      draw(first, 's3');
      second.select('p2');
      expect(bar(), second);
      await close(t);
      for (var i = 0; i < answers.length; i++) {
        answers[i].complete(json({'updated_at': 'T${i + 2}'}));
        await settle(t); // each answer may send what was drawn meanwhile
      }
    });

    testWidgets('a conflict while drawing on does not drop the other device\'s stroke later', (t) async {
      final d = await open(t);
      draw(d, 's2');
      answers[0].complete(json({'conflict': true, 'cloud': {'objects': [stroke('theirs')], 'updated_at': 'T2'}}, 409));
      await settle(t);
      expect(ids(sent[1]['objects']), ['s1', 's2', 'theirs']);
      expect(ids(d.objects), ['s1', 's2', 'theirs']);
      answers[1].complete(json({'updated_at': 'T3'}));
      await settle(t);
      await close(t);
    });
  });
}
