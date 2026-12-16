import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_filex/open_filex.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/notification_service.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Things that must happen once: one send per queued entry, one APK download, one init, one Idempotency-Key per
/// user action (random, reused only when the same queued action is replayed).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  final reqs = <http.BaseRequest>[];

  Future<AppState> signedIn(
      Future<http.Response> Function(http.Request) handler) async {
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('pp_once_');
    OfflineStore.instance
      ..configureTestDirectories(tmp)
      ..setUserScope(7);
    reqs.clear();
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient((req) async {
        reqs.add(req);
        return handler(req);
      });
    return AppState()
      ..auth = AuthStatus.signedIn
      ..user =
          User.fromJson({'id': 7, 'username': 'once', 'display_name': 'T'});
  }

  http.Response ok() => http.Response(jsonEncode({'ok': true}), 200,
      headers: {'content-type': 'application/json'});

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('two concurrent drainOutbox calls send each entry once', () async {
    final s = await signedIn((r) async {
      await Future.delayed(const Duration(milliseconds: 20));
      return ok();
    });
    await s.queueOfflineWrite(
        method: 'POST',
        path: '/api/bank/question/1/attempt',
        body: {'status': 'correct'});
    await Future.wait([s.drainOutbox(), s.drainOutbox()]);
    expect(reqs.length, 1);
  });

  test('entry queued during a drain is sent by a follow-up pass', () async {
    late AppState s;
    var first = true;
    s = await signedIn((r) async {
      if (first) {
        first = false;
        await s.queueOfflineWrite(
            method: 'POST',
            path: '/api/bank/question/2/attempt',
            body: {'status': 'wrong'});
        unawaited(
            s.drainOutbox()); // requested while the first drain is running
      }
      return ok();
    });
    await s.queueOfflineWrite(
        method: 'POST',
        path: '/api/bank/question/1/attempt',
        body: {'status': 'correct'});
    await s.drainOutbox();
    expect(reqs.map((r) => r.url.path),
        ['/api/bank/question/1/attempt', '/api/bank/question/2/attempt']);
    expect(await OfflineStore.instance.readOutbox(), isEmpty);
  });

  test('replay sends the same Idempotency-Key as the original attempt',
      () async {
    final s = await signedIn((r) async => ok());
    final key = Api.newIdempotencyKey();
    expect(key, matches(RegExp(r'^[0-9a-f]{32}$')));
    await s.queueOfflineWrite(
        method: 'POST',
        path: '/api/bank/question/1/attempt',
        body: {'status': 'correct'},
        idempotencyKey: key);
    // Survives a restart: re-read from disk.
    expect(
        (await OfflineStore.instance.readOutbox()).single.idempotencyKey, key);
    await s.drainOutbox();
    expect(reqs.single.headers['Idempotency-Key'], key);
  });

  test(
      'live send and its queued replay share the key; two identical answers get different keys',
      () async {
    final s = await signedIn((r) async => ok());
    final k1 = Api.newIdempotencyKey(), k2 = Api.newIdempotencyKey();
    expect(k1, isNot(k2));
    final body = {'status': 'correct', 'pass_id': 'p'};
    await s.queueOfflineWrite(
        method: 'POST',
        path: '/api/bank/question/1/attempt',
        body: body,
        idempotencyKey: k1);
    await s.queueOfflineWrite(
        method: 'POST',
        path: '/api/bank/question/1/attempt',
        body: body,
        idempotencyKey: k2);
    await s.drainOutbox();
    expect(reqs.length, 2);
    expect(reqs.map((r) => r.headers['Idempotency-Key']).toSet(), {k1, k2});
    // Api.post sets the header too.
    await Api.instance
        .post('/api/sessions', {'a': 1}, const Duration(seconds: 5), k1);
    expect(reqs.last.headers['Idempotency-Key'], k1);
  });

  test('a re-mark is queued after a keyed attempt, not folded into it (its replay would drop the change)',
      () async {
    final s = await signedIn((r) async => ok());
    final key = Api.newIdempotencyKey();
    await s.queueOfflineWrite(
        method: 'POST',
        path: '/api/bank/question/5/attempt',
        body: {'status': 'wrong', 'duration_sec': 30},
        idempotencyKey: key);
    await s.queueOfflineWrite(
        method: 'POST',
        path: '/api/bank/question/5/attempt',
        body: {'status': 'wrong', 'error_tag': 'concept', 'update_latest': true});
    final q = await OfflineStore.instance.readOutbox();
    expect(q.length, 2);
    expect(q.first.idempotencyKey, key);
    expect(q.first.body?['error_tag'], isNull);
    expect(q.last.body?['update_latest'], true);
    await s.drainOutbox();
    // the attempt goes first with its key, then the re-mark
    expect(reqs.length, 2);
    expect(reqs.first.headers['Idempotency-Key'], key);
    expect(jsonDecode((reqs.last as http.Request).body)['error_tag'], 'concept');
  });

  test('a re-mark still folds into a legacy attempt without a key', () async {
    final s = await signedIn((r) async => ok());
    await s.queueOfflineWrite(
        method: 'POST', path: '/api/bank/question/6/attempt', body: {'status': 'wrong', 'duration_sec': 30});
    await s.queueOfflineWrite(
        method: 'POST',
        path: '/api/bank/question/6/attempt',
        body: {'status': 'wrong', 'error_tag': 'concept', 'update_latest': true});
    final q = await OfflineStore.instance.readOutbox();
    expect(q.length, 1);
    expect(q.single.body?['error_tag'], 'concept');
  });

  test('two offline reviews of one card are both kept and both sent', () async {
    final s = await signedIn((r) async => ok());
    for (final rating in ['again', 'good']) {
      await s.queueOfflineWrite(
          method: 'POST',
          path: '/api/concept-cards/c1/review',
          body: {'rating': rating},
          dedupeKey: 'cc_rev:c1',
          idempotencyKey: Api.newIdempotencyKey());
    }
    final q = await OfflineStore.instance.readOutbox();
    expect(q.map((e) => e.body?['rating']), ['again', 'good']);
    expect(await s.drainOutbox(), 2);
    expect(reqs.map((r) => jsonDecode((r as http.Request).body)['rating']), ['again', 'good']);
    // unkeyed state writes still replace each other (latest wins)
    await s.queueOfflineWrite(method: 'PUT', path: '/api/x', body: {'v': 1}, dedupeKey: 'x');
    await s.queueOfflineWrite(method: 'PUT', path: '/api/x', body: {'v': 2}, dedupeKey: 'x');
    expect((await OfflineStore.instance.readOutbox()).single.body?['v'], 2);
  });

  test('a write that hit a server error is queued, a refusal is not', () {
    for (final st in [500, 502, 503, 504, 408, 429]) {
      expect(ApiException(st, 'x').shouldQueue, isTrue, reason: '$st');
    }
    expect(ApiException(0, 'x', offline: true).shouldQueue, isTrue);
    expect(ApiException(409, 'x', body: {'retry': true}).shouldQueue, isTrue);
    for (final st in [400, 403, 404, 409, 422]) {
      expect(ApiException(st, 'x').shouldQueue, isFalse, reason: '$st');
    }
  });

  test('a 404 on a queued answer keeps it under "Couldn\'t sync"; a 404 on a delete is done', () async {
    final s = await signedIn((r) async => http.Response('{"detail":"Not Found"}', 404));
    await s.queueOfflineWrite(
        method: 'POST', path: '/api/bank/question/3/attempt', body: {'status': 'correct'}, idempotencyKey: 'k3');
    await s.queueOfflineWrite(method: 'DELETE', path: '/api/notes/annotations/a1', dedupeKey: 'note_ann_del:a1');
    await s.drainOutbox(force: true);
    expect(await OfflineStore.instance.readOutbox(), isEmpty);
    final dead = await OfflineStore.instance.readDeadLetters();
    expect(dead.map((e) => e.path), ['/api/bank/question/3/attempt']);
    expect(dead.single.idempotencyKey, 'k3');
  });

  test('a replayed change says how old it is; a superseded one is set aside, not deleted or nagged', () async {
    final s = await signedIn((r) async => http.Response(
        jsonEncode({'detail': 'A newer change was saved on another device.', 'superseded': true}), 409,
        headers: {'content-type': 'application/json'}));
    await s.queueOfflineWrite(
        method: 'POST', path: '/api/bank/question/4/user-state', body: {'user_notes': 'old'}, dedupeKey: 'qstate:4');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await s.drainOutbox(force: true);
    final age = int.parse(reqs.single.headers['X-PP-Action-Age']!);
    expect(age, greaterThanOrEqualTo(30));
    expect(age, lessThan(60000));
    expect(await OfflineStore.instance.readOutbox(), isEmpty);
    expect(await OfflineStore.instance.readDeadLetters(), isEmpty); // not a "Couldn't sync" item
    expect((await OfflineStore.instance.readSuperseded()).single.body?['user_notes'], 'old');
    expect(s.deadLetterCount, 0);
  });

  test('a live request carries no action age', () async {
    final s = await signedIn((r) async => ok());
    await s.api.post('/api/bank/question/4/user-state', {'user_notes': 'now'});
    expect(reqs.single.headers.containsKey('X-PP-Action-Age'), isFalse);
  });

  test('legacy entry without a key is still sent, without the header',
      () async {
    final s = await signedIn((r) async => ok());
    await s.queueOfflineWrite(
        method: 'POST',
        path: '/api/bank/question/1/attempt',
        body: {'status': 'correct'});
    final e = (await OfflineStore.instance.readOutbox()).single;
    expect(e.idempotencyKey, isNull);
    expect(e.toJson().containsKey('idem_key'), isFalse);
    expect(OutboxEntry.fromJson(e.toJson()).idempotencyKey, isNull);
    expect(await s.drainOutbox(), 1);
    expect(reqs.single.headers.containsKey('Idempotency-Key'), isFalse);
  });

  test('409 {"retry": true} keeps the entry queued (not success, not dropped)',
      () async {
    final s = await signedIn((r) async => http.Response(
        jsonEncode({'detail': 'in progress', 'retry': true}), 409,
        headers: {'content-type': 'application/json'}));
    await s.queueOfflineWrite(
        method: 'POST',
        path: '/api/bank/question/1/attempt',
        body: {'status': 'correct'},
        idempotencyKey: 'abc');
    expect(await s.drainOutbox(), 0);
    final left = await OfflineStore.instance.readOutbox();
    expect(left.length, 1);
    expect(left.single.idempotencyKey, 'abc');
    expect(await OfflineStore.instance.readDeadLetters(), isEmpty);
  });

  test('two concurrent updater install() calls download once', () async {
    final apk = utf8.encode('payload');
    final sha = sha256.convert(apk).toString();
    final dl = <String>[];
    final dir = await Directory.systemTemp.createTemp('pp_u_');
    final feed = {
      'version': '1.1.7',
      'build': 10107,
      'min_build': 0,
      'apk_url': 'https://e.test/a.apk',
      'sha256': '',
      'size': 74,
      'notes': 'x',
      'apks': {
        'arm64-v8a': {
          'url': 'https://e.test/arm.apk',
          'sha256': sha,
          'size': apk.length
        },
        'universal': {'url': 'https://e.test/a.apk', 'sha256': '', 'size': 74},
      },
    };
    final u = Updater(
      feedUrlOverride:
          'https://github.com/x/y/releases/latest/download/latest.json',
      isAndroidOverride: true,
      currentBuildOverride: 10102,
      tempDirProvider: () async {
        await Future.delayed(const Duration(milliseconds: 30));
        return dir;
      },
      openInstaller: (p) async =>
          OpenResult(type: ResultType.done, message: 'd'),
      clientFactory: () => MockClient.streaming((req, _) async {
        if (req.url.toString().contains('latest.json')) {
          final b = utf8.encode(jsonEncode(feed));
          return http.StreamedResponse(Stream.value(b), 200,
              contentLength: b.length);
        }
        dl.add(req.url.toString());
        await Future.delayed(const Duration(milliseconds: 30));
        return http.StreamedResponse(Stream.value(apk), 200,
            contentLength: apk.length);
      }),
    );
    u.supportedAbis = const ['arm64-v8a'];
    u.latest = UpdateInfo.fromJson(feed);
    await Future.wait([u.install(), u.install()]);
    expect(dl.length, 1);
    await dir.delete(recursive: true);
  });

  test('two concurrent updater check() calls fetch the feed once', () async {
    var feedCalls = 0;
    final u = Updater(
      feedUrlOverride:
          'https://github.com/x/y/releases/latest/download/latest.json',
      isAndroidOverride: true,
      currentBuildOverride: 10102,
      clientFactory: () => MockClient((req) async {
        feedCalls++;
        await Future.delayed(const Duration(milliseconds: 20));
        return http.Response(
            jsonEncode({
              'version': '1.1.5',
              'build': 10105,
              'min_build': 0,
              'apk_url': 'https://e.test/a.apk',
              'sha256': '',
              'size': 1,
              'notes': ''
            }),
            200);
      }),
    );
    u.supportedAbis = const ['arm64-v8a'];
    await Future.wait([u.check(force: true), u.check(force: true)]);
    expect(feedCalls, 1);
  });

  test('concurrent NotificationService.init() runs the init body once',
      () async {
    SharedPreferences.setMockInitialValues({});
    final n = NotificationService.instance;
    final before = n.initRuns;
    await Future.wait([n.init(), n.init()]);
    expect(n.initRuns - before, 1);
  });
}
