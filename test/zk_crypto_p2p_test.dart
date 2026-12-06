import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/zk_crypto.dart';

void main() {
  group('Zero-Knowledge E2EE & Ed25519 Recovery Cryptographic Parity', () {
    test('256-bit Crockford Base32 Recovery Kit roundtrips and tolerates O/I/L typos', () {
      final seed = ZkCrypto.randomBytes(32);
      final formatted = ZkCrypto.formatRecoveryKey(seed);
      expect(formatted.split('-').length, 13);

      final parsed = ZkCrypto.parseRecoveryKey(formatted);
      expect(parsed, seed);

      // Crockford normalization: lowercase, stripped hyphens, O->0, I/L->1
      final messy = formatted.toLowerCase().replaceAll('-', ' ').replaceAll('0', 'o').replaceAll('1', 'l');
      expect(ZkCrypto.parseRecoveryKey(messy), seed);
    });

    test('AES-256-GCM AEAD encrypts/decrypts cleanly and rejects AAD tampering', () async {
      final key = ZkCrypto.randomBytes(32);
      final pt = Uint8List.fromList(utf8.encode('{"note":"IB Chemistry HL secret notes"}'));
      const aad = 'pp-e2ee-v1|mustafa|qnote|CHEM-Q4|1';

      final env = await ZkCrypto.aeadEncrypt(key, pt, aad, keyEpoch: 1);
      expect(env['e2ee'], 1);
      expect(env['alg'], 'A256GCM');
      expect((env['ct'] as String).contains('Chemistry'), isFalse);

      final dec = await ZkCrypto.aeadDecrypt(key, env, aad);
      expect(utf8.decode(dec), '{"note":"IB Chemistry HL secret notes"}');

      // Swapping record ID in AAD must fail authentication tag verification
      await expectLater(
        ZkCrypto.aeadDecrypt(key, env, 'pp-e2ee-v1|mustafa|qnote|CHEM-Q999|1'),
        throwsA(anything),
      );
    });

    test('Deterministic Ed25519 Recovery Keypair + canonical reset payload signing', () async {
      final recSeed = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
      final r1 = await ZkCrypto.deriveRecoveryKeys(recSeed);
      final r2 = await ZkCrypto.deriveRecoveryKeys(recSeed);
      expect(r1.edPubBytes.length, 32);
      expect(r1.edPubBytes, r2.edPubBytes);
      expect(r1.recKek, r2.recKek);

      final sig = await ZkCrypto.signResetPayload(
        edKeyPair: r1.edKeyPair,
        username: 'Mustafa',
        nonce: 'test-nonce-123',
        keyEpoch: 1,
        newPassword: 'NewStrongPassphrase2026!',
        newWrappedVmkPw: {'e2ee': 1, 'alg': 'A256GCM', 'kid': 2, 'iv': 'AAAA', 'ct': 'BBBB'},
      );
      expect(base64Decode(sig).length, 64);
    });
  });
}
