import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash_pkg;
import 'package:cryptography/cryptography.dart';

import 'api.dart';

/// Zero-Knowledge E2EE Vault & Ed25519 Self-Service Recovery (Flutter Android/iOS).
/// Bit-for-bit interoperable with Web SPA `packcore/static/zk_crypto.js` and backend `packcore/zk_vault.py`.
///
/// Cryptographic suite:
/// - Password KEK: PBKDF2-HMAC-SHA256 (600,000 iters, OWASP 2025) -> HKDF-SHA256 ("pp-kek-pw-v1")
/// - Recovery Key: 256-bit CSPRNG seed formatted in Crockford Base32 (52 chars, 13 groups of 4)
/// - Recovery Keys: HKDF-SHA256 -> RecKEK ("pp-kek-rk-v1") + RFC 8032 Ed25519 ("pp-ed25519-rec-v1")
/// - Container AEAD: AES-256-GCM (12-byte CSPRNG IV, 16-byte tag) with mandatory AAD context binding
class ZkCrypto {
  static const String _crockford = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const Map<String, dynamic> defaultKdfParams = {
    'alg': 'PBKDF2-SHA256',
    'iterations': 600000,
    'dkLen': 32,
  };

  static final AesGcm _aesGcm = AesGcm.with256bits();
  static final Ed25519 _ed25519 = Ed25519();
  static final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  static Uint8List randomBytes(int len) {
    final rng = Random.secure();
    return Uint8List.fromList(List<int>.generate(len, (_) => rng.nextInt(256)));
  }

  static String formatRecoveryKey(Uint8List bytes32) {
    var bits = 0;
    var val = 0;
    final sb = StringBuffer();
    for (final b in bytes32) {
      val = (val << 8) | b;
      bits += 8;
      while (bits >= 5) {
        bits -= 5;
        sb.write(_crockford[(val >> bits) & 31]);
      }
    }
    if (bits > 0) sb.write(_crockford[(val << (5 - bits)) & 31]);
    final raw = sb.toString();
    final groups = <String>[];
    for (var i = 0; i < raw.length; i += 4) {
      groups.add(raw.substring(i, min(i + 4, raw.length)));
    }
    return groups.join('-');
  }

  static Uint8List parseRecoveryKey(String input) {
    final clean = input
        .toUpperCase()
        .replaceAll(RegExp(r'[^0-9A-Z]'), '')
        .replaceAll('O', '0')
        .replaceAll(RegExp(r'[IL]'), '1');
    var bits = 0;
    var val = 0;
    final out = <int>[];
    for (var i = 0; i < clean.length; i++) {
      final idx = _crockford.indexOf(clean[i]);
      if (idx < 0) throw const FormatException('Invalid Recovery Key character.');
      val = (val << 5) | idx;
      bits += 5;
      while (bits >= 8) {
        bits -= 8;
        out.add((val >> bits) & 255);
      }
    }
    if (out.length < 32) {
      throw const FormatException('Recovery Key is incomplete (expected 256 bits).');
    }
    return Uint8List.fromList(out.sublist(0, 32));
  }

  static String canonicalJson(dynamic obj) {
    if (obj is Map) {
      final keys = obj.keys.map((k) => '$k').toList()..sort();
      final parts = keys.map((k) => '${jsonEncode(k)}:${canonicalJson(obj[k])}');
      return '{${parts.join(',')}}';
    }
    if (obj is List) {
      return '[${obj.map(canonicalJson).join(',')}]';
    }
    return jsonEncode(obj);
  }

  static String sha256Hex(String s) => hash_pkg.sha256.convert(utf8.encode(s)).toString();

  static Future<Uint8List> hkdfExpand(Uint8List ikm, String info, {Uint8List? salt}) async {
    final derived = await _hkdf.deriveKey(
      secretKey: SecretKey(ikm),
      nonce: salt ?? Uint8List(32),
      info: utf8.encode(info),
    );
    return Uint8List.fromList(await derived.extractBytes());
  }

