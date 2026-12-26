import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/class_room.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Homework written without a connection when the student signs out.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late bool online;
  late AppState app;
  final puts = <Map<String, dynamic>>[];

  setUp(() async {
    puts.clear();
    SharedPreferences.setMockInitialValues({});
    OfflineStore.instance
      ..configureTestDirectories(Directory.systemTemp.createTempSync('pp_class_out_'))
      ..setUserScope(7);
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient((r) async {
        if (!online) throw const SocketException('no network');
        if (r.url.path.endsWith('/answers')) puts.add(asMap(jsonDecode(r.body)));
        return http.Response('{"version": 2}', 200, headers: {'content-type': 'application/json'});
      });
    app = AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({'id': 7, 'username': 'u'});
    await HomeworkDrafts.keep(7, 'c', 'w1', 1, {'0': {'pick': 'A'}});
    await HomeworkDrafts.keep(8, 'c', 'w1', 1, {'0': {'pick': 'D'}});
  });

  test('is sent first', () async {
    online = true;
    expect(await app.sendBeforeSignOut(), 0);
    expect(puts, [{'answers': {'0': {'pick': 'A'}}, 'version': 1}]);
  });

  test('is counted when it cannot be sent, and goes with the sign-out; another student keeps theirs', () async {
    online = false;
    expect(await app.sendBeforeSignOut(), 1);
    await app.signOut();
    expect(await HomeworkDrafts.read(7, 'w1'), isNull);
    expect(await HomeworkDrafts.read(8, 'w1'), isNotNull);
  });
}
