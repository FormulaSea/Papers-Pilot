import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_pack_sync.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/state/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = OfflineStore.instance;
  late Directory tmp;
  late List<http.Request> asked;
  late FutureOr<http.Response?> Function(http.Request) answer;
  http.Response json(Object b, [int code = 200]) => http.Response(jsonEncode(b), code, headers: {'content-type': 'application/json'});
  const cookie = {'content-type': 'application/json', 'set-cookie': 'session=x; Path=/'};

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('pp_two_');
    store
      ..configureTestDirectories(tmp)
      ..setUserScope(1);
    asked = [];
    answer = (_) => null;
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient((r) async {
        asked.add(r);
        return await answer(r) ?? json({});
      });
  });
  tearDown(() {
    Api.instance.testClient = http.Client();
    tmp.deleteSync(recursive: true);
  });

  User person(int id) => User.fromJson({'id': id, 'username': 'u$id'});
  AppState state() => AppState()
    ..auth = AuthStatus.signedIn
    ..user = person(1);
  Future<void> put(String key, {String method = 'PUT', String path = '/api/x'}) =>
      store.enqueueWrite(method: method, path: path, body: {'k': key}, dedupeKey: key);
  Future<List<String>> keys(String scope) async => [for (final e in await store.readOutbox(scope: scope)) e.dedupeKey];

  test('what the first student did never lands with the next one', () async {
    await put('first');
    final id = (await store.readOutbox()).single.id;
    for (final change in <Future<Object?> Function()>[
      () => put('second'),
      () => store.recordOutboxFailure(id),
      () => store.removeOutboxByKey('second'),
      () => store.retryDeadLetters(),
      () => store.recordOutboxFailure(id, permanent: true),
    ]) {
      final running = change();
      store.setUserScope(2);
      await running;
      expect(await keys('u_2'), isEmpty);
      expect(await store.readDeadLetters(), isEmpty);
      store.setUserScope(1);
    }
    expect((await store.readDeadLetters()).single.dedupeKey, 'first');
    await store.retryDeadLetters();
    expect(await keys('u_1'), ['first']);
  });

  test('a page asked for by one student is not stored for the next', () async {
    final home = Completer<http.Response>();
    answer = (r) => r.url.path == '/api/home' ? home.future : null;
    final running = OfflineVaultSync.instance.downloadFullVault(user: person(1));
    for (var i = 0; i < 100 && !asked.any((r) => r.url.path == '/api/home'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(asked.any((r) => r.url.path == '/api/home'), isTrue);
    OfflineVaultSync.instance.cancel();
    store.setUserScope(2);
    home.complete(json({'user': {'username': 'alice'}}));
    await running;
    expect(await store.readJson('home'), isNull);
  });

  test('a pack that was just changed is not sent as the next student\'s', () async {
    final s = state();
    s.togglePack(Question({'db_id': 5, 'title': 'Q', 'subject_name': 'IB Physics'}));
    s
      ..user = person(2)
      ..store.setUserScope(2);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(asked.where((r) => r.url.path == '/api/packs/draft' && r.method == 'PUT'), isEmpty);
  });

  test('a margin note deleted before it was sent stays deleted', () async {
    var now = DateTime.now(), posts = 0;
    final s = state()..clock = () => now;
    await put('note_ann:n1', method: 'POST', path: '/api/notes/7/annotations');
    await put('note_ann_del:n1', method: 'DELETE', path: '/api/notes/annotations/n1');
    final server = <String>{};
    answer = (r) {
      if (r.method == 'POST') {
        if (++posts == 1) return json({'detail': 'busy'}, 503);
        server.add('n1');
      }
      if (r.method == 'DELETE') return server.remove('n1') ? json({}) : json({'detail': 'gone'}, 404);
      return null;
    };
    for (var i = 0; i < 3; i++) {
      await s.drainOutbox();
      now = now.add(const Duration(minutes: 1));
    }
    expect(server, isEmpty);
    expect(await keys('u_1'), isEmpty);
  });

  test('the time of a change does not move with the time zone', () {
    final at = DateTime(2026, 12, 25, 14);
    final e = OutboxEntry(id: '1', method: 'POST', path: '/x', dedupeKey: 'k', createdAt: at);
    expect(e.toJson()['created_at'], endsWith('Z'));
    expect(OutboxEntry.fromJson(e.toJson()).createdAt.isAtSameMomentAs(at), isTrue);
  });

  test('a sign-in the server no longer knows is forgotten', () async {
    answer = (r) => r.url.path == '/api/auth/me' ? json({'authenticated': false, 'user': null}) : http.Response('{}', 200, headers: cookie);
    final s = state();
    await s.api.get('/api/any');
    expect(s.api.hasSession, isTrue);
    await s.refreshMe();
    expect(s.auth, AuthStatus.signedOut);
    expect(s.api.hasSession, isFalse);
  });

  test('a reset also forgets refused answers', () async {
    final s = state();
    await put('a', method: 'POST', path: '/api/bank/question/1/attempt');
    await put('b', method: 'POST', path: '/api/concept-cards/3/review');
    await put('c');
    await store.recordOutboxFailure((await store.readOutbox()).first.id, permanent: true);
    await s.refreshDeadLetters();
    expect(s.deadLetterCount, 1);
    await s.forgetProgress();
    expect(s.deadLetterCount, 0);
    await store.retryDeadLetters();
    expect(await keys('u_1'), ['c']);
  });

  test('a refused drawing is set aside once a newer one is saved', () async {
    final s = state();
    await put('sp2:k');
    await store.recordOutboxFailure((await store.readOutbox()).single.id, permanent: true);
    await s.refreshDeadLetters();
    await s.removeOutboxKey('sp2:k');
    expect(s.deadLetterCount, 0);
    expect((await store.readSuperseded()).single.dedupeKey, 'sp2:k'); // kept, not thrown away
  });

  test('a coursework tick waits when the server is too busy', () async {
    answer = (r) => r.method == 'PATCH' ? json({'detail': 'slow down'}, 429) : null;
    state().saveCoursework('ia', tick: 'step1', on: true);
    for (var i = 0; i < 100 && (await keys('u_1')).isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(await keys('u_1'), ['coursework:ia:step1']);
  });
}
