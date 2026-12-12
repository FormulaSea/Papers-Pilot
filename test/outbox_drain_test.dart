import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Regression (2026-12-11): a permanent client error (e.g. 403) on one queued write used to stop the
/// FIFO drain, so every later offline change stayed queued forever. It must be dropped and the
/// rest of the queue must still sync; transient errors must still keep entries queued.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  final hits = <String>[];

  Future<AppState> signedIn(Map<String, int> statusByPath) async {
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('pp_outbox_');
    OfflineStore.instance
      ..configureTestDirectories(tmp)
      ..setUserScope(7);
    hits.clear();
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient((req) async {
        hits.add(req.url.path);
        final code = statusByPath[req.url.path] ?? 200;
        return http.Response(jsonEncode(code < 400 ? {'ok': true} : {'detail': 'nope'}), code,
            headers: {'content-type': 'application/json'});
      });
    return AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({'id': 7, 'username': 'outbox_tester', 'display_name': 'T'});
  }

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('403 entry is dropped and later writes still sync', () async {
    final s = await signedIn({'/api/bank/question/1/attempt': 403});
    await s.queueOfflineWrite(method: 'POST', path: '/api/bank/question/1/attempt', body: {'status': 'correct'});
    await s.queueOfflineWrite(method: 'POST', path: '/api/bank/question/2/attempt', body: {'status': 'correct'});
    await s.queueOfflineWrite(method: 'POST', path: '/api/bank/question/3/attempt', body: {'status': 'wrong'});

    final synced = await s.drainOutbox();

    expect(hits, containsAll(['/api/bank/question/2/attempt', '/api/bank/question/3/attempt']));
    expect(synced, 2);
    expect(await OfflineStore.instance.readOutbox(), isEmpty);
  });

  test('5xx keeps the entry queued with back-off; later writes still sync', () async {
    final s = await signedIn({'/api/bank/question/1/attempt': 503});
    await s.queueOfflineWrite(method: 'POST', path: '/api/bank/question/1/attempt', body: {'status': 'correct'});
    await s.queueOfflineWrite(method: 'POST', path: '/api/bank/question/2/attempt', body: {'status': 'correct'});

    await s.drainOutbox();

    expect(hits, contains('/api/bank/question/2/attempt'));
    final left = await OfflineStore.instance.readOutbox();
    expect(left.length, 1);
    expect(left.single.path, '/api/bank/question/1/attempt');
    expect(left.single.attempts, 1);
  });
}