  static Future<Uint8List> _derivePasswordKekInIsolate(
    String password,
    Uint8List salt,
    int iters,
  ) async {
    final pbkdf2 = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iters, bits: 256);
    final seedKey = await pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    final seed = Uint8List.fromList(await seedKey.extractBytes());
    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    final derived = await hkdf.deriveKey(
      secretKey: SecretKey(seed),
      nonce: salt,
      info: utf8.encode('pp-kek-pw-v1'),
    );
    return Uint8List.fromList(await derived.extractBytes());
  }

  static Future<Uint8List> derivePasswordKek(
    String password,
    Uint8List salt,
    Map<String, dynamic> kdfParams,
  ) {
    final iters = asInt(kdfParams['iterations'], 600000);
    final saltCopy = Uint8List.fromList(salt);
    return Isolate.run(() => _derivePasswordKekInIsolate(password, saltCopy, iters));
  }

  static Future<({Uint8List recKek, SimpleKeyPair edKeyPair, Uint8List edPubBytes})> deriveRecoveryKeys(
    Uint8List recoverySeed32,
  ) async {
    final recKek = await hkdfExpand(recoverySeed32, 'pp-kek-rk-v1');
    final edSeed = await hkdfExpand(recoverySeed32, 'pp-ed25519-rec-v1');
    final kp = await _ed25519.newKeyPairFromSeed(edSeed);
    final pub = await kp.extractPublicKey();
    return (recKek: recKek, edKeyPair: kp, edPubBytes: Uint8List.fromList(pub.bytes));
  }

  static Future<Map<String, dynamic>> aeadEncrypt(
    Uint8List key32,
    Uint8List plaintext,
    String aad, {
    int keyEpoch = 1,
  }) async {
    final iv = randomBytes(12);
    final box = await _aesGcm.encrypt(
      plaintext,
      secretKey: SecretKey(key32),
      nonce: iv,
      aad: utf8.encode(aad),
    );
    // Concatenate ciphertext + 16-byte GCM tag to match WebCrypto AES-GCM wire format exactly.
    final combined = Uint8List(box.cipherText.length + box.mac.bytes.length);
    combined.setAll(0, box.cipherText);
    combined.setAll(box.cipherText.length, box.mac.bytes);
    return {
      'e2ee': 1,
      'alg': 'A256GCM',
      'kid': keyEpoch,
      'iv': base64Encode(iv),
      'ct': base64Encode(combined),
    };
  }

  static Future<Uint8List> aeadDecrypt(
    Uint8List key32,
    Map<String, dynamic> envelope,
    String aad,
  ) async {
    final iv = base64Decode(asStr(envelope['iv']));
    final combined = base64Decode(asStr(envelope['ct']));
    if (combined.length < 16) throw const FormatException('Invalid AEAD ciphertext.');
    final ct = combined.sublist(0, combined.length - 16);
    final mac = Mac(combined.sublist(combined.length - 16));
    final box = SecretBox(ct, nonce: iv, mac: mac);
    final pt = await _aesGcm.decrypt(
      box,
      secretKey: SecretKey(key32),
      aad: utf8.encode(aad),
    );
    return Uint8List.fromList(pt);
  }

  static Future<String> signResetPayload({
    required SimpleKeyPair edKeyPair,
    required String username,
    required String nonce,
    required int keyEpoch,
    required String newPassword,
    required Map<String, dynamic> newWrappedVmkPw,
  }) async {
    final msg = 'PP-RESET-v1|${username.trim().toLowerCase()}|${nonce.trim()}|$keyEpoch'
        '|${sha256Hex(newPassword)}|${sha256Hex(canonicalJson(newWrappedVmkPw))}';
    final sig = await _ed25519.sign(utf8.encode(msg), keyPair: edKeyPair);
    return base64Encode(sig.bytes);
  }
}

/// Manages active in-memory Vault Master Key (VMK) and zero-knowledge API ceremonies.
class ZkVaultSession {
  ZkVaultSession._();
  static final ZkVaultSession instance = ZkVaultSession._();

