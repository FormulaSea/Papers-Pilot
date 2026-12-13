import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/offline_store.dart';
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

    // Erase s1 via selection delete -> s1 recorded in deletedIds
    doc.select('s1');
    doc.deleteSelected();
    expect(doc.deletedIds, contains('s1'));
    expect(doc.objects.map((o) => o['id']), ['s2']);

    // Undo restores s1 -> s1 MUST no longer be in deletedIds so server merge keeps it
    doc.undo();
    expect(doc.objects.map((o) => o['id']), ['s1', 's2']);
    expect(doc.deletedIds, isNot(contains('s1')));

    // Redo re-deletes s1 -> s1 returns to deletedIds
    doc.redo();
    expect(doc.objects.map((o) => o['id']), ['s2']);
    expect(doc.deletedIds, contains('s1'));

    // Explicit clear followed by undo clears clearRequested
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
    // Simulate logout / session reset completing while /api/auth/me is still in flight.
    await Api.instance.clearSession();
    gate.complete();
    await inflight;

    expect(app.auth, isNot(AuthStatus.signedIn));
    expect(app.user, isNull);
  });
}
