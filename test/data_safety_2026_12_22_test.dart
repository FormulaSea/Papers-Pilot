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
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/screens/settings_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A student's changes are not lost on the way: reading position without a connection, signing out with changes still
/// waiting, and a late 401 of a session that was already left.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  final sent = <String>[];
  var online = true;
  var code = 200;

  http.Response json(Object body, int status) =>
      http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

  Future<AppState> signedIn() async {
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('pp_safety_');
    OfflineStore.instance
      ..configureTestDirectories(tmp)
      ..setUserScope(7);
    sent.clear();
    online = true;
    code = 200;
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient((req) async {
        if (!online) throw const SocketException('no network');
        sent.add('${req.method} ${req.url.path} ${req.body}');
        return code < 400 ? json({'ok': true}, code) : json({'detail': 'no'}, code);
      });
    final s = AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({'id': 7, 'username': 'safe', 'display_name': 'S'});
    // what AppState.init() attaches: a 401 signs out and leaves the student's queue on the device
    Api.instance.onUnauthorized = () {
      s.auth = AuthStatus.signedOut;
      s.user = null;
      s.outboxCount = 0;
      OfflineStore.instance.setUserScope(null);
    };
    return s;
  }

  tearDown(() async {
    Api.instance
      ..onUnauthorized = null
      ..testClient = http.Client();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Map<String, dynamic> note(int page) => {'id': 5, 'page': page, 'pages': 9, 'title': 'N'};

  test('a page reached offline waits in the outbox, latest page once, and is sent later', () async {
    final s = await signedIn();
    online = false;
    s.rememberNote(note(6));
    await s.sendBeforeSignOut();
    s.rememberNote(note(4));
    expect(await s.sendBeforeSignOut(), 1);
    final e = (await OfflineStore.instance.readOutbox()).single;
    expect(e.path, '/api/notes/5/read');
    expect(e.body, {'page': 4, 'max_page': 6});
    online = true;
    expect(await s.sendBeforeSignOut(), 0);
    expect(sent.where((r) => r.contains('/api/notes/5/read')).length, 1);
    s.dispose();
  });

  test('a refused page is not queued, and nothing is queued for the next student', () async {
    final s = await signedIn();
    code = 404;
    s.rememberNote(note(2));
    expect(await s.sendBeforeSignOut(), 0);
    final gate = Completer<void>();
    Api.instance.testClient = MockClient((req) async {
      await gate.future;
      return json({'detail': 'busy'}, 404 + 99);
    });
    s.rememberNote(note(3));
    final left = s.sendBeforeSignOut(limit: const Duration(milliseconds: 50));
    await left;
    OfflineStore.instance.setUserScope(8);
    s.user = User.fromJson({'id': 8, 'username': 'other', 'display_name': 'O'});
    gate.complete();
    await Future<void>.delayed(const Duration(seconds: 6)); // past the client's own retries
    expect(await OfflineStore.instance.readOutbox(), isEmpty);
    s.dispose();
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('a page just reached is counted when the network hangs or the session has ended', () async {
    final s = await signedIn();
    final hang = Completer<void>();
    Api.instance.testClient = MockClient((req) async {
      await hang.future;
      return json({'ok': true}, 200);
    });
    s.rememberNote(note(4));
    expect(await s.sendBeforeSignOut(limit: const Duration(milliseconds: 80)), 1);
    hang.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    s.dispose();

    final e = await signedIn();
    code = 401;
    e.rememberNote(note(5));
    expect(await e.sendBeforeSignOut(), 1);
    expect(e.auth, AuthStatus.signedOut);
    OfflineStore.instance.setUserScope(7);
    expect((await OfflineStore.instance.readOutbox()).single.body?['page'], 5);
    e.dispose();
  });

  test('a new sign-in is a new session, and a download does not go on with it', () async {
    final s = await signedIn();
    var calls = 0;
    Api.instance.testClient = MockClient((req) async {
      if (req.url.path == '/api/file') calls++;
      return json({'detail': 'busy'}, calls <= 1 ? 503 : 401);
    });
    final old = Api.instance.bytes('http://pp.test/api/file').then<Object>((b) => b).catchError((Object e) => e);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    Api.instance.sessionStarted();
    expect((await old as ApiException).status, 401);
    expect(calls, 1);
    expect(s.auth, AuthStatus.signedIn);
    s.dispose();
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('a late 401 of an earlier session does not end the current one', () async {
    final s = await signedIn();
    final gates = <Completer<void>>[];
    Api.instance.testClient = MockClient((req) async {
      final g = Completer<void>();
      gates.add(g);
      await g.future;
      return json({'detail': 'signed out'}, 401);
    });
    final old = [
      Api.instance.get('/api/x').catchError((Object e) => e),
      Api.instance.bytes('http://pp.test/api/file').then<Object>((b) => b).catchError((Object e) => e),
      Api.instance.downloadNotePdf(5).then<Object>((b) => b).catchError((Object e) => e),
    ];
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await Api.instance.clearSession(); // signed out, then in again
    for (final g in gates) {
      g.complete();
    }
    for (final r in await Future.wait(old)) {
      expect((r as ApiException).status, 401);
    }
    expect(s.auth, AuthStatus.signedIn);

    Api.instance.testClient = MockClient((req) async => json({'detail': 'signed out'}, 401));
    await Api.instance.get('/api/x').catchError((Object e) => e);
    expect(s.auth, AuthStatus.signedOut, reason: 'a 401 of the current session still ends it');
    s.dispose();
  });

  Future<AppState> openSettings(WidgetTester t) async {
    late AppState s;
    await t.runAsync(() async {
      s = await signedIn();
      await s.queueOfflineWrite(method: 'POST', path: '/api/bank/question/1/attempt', body: {'status': 'correct'});
    });
    t.view.physicalSize = const Size(1200, 5200);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider.value(value: s), ChangeNotifierProvider(create: (_) => Updater())],
      child: MaterialApp(theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')), home: const SettingsScreen()),
    ));
    await t.pump(const Duration(milliseconds: 300));
    return s;
  }

  Future<void> settle(WidgetTester t) async {
    // file access needs real time, the client's retries and limits need test time
    for (var i = 0; i < 60; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  /// A sign-out is many file steps one after the other; a slow disk needs more rounds than [settle] has.
  Future<void> until(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 20 && !done(); i++) {
      await settle(t);
    }
  }

  Future<void> tapLogOut(WidgetTester t) async {
    await t.ensureVisible(find.text('Log out'));
    await t.tap(find.text('Log out'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Log out')));
    await settle(t);
  }

  testWidgets('logging out offline warns, and staying keeps the change', (t) async {
    final s = await openSettings(t);
    online = false;
    await tapLogOut(t);
    await until(t, () => find.text('Not everything is saved').evaluate().isNotEmpty);
    expect(find.text('Not everything is saved'), findsOneWidget);
    expect(find.textContaining('1 change has not reached'), findsOneWidget);
    await t.tap(find.text('Stay logged in'));
    await settle(t);
    expect(s.auth, AuthStatus.signedIn);
    expect((await t.runAsync(() => OfflineStore.instance.readOutbox()))!.length, 1);
  });

  testWidgets('logging out online sends the change first, without a warning', (t) async {
    final s = await openSettings(t);
    await tapLogOut(t);
    await until(t, () => s.auth == AuthStatus.signedOut);
    expect(find.text('Not everything is saved'), findsNothing);
    expect(sent.any((r) => r.contains('/api/bank/question/1/attempt')), isTrue);
    expect(s.auth, AuthStatus.signedOut);
  });

  testWidgets('logging out with an expired session keeps the change for the same student', (t) async {
    final s = await openSettings(t);
    code = 401;
    await tapLogOut(t);
    await until(t, () => s.auth == AuthStatus.signedOut);
    final left = await t.runAsync(() async {
      OfflineStore.instance.setUserScope(7);
      return OfflineStore.instance.readOutbox();
    });
    expect(left!.length, 1);
  });
}