  Uint8List? _vmk;
  int _keyEpoch = 1;
  String _username = '';

  bool get isUnlocked => _vmk != null;

  /// Server-side enrolment state for this session: null = unknown (not checked or check failed).
  bool? enrolled;

  /// Asks the server whether the account is enrolled; null on any failure. Cached until [lock].
  Future<bool?> refreshEnrolled(Api api, {bool force = false}) async {
    if (enrolled != null && !force) return enrolled;
    try {
      final r = asMap(await api.get('/api/auth/zk/status'));
      enrolled = asBool(r['enrolled']);
    } catch (_) {
      enrolled = null;
    }
    return enrolled;
  }
  int get keyEpoch => _keyEpoch;

  /// Raised by [lock]: a key worked out for an earlier sign-in is not kept once that student left.
  int _signIn = 0;

  bool _keep(int signIn, Uint8List vmk, int epoch, String uname) {
    if (signIn != _signIn) {
      vmk.fillRange(0, vmk.length, 0);
      return false;
    }
    _vmk = vmk;
    _keyEpoch = epoch;
    _username = uname;
    return true;
  }

  void lock() {
    _signIn++;
    if (_vmk != null) {
      _vmk!.fillRange(0, _vmk!.length, 0);
      _vmk = null;
    }
    _username = '';
    _keyEpoch = 1;
    enrolled = null;
  }

  /// Enrolls the signed-in student in Zero-Knowledge E2EE & generates a 256-bit Recovery Kit.
  /// The Recovery Kit is returned ONCE and NEVER leaves the device.
  Future<({String recoveryKey, Map<String, dynamic> vault})> enrollNewVault({
    required Api api,
    required String username,
    required String currentPassword,
  }) async {
    final uname = username.trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase(); // as the server reads it
    final signIn = _signIn;
    if (uname.isEmpty) throw ApiException(400, 'Could not tell which account you are signed in as.');
    // An enrolled account must keep its existing VMK: every container is encrypted under keys derived
    // from it. A fresh VMK would make saved data permanently unreadable (mirrors web enrollNewVault).
    // If the status check fails we do NOT know whether the account is enrolled, so abort.
    final Map<String, dynamic> st;
    try {
      st = asMap(await api.get('/api/auth/zk/status'));
    } on ApiException catch (e) {
      if (e.status == 401) rethrow;
      throw ApiException(e.status, 'Could not check your recovery key status. Try again.', offline: e.offline);
    }
    Uint8List vmk;
    if (asBool(st['enrolled'])) {
      final v = asMap(st['vault']);
      try {
        final salt = base64Decode(asStr(v['kdf_salt_b64']));
        if (salt.length != 16 || v['wrapped_vmk_pw'] is! Map) throw const FormatException('bad vault');
        final curKek = await ZkCrypto.derivePasswordKek(currentPassword, salt, asMap(v['kdf_params']));
        vmk = await ZkCrypto.aeadDecrypt(curKek, asMap(v['wrapped_vmk_pw']), 'pp-vmk-pw-v1|$uname');
      } catch (_) {
        throw ApiException(400, 'Current password is incorrect.');
      }
    } else {
      vmk = ZkCrypto.randomBytes(32);
    }
    final recSeed = ZkCrypto.randomBytes(32);
    final salt = ZkCrypto.randomBytes(16);
    final kekPw = await ZkCrypto.derivePasswordKek(currentPassword, salt, ZkCrypto.defaultKdfParams);
    final rec = await ZkCrypto.deriveRecoveryKeys(recSeed);
    final wrappedPw = await ZkCrypto.aeadEncrypt(kekPw, vmk, 'pp-vmk-pw-v1|$uname', keyEpoch: 1);
    final wrappedRk = await ZkCrypto.aeadEncrypt(rec.recKek, vmk, 'pp-vmk-rk-v1|$uname', keyEpoch: 1);

    final res = asMap(await api.post('/api/auth/zk/setup', {
      'current_password': currentPassword,
      'kdf_salt_b64': base64Encode(salt),
      'kdf_params': ZkCrypto.defaultKdfParams,
      'recovery_pub_b64': base64Encode(rec.edPubBytes),
      'wrapped_vmk_pw': wrappedPw,
      'wrapped_vmk_rk': wrappedRk,
      'e2ee_enabled': true,
    }));
    final vault = asMap(res['vault']);
    if (_keep(signIn, vmk, asInt(vault['key_epoch'], 1), uname)) enrolled = true;
    return (recoveryKey: ZkCrypto.formatRecoveryKey(recSeed), vault: vault);
  }

