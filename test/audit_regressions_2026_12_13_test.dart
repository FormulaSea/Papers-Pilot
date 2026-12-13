import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/screens/flashcards_screen.dart';
import 'package:paperpilot/screens/note_reader.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/widgets/ink.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('InkDoc undo and redo remove restored IDs from deletedIds and clear clearRequested', () {
    final doc = InkDoc(objects: [
      {'id': 's1', 'type': 'pen', 'points': [[0.1, 0.1], [0.2, 0.2]]},
      {'id': 's2', 'type': 'pen', 'points': [[0.3, 0.3], [0.4, 0.4]]},
    ]);

    doc.select('s1');
    doc.deleteSelected();
    expect(doc.deletedIds, contains('s1'));
    expect(doc.objects.map((o) => o['id']), ['s2']);

    doc.undo();
    expect(doc.objects.map((o) => o['id']), ['s1', 's2']);
    expect(doc.deletedIds, isNot(contains('s1')));

    doc.redo();
    expect(doc.objects.map((o) => o['id']), ['s2']);
    expect(doc.deletedIds, contains('s1'));

    doc.clearSurface(null);
    expect(doc.clearRequested, isTrue);
    expect(doc.objects, isEmpty);
    doc.undo();
    expect(doc.objects.map((o) => o['id']), ['s2']);
    expect(doc.clearRequested, isFalse);
    expect(doc.deletedIds, isNot(contains('s2')));
  });

  test('AppState.refreshMe drops stale response if session cleared mid-flight', () async {
    SharedPreferences.setMockInitialValues({});
    final tmp = await Directory.systemTemp.createTemp('pp_audit_reg_');
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
    OfflineStore.instance.configureTestDirectories(tmp);

    final gate = Completer<void>();
    Api.instance.baseUrl = 'https://example.test';
    Api.instance.testClient = MockClient((req) async {
      if (req.url.path == '/api/auth/me') {
        await gate.future;
        return http.Response(
          jsonEncode({
            'authenticated': true,
            'user': {'id': 42, 'username': 'alice', 'display_name': 'Alice'},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 200, headers: {'content-type': 'application/json'});
    });

    final app = AppState();
    final inflight = app.refreshMe();
    await Api.instance.clearSession();
    gate.complete();
    await inflight;

    expect(app.auth, isNot(AuthStatus.signedIn));
    expect(app.user, isNull);
  });

  test('flushDisposeCanvasPage queues transient 503/401/408/429 and 409 conflict, drops 403/400/413', () async {
    SharedPreferences.setMockInitialValues({});
    final tmp = await Directory.systemTemp.createTemp('pp_dispose_reg_');
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
    OfflineStore.instance.configureTestDirectories(tmp);
    OfflineStore.instance.setUserScope(7);
    Api.instance.baseUrl = 'https://example.test';

    final app = AppState();
    final payload = {'objects': [{'id': 'p1', 'type': 'pen'}]};

    // Transient errors (503, 429, 408, 401) and 409 multi-device conflict (auto-merged by outbox) must queue strokes.
    for (final code in [503, 429, 408, 401, 409]) {
      Api.instance.testClient = MockClient((_) async => http.Response(
            jsonEncode({'detail': 'transient $code'}),
            code,
            headers: {'content-type': 'application/json'},
          ));
      await flushDisposeCanvasPage(app, 10, code, payload);
      final outbox = await OfflineStore.instance.readOutbox();
      expect(
        outbox.any((e) => e.dedupeKey == 'note_canvas:10:$code'),
        isTrue,
        reason: 'HTTP $code during dispose must keep strokes in outbox',
      );
    }

    // Definitive rejections (403, 400) and 413 page-full must NOT enqueue into outbox.
    for (final code in [403, 400, 413]) {
      Api.instance.testClient = MockClient((_) async => http.Response(
            jsonEncode({'detail': 'rejected $code'}),
            code,
            headers: {'content-type': 'application/json'},
          ));
      await flushDisposeCanvasPage(app, 20, code, payload);
      final outbox = await OfflineStore.instance.readOutbox();
      expect(
        outbox.any((e) => e.dedupeKey == 'note_canvas:20:$code'),
        isFalse,
        reason: 'HTTP $code during dispose must not queue doomed payload',
      );
    }
  });

  test('submitP1FlashcardAttempt rolls back vault and analytics on definitive 403 rejection', () async {
    SharedPreferences.setMockInitialValues({});
    final tmp = await Directory.systemTemp.createTemp('pp_fc_rollback_');
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
    OfflineStore.instance.configureTestDirectories(tmp);
    OfflineStore.instance.setUserScope(9);
    await OfflineStore.instance.writeVaultQuestions([
      {
        'db_id': 77,
        'id': 77,
        'subject_name': 'IB Physics',
        'topic': 'A.1 Kinematics',
        'mcq_answer': 'B',
        'marks': 1,
        'mastery_status': '',
        'attempts_count': 0,
        'wrong_count': 0,
        'error_tags': <String>[],
      },
    ]);

    Api.instance.baseUrl = 'https://example.test';
    Api.instance.testClient = MockClient((req) async {
      if (req.url.path == '/api/bank/question/77/attempt') {
        return http.Response(
          jsonEncode({'detail': 'Forbidden'}),
          403,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 200, headers: {'content-type': 'application/json'});
    });

    final app = AppState();
    final q = Question({
      'id': 77,
      'subject_name': 'IB Physics',
      'topic': 'A.1 Kinematics',
      'mcq_answer': 'B',
      'marks': 1,
      'mastery_status': '',
      'attempts_count': 0,
      'wrong_count': 0,
      'error_tags': <String>[],
    });

    final err = await submitP1FlashcardAttempt(
      app: app,
      question: q,
      letter: 'B',
      durationSec: 12,
      passId: 'p1fc-test-77',
    );
    expect(err, isNotNull);
    expect(q.status, '');

    final vault = await OfflineStore.instance.readVaultQuestions();
    expect(vault.single['mastery_status'], '');
    expect(vault.single['attempts_count'], 0);
    final localAttempts = await OfflineStore.instance.readLocalAttempts();
    expect(localAttempts, isEmpty);
  });
}
