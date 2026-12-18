import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperpilot/core/api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The server may answer a question image or data booklet with a 302 to the B2/Cloudflare CDN
/// (PP_B2_MEDIA_REDIRECT). The app must follow it, get the file, and never send the session cookie to the CDN.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3, 4]);
  final pdf = Uint8List.fromList('%PDF-1.7\n%test booklet body\n'.codeUnits);
  late Api api;
  late List<http.BaseRequest> seen;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    seen = [];
    api = Api.instance;
    api
      ..baseUrl = 'http://pp.test'
      ..onUnauthorized = null
      ..testClient = MockClient((req) async {
        seen.add(req);
        if (req.url.host == 'pp.test' && req.url.path == '/api/login-stub') {
          return http.Response('{}', 200,
              headers: {'content-type': 'application/json', 'set-cookie': 'pp_session=secret123; Path=/; HttpOnly'});
        }
        if (req.url.host == 'pp.test' && req.url.path == '/api/assets/5') {
          return http.Response('', 302,
              headers: {'location': 'https://cdn.example/notes/media-q-5-abc.png?exp=1&sig=x'});
        }
        if (req.url.host == 'pp.test' && req.url.path == '/api/data-booklets/physics/pdf') {
          return http.Response('', 302,
              headers: {'location': 'https://cdn.example/notes/media-db-physics-v1.pdf?exp=1&sig=x'});
        }
        if (req.url.host == 'cdn.example' && req.url.path.endsWith('.png')) {
          return http.Response.bytes(png, 200, headers: {'content-type': 'image/png'});
        }
        if (req.url.host == 'cdn.example' && req.url.path.endsWith('.pdf')) {
          return http.Response.bytes(pdf, 200, headers: {'content-type': 'application/pdf'});
        }
        return http.Response('not found', 404);
      });
    await api.clearSession();
    await api.get('/api/login-stub');
  });

  test('question image: follows the CDN redirect, cookie stays on the app host', () async {
    final bytes = await api.bytes('/api/assets/5?v=abc', withAuth: true);
    expect(bytes, png);
    final app = seen.where((r) => r.url.path == '/api/assets/5').single;
    final cdn = seen.where((r) => r.url.host == 'cdn.example').single;
    expect(app.headers['cookie'] ?? app.headers['Cookie'], contains('pp_session=secret123'));
    expect(cdn.headers.keys.map((k) => k.toLowerCase()), isNot(contains('cookie')));
    expect(cdn.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
  });

  test('data booklet PDF: follows the CDN redirect with expectPdf', () async {
    final bytes = await api.bytes('/api/data-booklets/physics/pdf?v=v1', withAuth: true, expectPdf: true);
    expect(bytes, pdf);
    final cdn = seen.where((r) => r.url.host == 'cdn.example').single;
    expect(cdn.headers.keys.map((k) => k.toLowerCase()), isNot(contains('cookie')));
  });
}