  /// Unlocks an enrolled user's Vault Master Key in RAM after password sign-in.
  Future<bool> unlockWithPassword({
    required Api api,
    required String username,
    required String password,
  }) async {
    final uname = username.trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase(); // as the server reads it
    final signIn = _signIn;
    final res = asMap(await api.get('/api/auth/zk/status'));
    if (!asBool(res['enrolled'])) {
      if (signIn == _signIn) lock();
      return false;
    }
    final v = asMap(res['vault']);
    final salt = base64Decode(asStr(v['kdf_salt_b64']));
    final kekPw = await ZkCrypto.derivePasswordKek(password, salt, asMap(v['kdf_params']));
    final vmk = await ZkCrypto.aeadDecrypt(kekPw, asMap(v['wrapped_vmk_pw']), 'pp-vmk-pw-v1|$uname');
    return _keep(signIn, vmk, asInt(v['key_epoch'], 1), uname);
  }

  /// Re-wraps the enrolled Vault Master Key under [newPassword] for `POST /api/auth/password`.
  Future<Map<String, dynamic>?> preparePasswordRewrap({
    required Api api,
    required String username,
    required String currentPassword,
    required String newPassword,
  }) async {
    final uname = username.trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase(); // as the server reads it
    final signIn = _signIn;
    final res = asMap(await api.get('/api/auth/zk/status'));
    if (!asBool(res['enrolled'])) return null;
    final v = asMap(res['vault']);
    // Always unwrap with the OLD password (never trust a cached key): proves it opens the vault.
    final Uint8List vmk;
    try {
      final salt = base64Decode(asStr(v['kdf_salt_b64']));
      final curKek = await ZkCrypto.derivePasswordKek(currentPassword, salt, asMap(v['kdf_params']));
      vmk = await ZkCrypto.aeadDecrypt(curKek, asMap(v['wrapped_vmk_pw']), 'pp-vmk-pw-v1|$uname');
    } catch (_) {
      throw ApiException(400, 'Current password is incorrect.');
    }
    final newSalt = ZkCrypto.randomBytes(16);
    final newKek = await ZkCrypto.derivePasswordKek(newPassword, newSalt, ZkCrypto.defaultKdfParams);
    final epoch = asInt(v['key_epoch'], 1);
    final newWrappedPw = await ZkCrypto.aeadEncrypt(newKek, vmk, 'pp-vmk-pw-v1|$uname', keyEpoch: epoch);
    _keep(signIn, vmk, epoch, uname);
    return {
      'kdf_salt_b64': base64Encode(newSalt),
      'kdf_params': ZkCrypto.defaultKdfParams,
      'wrapped_vmk_pw': newWrappedPw,
    };
  }

