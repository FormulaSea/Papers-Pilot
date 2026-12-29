import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/widgets/ink.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Directory? tmp;

  tearDown(() async {
    Api.instance.testClient = http.Client();
    if (tmp?.existsSync() ?? false) tmp!.deleteSync(recursive: true);
    tmp = null;
  });

  test('pack draft sync queues offline instead of dropping on 503', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = tmp = Directory.systemTemp.createTempSync('pp_pack_queue_');
    OfflineStore.instance
      ..configureTestDirectories(dir)
      ..setUserScope(7);
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient((req) async {
        if (req.url.path == '/api/packs/draft') {
          return http.Response(jsonEncode({'detail': 'Busy'}), 503, headers: {'content-type': 'application/json'});
        }
        return http.Response(jsonEncode({'ok': true}), 200, headers: {'content-type': 'application/json'});
      });

    final app = AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({'id': 7, 'username': 'u', 'display_name': 'U'});

    app.togglePack(Question({'db_id': 11, 'id': 11, 'title': 'Q11', 'subject_name': 'Physics', 'marks': 2}));
    // Wait for the 900ms debounce timer + async PUT attempt to complete
    await Future<void>.delayed(const Duration(milliseconds: 1200));

    final queued = await OfflineStore.instance.readOutbox();
    expect(
      queued.any((w) => w.method == 'PUT' && w.path == '/api/packs/draft' && ((w.body?['question_ids']) as List?)?.contains(11) == true),
      isTrue,
      reason: 'Offline/503 pack draft update must be queued instead of silently dropped',
    );
  });

  test('disposed InkDoc ignores notifyListeners during late 409 merge', () {
    final doc = InkDoc(objects: const []);
    doc.dispose();
    expect(() => doc.replaceFromCloud(const [{'id': 's1', 'type': 'pen'}], '2026-12-29T00:00:00Z'), returnsNormally);
    expect(() => doc.adoptServerExtras(const [{'id': 's2', 'type': 'pen'}]), returnsNormally);
  });

  test('purgeAllUserData deletes outbox with explicit scope even after sessionEnded flips scope to anon', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = tmp = Directory.systemTemp.createTempSync('pp_purge_scope_');
    OfflineStore.instance
      ..configureTestDirectories(dir)
      ..setUserScope(42);
    await OfflineStore.instance.enqueueWrite(
      method: 'POST',
      path: '/api/notes/1/bookmark',
      body: {'page': 2, 'on': true},
      dedupeKey: 'note_flag:1:2',
    );
    expect((await OfflineStore.instance.readOutbox(scope: 'u_42')).length, 1);

    // Simulate 401 firing during logout before purgeAllUserData runs
    OfflineStore.instance.sessionEnded();
    expect(OfflineStore.instance.userScope, 'anon');

    await OfflineStore.instance.purgeAllUserData(scope: 'u_42');
    expect((await OfflineStore.instance.readOutbox(scope: 'u_42')).isEmpty, isTrue);
  });

  test('computeVaultPdfCount counts both standard and _book.pdf files', () async {
    final dir = tmp = Directory.systemTemp.createTempSync('pp_book_pdf_cnt_');
    OfflineStore.instance
      ..configureTestDirectories(dir)
      ..setUserScope(9);
    File('${dir.path}/docs/pp_note_10.pdf').writeAsBytesSync(const [1, 2, 3]);
    File('${dir.path}/docs/pp_note_10_book.pdf').writeAsBytesSync(const [1, 2, 3]);
    expect(await OfflineStore.instance.computeVaultPdfCount(), 2);
  });
}
