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
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// An older change never replaces a newer one, and a saved pack still counts as saved after a restart.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Directory? tmp;

  http.Response ok() => http.Response(jsonEncode({'ok': true}), 200, headers: {'content-type': 'application/json'});

  Question question(String note) => Question(
      {'db_id': 5, 'id': 5, 'stable_key': 'k5', 'title': 'Q5', 'subject_name': 'IB Physics', 'marks': 2, 'question_text': 'Text', 'user_notes': note});

  AppState signedIn(Future<http.Response> Function(http.Request) answer, [Map<String, Object> prefs = const {}]) {
    SharedPreferences.setMockInitialValues(prefs);
    final dir = tmp = Directory.systemTemp.createTempSync('pp_order_');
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

  Widget wrap(AppState s, Question q) => ChangeNotifierProvider.value(
        value: s,
        child: MaterialApp(
            theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')), home: Scaffold(body: QuestionCard(q: q))),
      );

  Future<void> settle(WidgetTester t, [int rounds = 12]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  test('a saved pack still counts as saved after a restart, and is forgotten at sign-out', () async {
    final s = signedIn((_) async => ok(), {
      'pp_pack_items': jsonEncode([question('').raw]),
      'pp_pack_saved_ids': '5',
    });
    await s.init();
    expect(s.packIds, '5');
    expect(s.packUnsaved, isFalse);
    await s.signOut();
    expect(s.savedPackIds, '');
    expect((await SharedPreferences.getInstance()).getString('pp_pack_saved_ids'), isNull);
  });

  test('a waiting entry removed during the drain is not sent', () async {
    final sent = <String>[];
    late AppState s;
    s = signedIn((r) async {
      sent.add(r.url.path);
      if (r.url.path == '/api/a') await s.removeOutboxKey('note'); // a newer save of the note went through
      return ok();
    });
    await s.queueOfflineWrite(method: 'POST', path: '/api/a', dedupeKey: 'a', body: {});
    await s.queueOfflineWrite(method: 'POST', path: '/api/note', dedupeKey: 'note', body: {'user_notes': 'older'});
    await s.queueOfflineWrite(method: 'POST', path: '/api/b', dedupeKey: 'b', body: {});
    await s.drainOutbox();
    expect(sent, ['/api/a', '/api/b']);
    expect(await OfflineStore.instance.readOutbox(), isEmpty);
  });

  testWidgets('an older waiting note does not replace newer text that is being saved', (t) async {
    final gate = Completer<void>();
    final s = (await t.runAsync(() async => signedIn((r) async {
          if (r.method == 'POST') await gate.future;
          return ok();
        })))!;
    await t.runAsync(() => s.queueOfflineWrite(
        method: 'POST', path: '/api/bank/question/5/user-state', dedupeKey: 'qstate:5', body: {'is_bookmarked': false, 'user_notes': 'waiting'}));
    await t.pumpWidget(wrap(s, question('old')));
    await settle(t);
    await t.enterText(find.widgetWithText(TextField, 'waiting'), 'newer');
    await t.pump(const Duration(milliseconds: 1000)); // the save is on its way
    await t.pumpWidget(wrap(s, question('old')));
    await settle(t);
    expect(find.widgetWithText(TextField, 'newer'), findsOneWidget);
    gate.complete();
    await settle(t);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  testWidgets('a list asked for before a save does not bring the old note back; a change from elsewhere is shown', (t) async {
    final s = (await t.runAsync(() async => signedIn((_) async => ok())))!;
    await t.pumpWidget(wrap(s, question('old')));
    await settle(t, 3);
    await t.enterText(find.widgetWithText(TextField, 'old'), 'new text');
    await t.pump(const Duration(milliseconds: 1000));
    await settle(t); // saved
    await t.pumpWidget(wrap(s, question('old'))); // the late answer
    await settle(t, 3);
    expect(find.widgetWithText(TextField, 'new text'), findsOneWidget);
    await t.pumpWidget(wrap(s, question('from the web')));
    await settle(t, 3);
    expect(find.widgetWithText(TextField, 'from the web'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });
}