  /// Zero-PII, cryptographically verified self-service password reset using the 256-bit Recovery Kit.
  Future<Map<String, dynamic>> resetPasswordWithRecoveryKey({
    required Api api,
    required String username,
    required String recoveryKey,
    required String newPassword,
  }) async {
    final uname = username.trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase(); // as the server reads it
    final signIn = _signIn;
    final recSeed = ZkCrypto.parseRecoveryKey(recoveryKey);
    final ch = asMap(await api.post('/api/auth/recovery/challenge', {'username': uname}));
    final nonce = asStr(ch['nonce']);
    final epoch = asInt(ch['key_epoch'], 1);
    final rec = await ZkCrypto.deriveRecoveryKeys(recSeed);

    Uint8List vmk;
    try {
      vmk = await ZkCrypto.aeadDecrypt(rec.recKek, asMap(ch['wrapped_vmk_rk']), 'pp-vmk-rk-v1|$uname');
    } catch (_) {
      throw ApiException(400, 'Recovery Key does not match this account.');
    }

    final newSalt = ZkCrypto.randomBytes(16);
    final newKekPw = await ZkCrypto.derivePasswordKek(newPassword, newSalt, ZkCrypto.defaultKdfParams);
    final newWrappedPw = await ZkCrypto.aeadEncrypt(newKekPw, vmk, 'pp-vmk-pw-v1|$uname', keyEpoch: epoch + 1);
    final sigB64 = await ZkCrypto.signResetPayload(
      edKeyPair: rec.edKeyPair,
      username: uname,
      nonce: nonce,
      keyEpoch: epoch,
      newPassword: newPassword,
      newWrappedVmkPw: newWrappedPw,
    );

    final done = asMap(await api.post('/api/auth/recovery/complete', {
      'username': uname,
      'nonce': nonce,
      'key_epoch': epoch,
      'new_password': newPassword,
      'new_kdf_salt_b64': base64Encode(newSalt),
      'new_kdf_params': ZkCrypto.defaultKdfParams,
      'new_wrapped_vmk_pw': newWrappedPw,
      'sig_b64': sigB64,
    }));
    _keep(signIn, vmk, asInt(done['key_epoch'], epoch + 1), uname);
    return done;
  }

  /// Encrypts and uploads a Tier A personal container with integer CAS version check.
  Future<Map<String, dynamic>> putEncryptedContainer({
    required Api api,
    required String namespace,
    required String containerKey,
    required Map<String, dynamic> payload,
    int? expectedVersion,
  }) async {
    final vmk = _vmk;
    if (vmk == null) throw ApiException(403, 'Zero-Knowledge Vault is locked.');
    final dek = await ZkCrypto.hkdfExpand(vmk, 'pp-container-v1|$_username|$namespace|$containerKey');
    final aad = 'pp-e2ee-v1|$_username|$namespace|$containerKey|$_keyEpoch';
    final env = await ZkCrypto.aeadEncrypt(
      dek,
      Uint8List.fromList(utf8.encode(jsonEncode(payload))),
      aad,
      keyEpoch: _keyEpoch,
    );
    return asMap(await api.put(
      '/api/zk/container/${Uri.encodeComponent(namespace)}/${Uri.encodeComponent(containerKey)}',
      {
        'envelope': env,
        'key_epoch': _keyEpoch,
        if (expectedVersion != null) 'expected_version': expectedVersion,
      },
    ));
  }

  /// Downloads and decrypts a Tier A personal container locally (verifying AAD authenticity).
  Future<({bool exists, int version, Map<String, dynamic>? data})> getEncryptedContainer({
    required Api api,
    required String namespace,
    required String containerKey,
  }) async {
    final vmk = _vmk;
    if (vmk == null) throw ApiException(403, 'Zero-Knowledge Vault is locked.');
    final res = asMap(await api.get(
      '/api/zk/container/${Uri.encodeComponent(namespace)}/${Uri.encodeComponent(containerKey)}',
    ));
    if (!asBool(res['exists']) || res['envelope'] == null) {
      return (exists: false, version: 0, data: null);
    }
    final dek = await ZkCrypto.hkdfExpand(vmk, 'pp-container-v1|$_username|$namespace|$containerKey');
    final epoch = asInt(res['key_epoch'], _keyEpoch);
    final aad = 'pp-e2ee-v1|$_username|$namespace|$containerKey|$epoch';
    final pt = await ZkCrypto.aeadDecrypt(dek, asMap(res['envelope']), aad);
    final decoded = asMap(jsonDecode(utf8.decode(pt)));
    return (exists: true, version: asInt(res['version']), data: decoded);
  }
}
