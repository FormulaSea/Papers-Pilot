import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/zk_crypto.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Regression tests for the final hardening pass (R-01, R-02, R-15, R-19, R-20).
/// The crypto is the real implementation; only the HTTP layer is mocked.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const json = {'content-type': 'application/json'};
  late Api api;

  /// Minimal in-memory stand-in for the vault endpoints of the server.
  late Map<String, dynamic>? vault;
  late Map<String, dynamic>? container;
  late List<String> calls;
  late bool statusFails;

  http.Response jsonRes(Object body, [int code = 200]) =>
      http.Response(jsonEncode(body), code, headers: json);

  Future<http.Response> zkServer(http.Request req) async {
    calls.add('${req.method} ${req.url.path}');
    final path = req.url.path;
    if (path == '/api/auth/zk/status') {
      if (statusFails) return jsonRes({'detail': 'boom'}, 500);
      return jsonRes({'enrolled': vault != null, 'vault': vault});
    }
    if (path == '/api/auth/zk/setup') {
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      vault = {
        'kdf_salt_b64': b['kdf_salt_b64'],
        'kdf_params': b['kdf_params'],
        'recovery_pub_b64': b['recovery_pub_b64'],
        'wrapped_vmk_pw': b['wrapped_vmk_pw'],
        'wrapped_vmk_rk': b['wrapped_vmk_rk'],
        'key_epoch': 1,
      };
      return jsonRes({'vault': vault});
    }
    if (path.startsWith('/api/zk/container/')) {
      if (req.method == 'PUT') {
        container = (jsonDecode(req.body) as Map<String, dynamic>);
        return jsonRes({'ok': true, 'version': 1});
      }
      if (container == null) return jsonRes({'exists': false});
      return jsonRes({'exists': true, 'version': 1, 'key_epoch': 1, 'envelope': container!['envelope']});
    }
    return jsonRes({'ok': true});
  }

  setUp(() async {
    api = Api.instance;
    SharedPreferences.setMockInitialValues({});
    vault = null;
    container = null;
    calls = [];
    statusFails = false;
    api
      ..baseUrl = 'http://pp.test'
      ..onUnauthorized = null
      ..testClient = MockClient(zkServer);
    await api.clearSession();
    ZkVaultSession.instance.lock();
  });

  group('R-01 enrolment reuses the existing vault key', () {
    test('re-enrolling keeps old containers decryptable and rotates the recovery key', () async {
      final s = ZkVaultSession.instance;
      final first = await s.enrollNewVault(api: api, username: 'Ann', currentPassword: 'password-one');
      await s.putEncryptedContainer(
          api: api, namespace: 'qnote', containerKey: 'Q1', payload: {'text': 'secret'});
      final firstRk = vault!['wrapped_vmk_rk'];

      // Cold start: RAM key is gone, the settings screen offers "Set up" and the student taps it.
      s.lock();
      final second = await s.enrollNewVault(api: api, username: 'Ann', currentPassword: 'password-one');
      expect(second.recoveryKey, isNot(first.recoveryKey));
      expect(vault!['wrapped_vmk_rk'], isNot(firstRk));

      final got = await s.getEncryptedContainer(api: api, namespace: 'qnote', containerKey: 'Q1');
      expect(got.exists, isTrue);
      expect(got.data!['text'], 'secret');

      // The NEW recovery key opens the same vault key, the old one no longer does.
      final rec = await ZkCrypto.deriveRecoveryKeys(ZkCrypto.parseRecoveryKey(second.recoveryKey));
      final vmkViaRk =
          await ZkCrypto.aeadDecrypt(rec.recKek, vault!['wrapped_vmk_rk'] as Map<String, dynamic>, 'pp-vmk-rk-v1|ann');
      final dek = await ZkCrypto.hkdfExpand(vmkViaRk, 'pp-container-v1|ann|qnote|Q1');
      final pt = await ZkCrypto.aeadDecrypt(dek, container!['envelope'] as Map<String, dynamic>, 'pp-e2ee-v1|ann|qnote|Q1|1');
      expect(utf8.decode(pt), contains('secret'));
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('status failure aborts enrolment and sends NO setup request', () async {
      final s = ZkVaultSession.instance;
      await s.enrollNewVault(api: api, username: 'ann', currentPassword: 'password-one');
      final before = Map<String, dynamic>.from(vault!);
      calls.clear();
      s.lock();
      statusFails = true;
      await expectLater(
        s.enrollNewVault(api: api, username: 'ann', currentPassword: 'password-one'),
        throwsA(isA<ApiException>()),
      );
      expect(calls.where((c) => c.contains('/zk/setup')), isEmpty);
      expect(vault, before);
      expect(s.isUnlocked, isFalse);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('wrong password on an enrolled account throws and does not overwrite the vault', () async {
      final s = ZkVaultSession.instance;
      await s.enrollNewVault(api: api, username: 'ann', currentPassword: 'password-one');
      final before = jsonEncode(vault);
      calls.clear();
      await expectLater(
        s.enrollNewVault(api: api, username: 'ann', currentPassword: 'wrong-password'),
        throwsA(isA<ApiException>()),
      );
      expect(calls.where((c) => c.contains('/zk/setup')), isEmpty);
      expect(jsonEncode(vault), before);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('R-02 password change re-wraps the vault key', () {
    test('rewrap opens with the NEW password and yields the same vault key', () async {
      final s = ZkVaultSession.instance;
      await s.enrollNewVault(api: api, username: 'ann', currentPassword: 'old-password');
      await s.putEncryptedContainer(api: api, namespace: 'qnote', containerKey: 'Q1', payload: {'t': 1});
      s.lock(); // cold start: nothing cached, must unlock with the OLD password itself

      final rw = await s.preparePasswordRewrap(
          api: api, username: 'ann', currentPassword: 'old-password', newPassword: 'new-password');
      expect(rw, isNotNull);
      expect(base64Decode(rw!['kdf_salt_b64'] as String).length, 16);
      expect(rw['kdf_params'], ZkCrypto.defaultKdfParams);

      // Server applies the rewrap: afterwards the new password unlocks the vault and old data decrypts.
      vault = {...vault!, ...rw};
      s.lock();
      expect(await s.unlockWithPassword(api: api, username: 'ann', password: 'new-password'), isTrue);
      final got = await s.getEncryptedContainer(api: api, namespace: 'qnote', containerKey: 'Q1');
      expect(got.data!['t'], 1);
      s.lock();
      await expectLater(
          s.unlockWithPassword(api: api, username: 'ann', password: 'old-password'), throwsA(anything));
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('errors are surfaced, not swallowed: wrong old password, status failure, server 409', () async {
      final s = ZkVaultSession.instance;
      await s.enrollNewVault(api: api, username: 'ann', currentPassword: 'old-password');
      s.lock();
      await expectLater(
        s.preparePasswordRewrap(api: api, username: 'ann', currentPassword: 'nope-nope', newPassword: 'new-password'),
        throwsA(isA<ApiException>()),
      );
      statusFails = true;
      await expectLater(
        s.preparePasswordRewrap(api: api, username: 'ann', currentPassword: 'old-password', newPassword: 'new-password'),
        throwsA(isA<ApiException>()),
      );
      statusFails = false;

      api.testClient = MockClient((req) async => jsonRes({'detail': 'zk_rewrap required'}, 409));
      await expectLater(
        api.post('/api/auth/password', {'current_password': 'a', 'new_password': 'b'}),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 409)),
      );
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('non-enrolled account: no rewrap needed', () async {
      final rw = await ZkVaultSession.instance
          .preparePasswordRewrap(api: api, username: 'ann', currentPassword: 'x', newPassword: 'y');
      expect(rw, isNull);
    });
  });

  group('R-15 account switch after a session end still purges', () {
    late Directory tmp;
    tearDown(() async {
      // Work the last sign-in started in the background ends here, not in the next test's folder.
      await pumpEventQueue(times: 200);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      OfflineStore.instance.setUserScope(null);
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('A cached -> /me unauthenticated -> B signs in: A data purged', () async {
      tmp = await Directory.systemTemp.createTemp('pp_r15_');
      OfflineStore.instance.configureTestDirectories(tmp);
      var meAuthenticated = true;
      var loginAs = 11;
      api.testClient = MockClient((req) async {
        final p = req.url.path;
        if (p == '/api/auth/login') {
          return jsonRes({'user': {'id': loginAs, 'username': 'user$loginAs', 'display_name': 'U'}});
        }
        if (p == '/api/auth/me') {
          return meAuthenticated
              ? jsonRes({'authenticated': true, 'user': {'id': 11, 'username': 'user11', 'display_name': 'U'}})
              : jsonRes({'authenticated': false});
        }
        if (p == '/api/auth/zk/status') return jsonRes({'enrolled': false});
        return jsonRes({'ok': true});
      });
      final s = AppState();
      await s.signIn('login', {'username': 'user11', 'password': 'pw-pw-pw-pw'});
      expect(s.user!.id, 11);

      // Student A's local state.
      final p = await SharedPreferences.getInstance();
      await p.setString('pp_pack_items', '[{"id":1}]');
      await p.setString('pp_last_note', '{"id":5}');
      await p.setString('pp_dismissed_ann', '[3]');
      await OfflineStore.instance.enqueueWrite(method: 'PUT', path: '/api/pack/draft', body: {'ids': [1]});
      expect(await OfflineStore.instance.readOutbox(), isNotEmpty);

      // Session expires: /me answers 200 {authenticated:false}, which used to forget who was signed in.
      meAuthenticated = false;
      await s.refreshMe();
      expect(s.auth, AuthStatus.signedOut);
      expect(p.getString('pp_cached_user'), isNull);
      expect(p.getString('pp_pack_items'), isNotNull, reason: 'not purged yet, only on next sign-in');

      // Student B signs in on the same device.
      loginAs = 22;
      await s.signIn('login', {'username': 'user22', 'password': 'pw-pw-pw-pw'});
      expect(s.user!.id, 22);
      expect(p.getString('pp_pack_items'), isNull);
      expect(p.getString('pp_last_note'), isNull);
      expect(p.getString('pp_dismissed_ann'), isNull);
      expect(ZkVaultSession.instance.isUnlocked, isFalse);
      expect(await OfflineStore.instance.readOutbox(), isEmpty);
      expect(s.packItems, isEmpty);
    });

    test('upgrade gap: no markers left, owner found from on-disk scope', () async {
      tmp = await Directory.systemTemp.createTemp('pp_r15c_');
      OfflineStore.instance.configureTestDirectories(tmp);
      var loginAs = 11;
      api.testClient = MockClient((req) async {
        if (req.url.path == '/api/auth/login') {
          return jsonRes({'user': {'id': loginAs, 'username': 'user$loginAs', 'display_name': 'U'}});
        }
        return jsonRes({'enrolled': false});
      });
      final s = AppState();
      await s.signIn('login', {'username': 'user11'});
      await OfflineStore.instance.enqueueWrite(method: 'PUT', path: '/api/pack/draft', body: {'ids': [1]});
      final p = await SharedPreferences.getInstance();
      await p.setString('pp_pack_items', '[{"id":1}]');
      await p.setString('pp_last_note', '{"id":5}');
      // State of a device hit by the old bug: both markers gone.
      await p.remove('pp_cached_user');
      await p.remove('pp_last_user_id');
      expect(await OfflineStore.instance.diskOwnerIds(), {11});

      loginAs = 22;
      await s.signIn('login', {'username': 'user22'});
      expect(p.getString('pp_pack_items'), isNull);
      expect(p.getString('pp_last_note'), isNull);
      expect(await OfflineStore.instance.readOutbox(), isEmpty);
      // Only what the other student never got to send stays, under that student's own account.
      final left = [for (final f in tmp.listSync(recursive: true)) if (f.path.contains('u_11')) f.path];
      expect(left, [endsWith('pp_outbox/u_11.json')]);
      expect(await OfflineStore.instance.readOutbox(scope: 'u_11'), hasLength(1));
    });

    test('upgrade gap: same owner on disk is kept; unknown owner still clears UI prefs', () async {
      tmp = await Directory.systemTemp.createTemp('pp_r15d_');
      OfflineStore.instance.configureTestDirectories(tmp);
      api.testClient = MockClient((req) async => req.url.path == '/api/auth/login'
          ? jsonRes({'user': {'id': 11, 'username': 'user11', 'display_name': 'U'}})
          : jsonRes({'enrolled': false}));
      final s = AppState();
      final p = await SharedPreferences.getInstance();
      // Unknown owner, nothing on disk: low-risk prefs go.
      await p.setString('pp_pack_items', '[{"id":1}]');
      await s.signIn('login', {'username': 'user11'});
      expect(p.getString('pp_pack_items'), isNull);
      // Owner on disk is the same student: nothing is purged.
      await OfflineStore.instance.enqueueWrite(method: 'PUT', path: '/api/pack/draft', body: {'ids': [1]});
      await p.setString('pp_pack_items', '[{"id":2}]');
      await p.remove('pp_last_user_id');
      await s.signIn('login', {'username': 'user11'});
      expect(p.getString('pp_pack_items'), isNotNull);
      expect(await OfflineStore.instance.readOutbox(), isNotEmpty);
    });

    test('same student signing in again keeps local data', () async {
      tmp = await Directory.systemTemp.createTemp('pp_r15b_');
      OfflineStore.instance.configureTestDirectories(tmp);
      api.testClient = MockClient((req) async {
        if (req.url.path == '/api/auth/login') {
          return jsonRes({'user': {'id': 11, 'username': 'user11', 'display_name': 'U'}});
        }
        if (req.url.path == '/api/auth/me') return jsonRes({'authenticated': false});
        return jsonRes({'enrolled': false});
      });
      final s = AppState();
      await s.signIn('login', {'username': 'user11'});
      final p = await SharedPreferences.getInstance();
      await p.setString('pp_pack_items', '[{"id":1}]');
      await s.refreshMe();
      await s.signIn('login', {'username': 'user11'});
      expect(p.getString('pp_pack_items'), isNotNull);
    });
  });

  group('R-01 UI state', () {
    test('refreshEnrolled reflects server, caches, and is null on failure', () async {
      final z = ZkVaultSession.instance;
      expect(await z.refreshEnrolled(api), isFalse);
      vault = {'x': 1};
      expect(await z.refreshEnrolled(api), isFalse, reason: 'cached for the session');
      expect(await z.refreshEnrolled(api, force: true), isTrue);
      z.lock();
      expect(z.enrolled, isNull);
      statusFails = true;
      expect(await z.refreshEnrolled(api), isNull);
    });
  });

  group('R-19 401 from external storage does not sign the student out', () {
    test('redirect to another host returning 401 -> error, no sign-out', () async {
      var signedOut = 0;
      api.onUnauthorized = () => signedOut++;
      final hosts = <String>[];
      api.testClient = MockClient((req) async {
        hosts.add(req.url.host);
        if (req.url.host == 'pp.test') {
          return http.Response('', 302, headers: {'location': 'https://files.example.com/x.pdf?sig=old'});
        }
        return http.Response('expired', 401);
      });
      await expectLater(
        api.bytes('/api/notes/1/pdf'),
        throwsA(isA<ApiException>().having((e) => e.message.toLowerCase(), 'message', contains('expired'))),
      );
      expect(hosts, contains('files.example.com'));
      expect(signedOut, 0);
    });

    test('same-origin 401 still signs out', () async {
      var signedOut = 0;
      api.onUnauthorized = () => signedOut++;
      api.testClient = MockClient((req) async => http.Response('', 401));
      await expectLater(api.bytes('/api/notes/1/pdf'),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)));
      expect(signedOut, 1);
    });

    test('same-origin redirect chain ending in 401 still signs out', () async {
      var signedOut = 0;
      api.onUnauthorized = () => signedOut++;
      api.testClient = MockClient((req) async {
        if (req.url.path == '/api/notes/1/pdf') return http.Response('', 302, headers: {'location': '/files/1.pdf'});
        return http.Response('', 401);
      });
      await expectLater(api.bytes('/api/notes/1/pdf'), throwsA(isA<ApiException>()));
      expect(signedOut, 1);
    });
  });

  group('R-20 stale responses cannot restore a cleared session', () {
    test('_send: Set-Cookie arriving after clearSession is dropped', () async {
      final gate = Completer<void>();
      api.testClient = MockClient((req) async {
        await gate.future;
        return http.Response(jsonEncode({'ok': true}), 200,
            headers: {...json, 'set-cookie': 'pp_session=stale; Path=/; HttpOnly'});
      });
      final pending = api.get('/api/anything');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await api.clearSession();
      gate.complete();
      await pending;
      expect(api.hasSession, isFalse);
    });

    test('_send: a response from the current epoch still stores its cookie', () async {
      api.testClient = MockClient((req) async => http.Response(jsonEncode({'ok': true}), 200,
          headers: {...json, 'set-cookie': 'pp_session=fresh; Path=/; HttpOnly'}));
      await api.get('/api/anything');
      expect(api.hasSession, isTrue);
    });

    test('downloadNotePdf: Set-Cookie arriving after clearSession is dropped', () async {
      final gate = Completer<void>();
      final pdf = Uint8List.fromList(utf8.encode('%PDF-1.4\n1 0 obj<<>>endobj\n%%EOF\n'));
      api.testClient = MockClient((req) async {
        await gate.future;
        return http.Response.bytes(pdf, 200,
            headers: {'content-type': 'application/pdf', 'set-cookie': 'pp_session=stale; Path=/'});
      });
      final pending = api.downloadNotePdf(1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await api.clearSession();
      gate.complete();
      expect(await pending, pdf);
      expect(api.hasSession, isFalse);
    });
  });
}
