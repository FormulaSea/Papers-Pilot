import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/own_photo.dart';
import 'package:paperpilot/core/photo_check.dart';
import 'package:paperpilot/state/app_state.dart';

final _dot = 'data:image/png;base64,${base64Encode(img.encodePng(img.Image(width: 2, height: 2)))}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('photo check', () {
    /// The website's worker answered these for the same pictures (Chromium, 2026-12-26).
    const pictures = [
      [.6363346576690674, .011523684486746788, .35156115889549255, .0004311101511120796, .00014939616085030138],
      [.031117383390665054, .0027018848340958357, .9625470638275146, .0029826220124959946, .0006511231767944992],
      [.5156577825546265, .0063788555562496185, .47786745429039, .0000724863275536336, .000023453239919035695],
    ];
    int color(int k, int y, int x, int n) => switch (k) {
          0 => (y * 3 + x * 5 + n * 40) % 256,
          1 => ((y >> 4) * 37 + (x >> 4) * 91 + n * 60) % 256,
          _ => (y - 112) * (y - 112) + (x - 112) * (x - 112) < 6400 ? const [224, 172, 140][n] : const [40, 70, 120][n],
        };

    test('gives the same answer as the website', () async {
      final net = await rootBundle.loadString('assets/photo_check/net.json');
      final weights = Uint8List.sublistView(await rootBundle.load('assets/photo_check/weights.bin'));
      for (final (k, want) in pictures.indexed) {
        final rgba = Uint8List(224 * 224 * 4);
        var i = 0;
        for (var y = 0; y < 224; y++) {
          for (var x = 0; x < 224; x++) {
            for (var n = 0; n < 3; n++) {
              rgba[i++] = color(k, y, x, n);
            }
            rgba[i++] = 255;
          }
        }
        final clock = Stopwatch()..start();
        final got = PhotoCheck.classify(net, weights, rgba);
        printOnFailure('$got ${clock.elapsedMilliseconds} ms');
        for (final (n, v) in want.indexed) {
          expect(got[n], closeTo(v, .001), reason: 'picture $k, class $n');
        }
      }
    });

    test('refuses at the same numbers as the website', () {
      expect(PhotoCheck.refuses([0, 0, .1, .85, 0]), isTrue);
      expect(PhotoCheck.refuses([0, .95, 0, 0, 0]), isTrue);
      expect(PhotoCheck.refuses([0, .5, 0, .45, 0]), isTrue);
      expect(PhotoCheck.refuses([.1, .2, 0, .7, 0]), isFalse);
      expect(PhotoCheck.refuses([0, 0, 0, .1, .9]), isFalse);
      expect(PhotoCheck.refuses(const []), isFalse);
    });

    test('a broken picture is let through', () async {
      expect(await PhotoCheck.refused(Uint8List(8)), isFalse);
    });
  });

  group('own photo', () {
    final asked = <String>[];
    var failPatch = false;
    late AppState s;
    setUp(() async {
      asked.clear();
      failPatch = false;
      final dir = Directory.systemTemp.createTempSync('pp_photo');
      addTearDown(() => dir.deleteSync(recursive: true));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
      Api.instance
        ..baseUrl = 'https://x.test'
        ..testClient = MockClient((r) async {
          asked.add('${r.method} ${r.url.path} ${r.method == 'PATCH' ? r.body : ''}'.trim());
          if (r.method == 'PATCH' && failPatch) return http.Response('{"detail":"Busy."}', 503, headers: {'content-type': 'application/json'});
          return http.Response(jsonEncode({'photo': r.method == 'POST' ? 'v2' : 'v1', 'image': _dot, 'user': {}}), 200, headers: {'content-type': 'application/json'});
        });
      s = AppState()
        ..auth = AuthStatus.signedIn
        ..user = User.fromJson({'id': 7, 'username': 'k', 'avatar': 'lantern', 'photo': 'v1'});
      addTearDown(s.dispose);
    });
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 100 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(ok(), isTrue);
    }

    test('is fetched once for each version and kept on the phone', () async {
      expect(s.photo, isNull);
      await until(() => s.photo != null);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(asked, ['GET /api/auth/photo']);
      final again = AppState()..user = s.user;
      addTearDown(again.dispose);
      expect(again.photo, isNull);
      await until(() => again.photo != null);
      expect(asked, hasLength(1));
    });

    test('a new one replaces it, and picking an icon takes it away', () async {
      await s.savePhoto(_dot);
      expect(s.user!.photo, 'v2');
      expect(s.photo, isNotNull);
      expect(await s.removePhoto(icon: 'fox'), _dot);
      expect(s.photo, isNull);
      expect(s.avatar, 'fox');
      expect(asked.last, 'PATCH /api/auth/profile {"avatar":"fox","photo":null}');
    });

    test('stays when the server could not take it away', () async {
      await s.savePhoto(_dot);
      failPatch = true;
      await expectLater(s.removePhoto(keepIcon: true), throwsA(anything));
      expect(s.photo, isNotNull);
      expect(s.avatar, 'lantern');
    });

    test('a chosen picture is cropped, checked and made small', () async {
      expect(OwnPhoto.square(400, 300), const Rect.fromLTWH(50, 0, 300, 300));
      expect(OwnPhoto.square(300, 500), const Rect.fromLTWH(0, 70, 300, 300));
      final dir = Directory.systemTemp.createTempSync('pp_pick');
      addTearDown(() => dir.deleteSync(recursive: true));
      final f = File('${dir.path}/a.png')..writeAsBytesSync(img.encodePng(img.fill(img.Image(width: 1500, height: 2400), color: img.ColorRgb8(200, 30, 30))));
      Uint8List? seen;
      final out = await OwnPhoto.prepare(f, refused: (rgba) async {
        seen = rgba;
        return false;
      });
      expect(seen, hasLength(224 * 224 * 4));
      final small = img.decodeJpg(OwnPhoto.bytesOf(out)!)!;
      expect((small.width, small.height), (512, 512));
      expect(small.getPixel(100, 100).r, closeTo(200, 6));
      await expectLater(OwnPhoto.prepare(f, refused: (_) async => true), throwsA(isA<PhotoProblem>()));
      File('${dir.path}/b.png').writeAsStringSync('not a picture');
      await expectLater(OwnPhoto.prepare(File('${dir.path}/b.png')), throwsA(isA<PhotoProblem>()));
    });

    test('is gone from the phone after signing out', () async {
      await s.savePhoto(_dot);
      expect(await OwnPhoto.read(7, 'v2'), _dot);
      await s.signOut();
      await until(() => s.photo == null);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await OwnPhoto.read(7, 'v2'), isNull);
    });
  });
}
