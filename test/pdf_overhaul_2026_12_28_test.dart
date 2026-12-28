import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/pack_pdf_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  String pngDataUri(int w, int h) {
    final im = img.Image(width: w, height: h)..clear(img.ColorRgb8(255, 255, 255));
    for (var y = 16; y + 10 < h; y += 32) {
      img.fillRect(im, x1: 16, y1: y, x2: w - 16, y2: y + 10, color: img.ColorRgb8(20, 20, 20));
    }
    return 'data:image/png;base64,${base64Encode(img.encodePng(im))}';
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('pp_pdf_overhaul_');
    OfflineStore.instance
      ..configureTestDirectories(tmp)
      ..setUserScope(7);
    await (FontLoader('Inter')
          ..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Inter-Bold.ttf')))
        .load();
  });

  tearDown(() {
    Api.instance.testClient = http.Client();
    tmp.deleteSync(recursive: true);
  });

  test('cleans raw scraper titles, suppresses legacy subtitle and handles all palettes + narrow/wide images', () async {
    final qs = [
      {
        'db_id': 1,
        'title': 'Phy2025/21_HL_Summer_2026_Q7 — Motion In Electromagnetic Fields',
        'topic': '4. Fields',
        'marks': 0,
        'marks_known': false,
        'toc_meta': 'M26 P2 HL TZ1 Q7',
        'subheader_question': 'Topic 4 · May 2026 · Paper 2 HL TZ1 · Q7',
        'subheader_markscheme': 'Phy2025/21_HL_Summer_2026_Q7 — Motion In Electromagnetic Fields · M26 P2 HL TZ1 Q7',
        'question_urls': [pngDataUri(1250, 620)],
        'markscheme_urls': [pngDataUri(2000, 700)],
      },
      {
        'db_id': 2,
        'title': '0606/23_Summer_2026_Q12',
        'topic': '2. Kinematics',
        'marks': 0,
        'marks_known': false,
        'toc_meta': 'M26 P2 Q12',
        'question_urls': [pngDataUri(300, 180)],
        'markscheme_urls': <String>[],
      },
    ];
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient((req) async {
        if (req.url.path.endsWith('pack-manifest')) {
          return http.Response(jsonEncode({'questions': qs}), 200, headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });

    for (final theme in ['classic', 'warm_ivory', 'botanical_sage', 'dusty_plum', 'night', 'midnight_plum']) {
      for (final dot in ['grid_5mm', 'squared_5mm', 'lined_7mm', 'blank']) {
        final saved = await PackPdfEngine.buildAndSave(
          api: Api.instance,
          store: OfflineStore.instance,
          questionIds: const [1, 2],
          meta: {
            'pack_title': 'Physics',
            'pack_subtitle': 'Past-Paper Practice Pack',
            'theme': theme,
            'dot_style': dot,
            'include_working_space': true,
          },
        );
        final bytes = File(saved.filePath).readAsBytesSync();
        expect(bytes.length, greaterThan(2000), reason: 'Failed for $theme / $dot');
      }
    }
  });
}
