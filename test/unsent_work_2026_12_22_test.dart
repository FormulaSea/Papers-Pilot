import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/screens/question_card.dart';
import 'package:paperpilot/screens/question_pager.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/ink.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Work that has not reached the server yet is shown and kept: drawings, notes, the pack, and the time of a timed set.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Directory? tmp;

  Map<String, dynamic> stroke(String id) => {
        'id': id,
        'type': 'pen',
        'surface': 'q',
        'points': [
          [0.1, 0.1],
          [0.2, 0.2]
        ]
      };

  Question question({String note = '', bool drawn = false}) => Question({
        'db_id': 5,
        'id': 5,
        'stable_key': 'k5',
        'title': 'Q5',
        'subject_name': 'IB Physics',
        'marks': 2,
        'question_text': 'Text',
        'user_notes': note,
        'has_scratchpad': drawn,
      });

  AppState signedIn(Future<http.Response> Function(http.Request) answer) {
    SharedPreferences.setMockInitialValues({});
    final dir = tmp = Directory.systemTemp.createTempSync('pp_unsent_');
    OfflineStore.instance
      ..configureTestDirectories(dir)
      ..setUserScope(7);
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient(answer);
    return AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({'id': 7, 'username': 'u', 'display_name': 'U'});
  }

  tearDown(() async {
    Api.instance.testClient = http.Client();
    if (tmp?.existsSync() ?? false) tmp!.deleteSync(recursive: true);
    tmp = null;
  });

  Widget wrap(AppState s, Widget child) => ChangeNotifierProvider.value(
        value: s,
        child: MaterialApp(theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')), home: Scaffold(body: child)),
      );

  Future<void> settle(WidgetTester t, [int rounds = 12]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  test('a waiting drawing comes back with its erased strokes and is not marked as a new change', () {
    final d = InkDoc()
      ..restoreQueued({
        'objects': [stroke('a')],
        'base_updated_at': 'T1',
        'deleted_ids': ['gone'],
        'clear_all': false,
      });
    expect(d.dirty, isFalse);
    d.checkpoint();
    d.objects.add(stroke('b'));
    d.changed();
    final p = d.payload();
    expect((p['objects'] as List).map((o) => o['id']), ['a', 'b']);
    expect(p['deleted_ids'], ['gone']);
    expect(p['base_updated_at'], 'T1');
  });

  testWidgets('offline: a reopened question still has the strokes that wait', (t) async {
    final s = (await t.runAsync(() async => signedIn((_) async => throw const SocketException('no network'))))!;
    await t.runAsync(() async {
      await OfflineStore.instance.writeJson('sp2:title::Q5', {'objects': [], 'updated_at': 'T0'});
      await s.queueOfflineWrite(method: 'PUT', path: '/api/bank/question/5/scratchpad', dedupeKey: 'sp2:title::Q5', body: {
        'objects': [stroke('first')],
        'base_updated_at': 'T1',
        'deleted_ids': <String>[],
        'clear_all': false,
      });
    });
    await t.pumpWidget(wrap(s, QuestionCard(q: question(drawn: true))));
    await settle(t);
    final layers = t.widgetList<InkLayer>(find.byType(InkLayer));
    expect(layers.expand((l) => l.doc.objects).map((o) => o['id']), contains('first'));
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  testWidgets('a newer copy of the question updates its note; text being typed is kept', (t) async {
    final posts = <String>[];
    final s = (await t.runAsync(() async => signedIn((r) async {
      if (r.method == 'POST') posts.add(r.body);
      return http.Response(jsonEncode({'ok': true}), 200, headers: {'content-type': 'application/json'});
    })))!;
    await t.pumpWidget(wrap(s, QuestionCard(q: question(note: 'old'))));
    await settle(t, 3);
    await t.pumpWidget(wrap(s, QuestionCard(q: question(note: 'newer and longer'))));
    await settle(t, 3);
    expect(find.text('newer and longer'), findsWidgets);
    final field = find.widgetWithText(TextField, 'newer and longer');
    await t.enterText(field, 'typed now');
    await t.pumpWidget(wrap(s, QuestionCard(q: question(note: 'newer and longer'))));
    await t.pump(const Duration(milliseconds: 1000));
    await settle(t, 3);
    expect(posts.where((b) => b.contains('user_notes')).map((b) => jsonDecode(b)['user_notes']), ['typed now']);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  testWidgets('a list read while a note is being saved does not bring the old note back', (t) async {
    final gate = Completer<void>();
    final s = (await t.runAsync(() async => signedIn((r) async {
      if (r.method == 'POST') await gate.future;
      return http.Response(jsonEncode({'ok': true}), 200, headers: {'content-type': 'application/json'});
    })))!;
    await t.pumpWidget(wrap(s, QuestionCard(q: question(note: 'old'))));
    await settle(t, 3);
    await t.enterText(find.widgetWithText(TextField, 'old'), 'new text');
    await t.pump(const Duration(milliseconds: 1000)); // the save is on its way
    await t.pumpWidget(wrap(s, QuestionCard(q: question(note: 'old'))));
    await settle(t, 2);
    expect(find.widgetWithText(TextField, 'new text'), findsOneWidget);
    gate.complete();
    await settle(t, 3);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  testWidgets('a note saved offline is shown over the older copy', (t) async {
    final s = (await t.runAsync(() async => signedIn((_) async => throw const SocketException('no network'))))!;
    await t.runAsync(() => s.queueOfflineWrite(
        method: 'POST',
        path: '/api/bank/question/5/user-state',
        dedupeKey: 'qstate:5',
        body: {'is_bookmarked': true, 'user_notes': 'from the bus'}));
    final q = question(note: 'old');
    await t.pumpWidget(wrap(s, QuestionCard(q: q)));
    await settle(t, 6);
    expect(find.text('from the bus'), findsWidgets);
    expect(q.bookmarked, isTrue);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  testWidgets('a note saved later takes the place of one that still waits', (t) async {
    final s = (await t.runAsync(() async => signedIn((_) async => http.Response('{}', 200, headers: {'content-type': 'application/json'}))))!;
    await t.runAsync(() => s.queueOfflineWrite(
        method: 'POST', path: '/api/bank/question/5/user-state', dedupeKey: 'qstate:5', body: {'is_bookmarked': false, 'user_notes': 'first'}));
    await t.pumpWidget(wrap(s, QuestionCard(q: question(note: 'first'))));
    await settle(t, 3);
    await t.enterText(find.widgetWithText(TextField, 'first'), 'second');
    await t.pump(const Duration(milliseconds: 1000));
    // The waiting copy goes in the background after the save; a busy computer needs longer for the file.
    for (var i = 0; i < 100 && await t.runAsync(() => s.queuedBody('qstate:5')) != null; i++) {
      await settle(t, 2);
    }
    expect(await t.runAsync(() => s.queuedBody('qstate:5')), isNull);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  testWidgets('a countdown counts the time the phone slept; practice does not', (t) async {
    for (final timed in [true, false]) {
      final s = (await t.runAsync(() async => signedIn((_) async => http.Response('{}', 200, headers: {'content-type': 'application/json'}))))!;
      var now = DateTime(2026, 12, 22, 20);
      s.clock = () => now;
      await t.pumpWidget(wrap(s, QuestionPager(key: ValueKey(timed), questions: [question()], timedMinutes: timed ? 30 : null)));
      await t.pump(const Duration(seconds: 1));
      now = now.add(const Duration(minutes: 10)); // asleep
      await t.pump(const Duration(seconds: 1));
      expect(find.textContaining('19:59'), timed ? findsOneWidget : findsNothing);
      await t.pumpWidget(const SizedBox());
      await settle(t, 2);
    }
  });

  test('a pack counts as saved only for the questions that were saved', () {
    final s = signedIn((_) async => http.Response('{}', 200, headers: {'content-type': 'application/json'}));
    expect(s.packUnsaved, isFalse);
    s.setPack([question()]);
    expect(s.packUnsaved, isTrue);
    s.savedPackIds = s.packIds;
    expect(s.packUnsaved, isFalse);
    s.togglePack(question());
    expect(s.packUnsaved, isFalse, reason: 'an empty pack loses nothing');
  });
}
