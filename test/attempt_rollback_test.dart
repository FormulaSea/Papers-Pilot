import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Regression (2026-12-11): the attempt was written to the offline vault and the local analytics log
/// before the POST; when the server rejected it, only the in-memory status was rolled back.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  final store = OfflineStore.instance;
  var scope = 100; // fresh user scope per test so the store's in-memory caches never leak between tests

  Map<String, dynamic> vaultQ() => {
        'db_id': 5,
        'mastery_status': 'unseen',
        'error_tags': <String>[],
        'attempts_count': 2,
        'wrong_count': 1,
      };

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('pp_attempt_');
    store
      ..configureTestDirectories(tmp)
      ..setUserScope(scope++);
    await store.writeVaultQuestions([vaultQ()]);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  /// Mirrors what QuestionCard._attempt does before the POST.
  Future<String?> optimisticWrite() async {
    await store.updateOfflineQuestion(5, {
      'mastery_status': 'wrong',
      'error_tags': <String>[],
      'attempts_count': 3,
      'wrong_count': 2,
    });
    return store.recordLocalAttempt(qid: 5, subject: 'Math', topic: 'Vectors', status: 'wrong', marksAwarded: 0, maxMarks: 4);
  }

  final prev = {'mastery_status': 'unseen', 'error_tags': <String>[], 'attempts_count': 2, 'wrong_count': 1};

  test('definitive rejection removes the attempt log entry and restores the vault question', () async {
    final at = await optimisticWrite();
    expect(at, isNotNull);
    expect(await store.readLocalAttempts(), hasLength(1));

    await store.rollbackLocalAttempt(qid: 5, attemptAt: at, previousVaultFields: prev);

    expect(await store.readLocalAttempts(), isEmpty);
    final q = (await store.readVaultQuestions()).single;
    expect(q['mastery_status'], 'unseen');
    expect(q['attempts_count'], 2);
    expect(q['wrong_count'], 1);
  });

  test('rollback removes only the rejected attempt, not earlier ones', () async {
    await store.recordLocalAttempt(qid: 5, subject: 'Math', topic: 'T', status: 'correct');
    final at = await optimisticWrite();
    await store.rollbackLocalAttempt(qid: 5, attemptAt: at, previousVaultFields: prev);
    final left = await store.readLocalAttempts();
    expect(left, hasLength(1));
    expect(left.single['status'], 'correct');
  });

  test('rollback of an older attempt does not clobber a newer attempt on the same question', () async {
    final first = await optimisticWrite();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    // Second attempt on the same question lands before the first rejection arrives.
    await store.updateOfflineQuestion(5, {'mastery_status': 'correct', 'attempts_count': 4});
    final second = await store.recordLocalAttempt(qid: 5, subject: 'Math', topic: 'Vectors', status: 'correct');
    expect(second, isNot(first));

    await store.rollbackLocalAttempt(qid: 5, attemptAt: first, previousVaultFields: prev);

    final log = await store.readLocalAttempts();
    expect(log, hasLength(1));
    expect(log.single['at'], second);
    final q = (await store.readVaultQuestions()).single;
    expect(q['mastery_status'], 'correct');
    expect(q['attempts_count'], 4);
  });

  test('without a rollback (offline / queued) the attempt and vault changes stay recorded', () async {
    await optimisticWrite();
    expect(await store.readLocalAttempts(), hasLength(1));
    expect((await store.readVaultQuestions()).single['attempts_count'], 3);
  });

  test('which errors count as a definitive rejection', () {
    expect(ApiException(400, 'bad').isDefinitiveRejection, isTrue);
    expect(ApiException(403, 'no').isDefinitiveRejection, isTrue);
    expect(ApiException(404, 'gone').isDefinitiveRejection, isTrue);
    expect(ApiException(422, 'invalid').isDefinitiveRejection, isTrue);
    expect(ApiException(0, 'offline', offline: true).isDefinitiveRejection, isFalse);
    expect(ApiException(401, 'session expired').isDefinitiveRejection, isFalse);
    expect(ApiException(408, 'timeout').isDefinitiveRejection, isFalse);
    expect(ApiException(429, 'slow down').isDefinitiveRejection, isFalse);
    expect(ApiException(503, 'down').isDefinitiveRejection, isFalse);
    expect(ApiException(404, 'x', offline: true).isDefinitiveRejection, isFalse);
  });
}
