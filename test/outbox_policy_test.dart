import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_pack_sync.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Outbox policy shared with the iOS app: offline stops without counting, 404/410 drop, 5xx/408/429 back off
/// per entry, other 4xx dead-letter at once, successes are removed immediately, attempt writes are never lost.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  final hits = <String>[];
  late Map<String, int> status; // path -> status; -1 = connection error; missing = 200
  late bool Function(http.Request)? onRequest;
  late AppState state;
  var now = DateTime(2026, 12, 12, 12);

  Future<AppState> signedIn() async {
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('pp_policy_');
    OfflineStore.instance
      ..configureTestDirectories(tmp)
      ..setUserScope(7);
    hits.clear();
    status = {};
    onRequest = null;
    now = DateTime(2026, 12, 12, 12);
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient((req) async {
        hits.add(req.url.path);
        onRequest?.call(req);
        final code = status[req.url.path] ?? 200;
        if (code == -1) throw const SocketException('offline');
        return http.Response(jsonEncode(code < 400 ? {'ok': true} : {'detail': 'nope'}), code,
            headers: {'content-type': 'application/json'});
      });
    state = AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({'id': 7, 'username': 'policy_tester', 'display_name': 'T'})
      ..clock = () => now;
    return state;
  }

  final store = OfflineStore.instance;
  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Future<void> q(AppState s, int n, {String method = 'POST'}) =>
      s.queueOfflineWrite(method: method, path: '/api/x/$n', body: {'n': n});

  group('R-17 poison entries', () {
    test('500 forever: later entries sync, entry keeps attempts and back-off; dead-letters only after 10 AND 24 h', () async {
      final s = await signedIn();
      status['/api/x/1'] = 500;
      await q(s, 1);
      await q(s, 2);
      await q(s, 3);

      expect(await s.drainOutbox(), 2);
      var left = await store.readOutbox();
      expect(left.map((e) => e.path), ['/api/x/1']);
      expect(left.single.attempts, 1);
      expect(left.single.retryAt!.isAtSameMomentAs(now.add(const Duration(seconds: 5))), isTrue);
      expect(left.single.retryAt!.isUtc, isTrue);
      expect(await store.readDeadLetters(), isEmpty);

      // Not due yet: skipped without a request, unless forced.
      hits.clear();
      await s.drainOutbox();
      expect(hits, isEmpty);
      await s.drainOutbox(force: true);
      expect(hits, ['/api/x/1']);
      expect((await store.readOutbox()).single.attempts, 2);

      // Back-off doubles and caps at 15 min.
      expect(OfflineStore.outboxBackoff(1), const Duration(seconds: 5));
      expect(OfflineStore.outboxBackoff(2), const Duration(seconds: 10));
      expect(OfflineStore.outboxBackoff(20), const Duration(minutes: 15));

      // 10+ attempts but still inside 24 h: stays queued.
      for (var i = 0; i < 12; i++) {
        now = now.add(const Duration(minutes: 16));
        await s.drainOutbox();
      }
      left = await store.readOutbox();
      expect(left.single.attempts, greaterThanOrEqualTo(10));
      expect(await store.readDeadLetters(), isEmpty);

      // Past 24 h since the first failure: dead-lettered, never silently deleted.
      now = now.add(const Duration(hours: 24));
      await s.drainOutbox();
      expect(await store.readOutbox(), isEmpty);
      expect((await store.readDeadLetters()).single.path, '/api/x/1');
      expect(s.deadLetterCount, 1);
    });

    test('429 and 408 are transient too', () async {
      final s = await signedIn();
      status['/api/x/1'] = 429;
      status['/api/x/2'] = 408;
      await q(s, 1);
      await q(s, 2);
      await q(s, 3);
      expect(await s.drainOutbox(), 1);
      expect((await store.readOutbox()).map((e) => e.attempts), [1, 1]);
      expect(await store.readDeadLetters(), isEmpty);
    });

    test('a failing entry also holds back later entries for the same target', () async {
      final s = await signedIn();
      status['/api/x/1'] = 503;
      await s.queueOfflineWrite(method: 'PUT', path: '/api/x/1', body: {'v': 1}, dedupeKey: 'a');
      await s.queueOfflineWrite(method: 'PUT', path: '/api/x/1', body: {'v': 2}, dedupeKey: 'b');
      await s.queueOfflineWrite(method: 'PUT', path: '/api/x/9', body: {'v': 3}, dedupeKey: 'c');
      await s.drainOutbox();
      expect(hits, ['/api/x/1', '/api/x/9']); // second same-path entry skipped, other target still sent
      expect((await store.readOutbox()).map((e) => e.dedupeKey), ['a', 'b']);
    });

    test('400/404/410 dead-letter at once (kept, never deleted); a DELETE that gets 404/410 is done', () async {
      final s = await signedIn();
      status['/api/x/1'] = 400;
      status['/api/x/2'] = 404;
      status['/api/x/3'] = 410;
      status['/api/x/5'] = 404;
      status['/api/x/6'] = 410;
      await q(s, 1);
      await q(s, 2);
      await q(s, 3);
      await q(s, 4);
      await q(s, 5, method: 'DELETE');
      await q(s, 6, method: 'DELETE');
      expect(await s.drainOutbox(), 1);
      expect(await store.readOutbox(), isEmpty);
      expect((await store.readDeadLetters()).map((e) => e.path), ['/api/x/1', '/api/x/2', '/api/x/3']);
      expect(s.deadLetterCount, 3);
      expect(s.outboxCount, 0);
    });

    test('413 queued page-save dead-letters and keeps the payload', () async {
      final s = await signedIn();
      status['/api/notes/5/canvas/1'] = 413;
      await s.queueOfflineWrite(method: 'PUT', path: '/api/notes/5/canvas/1', body: {'objects': [1, 2]}, dedupeKey: 'note_canvas:5:1');
      await s.drainOutbox();
      final dead = await store.readDeadLetters();
      expect(dead.single.body, {'objects': [1, 2]});
    });

    test('offline error stops the drain and counts nothing', () async {
      final s = await signedIn();
      status['/api/x/2'] = -1;
      await q(s, 1);
      await q(s, 2);
      await q(s, 3);
      expect(await s.drainOutbox(), 1);
      expect(hits, ['/api/x/1', '/api/x/2']);
      final left = await store.readOutbox();
      expect(left.map((e) => e.attempts), [0, 0]);
      expect(left.every((e) => e.retryAt == null), isTrue);
    });

    test('Retry requeues dead letters with fresh counters and sends them', () async {
      final s = await signedIn();
      status['/api/x/1'] = 422;
      await q(s, 1);
      await s.drainOutbox();
      expect(s.deadLetterCount, 1);
      status.clear(); // server accepts now
      expect(await s.retryDeadLetters(), 1);
      expect(await store.readDeadLetters(), isEmpty);
      expect(await store.readOutbox(), isEmpty);
      expect(s.deadLetterCount, 0);

      // Counters are reset when requeued (without sending).
      status['/api/x/2'] = 400;
      await q(s, 2);
      await s.drainOutbox();
      await store.retryDeadLetters();
      final e = (await store.readOutbox()).single;
      expect([e.attempts, e.firstFailedAt, e.retryAt], [0, null, null]);
    });

    test('old outbox JSON without the new fields still loads; dead letters are purged with user data', () async {
      final s = await signedIn();
      final f = File('${tmp.path}/support/pp_outbox/u_7.json')..createSync(recursive: true);
      f.writeAsStringSync(jsonEncode([
        {'id': '1', 'method': 'POST', 'path': '/api/x/1', 'body': {'a': 1}, 'dedupe_key': 'k', 'created_at': '2026-01-01T00:00:00.000'}
      ]));
      final e = (await store.readOutbox()).single;
      expect([e.attempts, e.retryAt, e.isDue(now)], [0, null, true]);
      expect(await s.drainOutbox(), 1);

      status['/api/x/2'] = 400;
      await q(s, 2);
      await s.drainOutbox();
      expect(await store.readDeadLetters(), isNotEmpty);
      await store.purgeAllUserData();
      store.setUserScope(7);
      expect(await store.readDeadLetters(), isEmpty);
    });
  });

  group('R-18 immediate removal', () {
    test('10 queued, 401 after 6: exactly 4 remain', () async {
      final s = await signedIn();
      for (var i = 1; i <= 10; i++) {
        await q(s, i);
      }
      status['/api/x/7'] = 401;
      expect(await s.drainOutbox(), 6);
      final left = await store.readOutbox();
      expect(left.map((e) => e.path), ['/api/x/7', '/api/x/8', '/api/x/9', '/api/x/10']);
    });

    test('account change mid-drain: the accepted entry is removed from the original user, not replayed', () async {
      final s = await signedIn();
      for (var i = 1; i <= 4; i++) {
        await q(s, i);
      }
      onRequest = (req) {
        if (req.url.path == '/api/x/3') {
          s.user = User.fromJson({'id': 8, 'username': 'other', 'display_name': 'O'});
          store.setUserScope(8);
        }
        return true;
      };
      expect(await s.drainOutbox(), 3);
      expect(hits, ['/api/x/1', '/api/x/2', '/api/x/3']);
      store.setUserScope(7);
      expect((await store.readOutbox()).map((e) => e.path), ['/api/x/4']);
      store.setUserScope(8);
      expect(await store.readOutbox(), isEmpty);
    });
  });

  group('review fixes', () {
    test('timestamps are stored in UTC; old offset-less values still load', () async {
      final s = await signedIn();
      status['/api/x/1'] = 500;
      await q(s, 1);
      await s.drainOutbox();
      final raw = File('${tmp.path}/support/pp_outbox/u_7.json').readAsStringSync();
      expect(raw, contains('Z"'));
      final e = OutboxEntry.fromJson({'id': '1', 'retry_at': '2026-12-12T12:00:05.000', 'first_failed_at': '2026-12-12T12:00:00.000'});
      expect(e.retryAt, DateTime(2026, 12, 12, 12, 0, 5));
      expect(e.isDue(DateTime(2026, 12, 12, 12, 0, 6)), isTrue);
    });

    test('an update folded into an attempt while its POST is in flight is not lost', () async {
      final s = await signedIn();
      const path = '/api/bank/question/5/attempt';
      await s.queueOfflineWrite(method: 'POST', path: path, dedupeKey: 'attempt:5:p', body: {'status': 'wrong', 'duration_sec': 30});
      onRequest = (req) {
        // The student taps an error tag while the fresh attempt is being sent.
        s.queueOfflineWrite(
            method: 'POST', path: path, dedupeKey: 'attempt:5:p',
            body: {'status': 'wrong', 'error_tag': 'careless', 'duration_sec': 0, 'update_latest': true});
        return true;
      };
      expect(await s.drainOutbox(), 1);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final left = await store.readOutbox();
      expect(left.length, 1);
      expect(left.single.body!['update_latest'], true);
      expect(left.single.body!['error_tag'], 'careless');
      // Next drain sends it as an update of the attempt that now exists.
      onRequest = null;
      expect(await s.drainOutbox(), 1);
      expect(await store.readOutbox(), isEmpty);
    });

    test('dead-lettered fresh attempt takes its queued update_latest entries with it', () async {
      final s = await signedIn();
      const path = '/api/bank/question/5/attempt';
      status[path] = 400;
      // Build the state directly: a fresh attempt followed by an update that could not be folded in.
      await store.replaceOutbox([
        OutboxEntry(id: '1', method: 'POST', path: path, body: {'status': 'wrong', 'update_latest': false}, dedupeKey: 'attempt:5:p', createdAt: now),
        OutboxEntry(id: '2', method: 'POST', path: path, body: {'status': 'wrong', 'error_tag': 'x', 'update_latest': true}, dedupeKey: 'attempt:5:p', createdAt: now),
        OutboxEntry(id: '3', method: 'POST', path: '/api/x/1', body: {}, dedupeKey: 'other', createdAt: now),
      ]);
      await s.drainOutbox();
      expect(hits, [path, '/api/x/1']); // the dependent update was never sent
      expect((await store.readDeadLetters()).map((e) => e.id), ['1', '2']);
      expect(await store.readOutbox(), isEmpty);
    });
  });

  group('R-16 attempt re-mark / tag', () {
    const path = '/api/bank/question/5/attempt';
    const key = 'attempt:5:pass1';

    test('offline wrong then tag leaves ONE fresh attempt carrying the tag', () async {
      final s = await signedIn();
      await s.queueOfflineWrite(
          method: 'POST', path: path, dedupeKey: key,
          body: {'status': 'wrong', 'marks_earned': 0, 'duration_sec': 42, 'pass_id': 'pass1'});
      await s.queueOfflineWrite(
          method: 'POST', path: path, dedupeKey: key,
          body: {'status': 'wrong', 'error_tag': 'careless', 'marks_earned': 0, 'duration_sec': 0, 'pass_id': 'pass1', 'update_latest': true});
      final list = await store.readOutbox();
      expect(list.length, 1);
      expect(list.single.body!['update_latest'], false);
      expect(list.single.body!['error_tag'], 'careless');
      expect(list.single.body!['duration_sec'], 42);
    });

    test('update for an attempt that is not queued is appended and keeps update_latest', () async {
      final s = await signedIn();
      await s.queueOfflineWrite(
          method: 'POST', path: path, dedupeKey: key, body: {'status': 'wrong', 'pass_id': 'pass1'});
      await s.queueOfflineWrite(
          method: 'POST', path: path, dedupeKey: 'attempt:5:pass2',
          body: {'status': 'wrong', 'error_tag': 'x', 'pass_id': 'pass2', 'update_latest': true});
      final list = await store.readOutbox();
      expect(list.length, 2);
      expect(list.last.body!['update_latest'], true);
      expect(list.first.body!.containsKey('error_tag'), false);
    });

    test('two fresh attempts under one key are both kept, in order', () async {
      final s = await signedIn();
      await s.queueOfflineWrite(method: 'POST', path: path, dedupeKey: key, body: {'status': 'wrong'});
      await s.queueOfflineWrite(method: 'POST', path: path, dedupeKey: key, body: {'status': 'correct'});
      expect((await store.readOutbox()).map((e) => e.body!['status']), ['wrong', 'correct']);
    });

    test('non-attempt writes still dedupe by key', () async {
      final s = await signedIn();
      await s.queueOfflineWrite(method: 'PUT', path: '/api/p', dedupeKey: 'p', body: {'v': 1});
      await s.queueOfflineWrite(method: 'PUT', path: '/api/p', dedupeKey: 'p', body: {'v': 2});
      expect((await store.readOutbox()).single.body, {'v': 2});
    });
  });

  group('R-13 page full', () {
    test('413 is recognised as page full with the shared copy; offline 413-less errors are not', () {
      expect(ApiException(413, 'x').isPageFull, isTrue);
      expect(ApiException(0, 'x', offline: true).isPageFull, isFalse);
      expect(ApiException(500, 'x').isPageFull, isFalse);
      expect(kPageFullMessage, 'This page is full. Erase some strokes, then try again.');
    });
  });

  group('R-22 question pagination', () {
    Future<BankPages> run(int total, {int? emptyAfter, int maxPages = 200}) {
      final pages = <int>[];
      return OfflineVaultSync.paginateBank(
        pageSize: 100,
        maxPages: maxPages,
        fetchPage: (p) async {
          pages.add(p);
          final start = (p - 1) * 100;
          final n = (emptyAfter != null && p > emptyAfter) ? 0 : (total - start).clamp(0, 100);
          return {
            'total_matching': total,
            'questions': [for (var i = 0; i < n; i++) {'id': start + i + 1}],
          };
        },
      ).then((r) {
        lastPages = pages;
        return r;
      });
    }

    test('total 2500 fetches all 25 pages, no shortfall', () async {
      final r = await run(2500);
      expect(r.items.length, 2500);
      expect(lastPages.length, 25);
      expect(r.shortfall, isFalse);
    });

    test('server runs dry early -> shortfall', () async {
      final r = await run(2500, emptyAfter: 10);
      expect(r.items.length, 1000);
      expect(r.shortfall, isTrue);
    });

    test('safety cap reached -> shortfall', () async {
      final r = await run(2500, maxPages: 5);
      expect(r.items.length, 500);
      expect(r.shortfall, isTrue);
    });
  });
}

List<int> lastPages = [];
