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
}
