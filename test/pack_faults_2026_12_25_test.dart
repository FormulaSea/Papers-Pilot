import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/pack_pdf_engine.dart';
import 'package:paperpilot/screens/packs_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';

Map<String, dynamic> q(int id, {String subject = 'IB Chemistry'}) =>
    {'db_id': id, 'title': 'Q$id', 'subject_name': subject, 'topic': 'T', 'paper': 'Paper 1', 'level': 'SL', 'marks': 1, 'marks_verified': true};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late List<http.Request> asked;
  late http.Response? Function(http.Request) answer;
  http.Response json(Object b, [int code = 200]) => http.Response(jsonEncode(b), code, headers: {'content-type': 'application/json'});

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('pp_packs_');
    OfflineStore.instance
      ..configureTestDirectories(tmp)
      ..setUserScope(7);
    asked = [];
    answer = (_) => null;
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient((r) async {
        asked.add(r);
        return answer(r) ?? json({});
      });
  });
  tearDown(() {
    Api.instance.testClient = http.Client();
    tmp.deleteSync(recursive: true);
  });

  AppState state() => AppState()
    ..auth = AuthStatus.signedIn
    ..user = User.fromJson({'id': 7, 'username': 'u'});

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 30; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 30));
    }
  }

  Future<dynamic> open(WidgetTester t, AppState s) async {
    t.view.physicalSize = const Size(412, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider.value(value: s), ChangeNotifierProvider(create: (_) => NavController()..goPractice(2))],
      child: MaterialApp(theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')), home: const Scaffold(body: PacksScreen())),
    ));
    await settle(t);
  }

  test('dark paper keeps the colours of a diagram and leaves dark figures alone', () {
    img.Pixel mid(int page, List<int> line) {
      final im = img.Image(width: 200, height: 100);
      img.fill(im, color: img.ColorRgb8(page, page, page));
      img.fillRect(im, x1: 50, y1: 20, x2: 150, y2: 80, color: img.ColorRgb8(line[0], line[1], line[2]));
      final out = preparedForTest(img.encodePng(im), bg: const [30, 37, 51], fg: const [238, 243, 250])!;
      return img.decodeImage(out.first)!.getPixel(100, 50);
    }

    final red = mid(255, [210, 30, 30]), green = mid(255, [20, 130, 20]);
    expect(red.r - red.g, greaterThan(60));
    expect(green.g - green.r, greaterThan(40));
    final black = mid(255, [0, 0, 0]);
    expect(black.r, greaterThan(200)); // text turns light
    final photo = mid(20, [90, 90, 90]);
    expect(photo.r, closeTo(90, 6));
  });

  testWidgets('filling a pack adds to what is in it and leaves nothing out by itself', (t) async {
    answer = (r) => r.url.path == '/api/packs/autofill' ? json({'questions': [q(2), q(3)]}) : null;
    final s = state()..setPack([Question(q(1)), Question(q(2))]);
    await open(t, s);
    await t.tap(find.textContaining('Fill with').first);
    await settle(t);
    expect(s.packIds.split(','), ['1', '2', '3']);
    final sent = jsonDecode(asked.lastWhere((r) => r.url.path == '/api/packs/autofill').body) as Map;
    expect(sent['status'], '');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a saved pack opens with its own settings', (t) async {
    final pack = {'id': 4, 'pack_title': 'Chem mock', 'pack_subtitle': 'Mock 1', 'dot_style': 'squared', 'include_working_space': 0, 'link_continuation_pages': 0, 'theme': 'classic'};
    answer = (r) {
      if (r.url.path == '/api/bootstrap') return json({'packs': [pack], 'facets': {}});
      if (r.url.path == '/api/packs/4') return json({...pack, 'questions': [q(1), q(2)]});
      if (r.url.path == '/api/packs/save') return json({'packs': []});
      return null;
    };
    await open(t, state());
    await t.tap(find.text('Chem mock').first);
    await settle(t);
    await (t.state(find.byType(PacksScreen)) as dynamic).saveForTest();
    await settle(t);
    final meta = (jsonDecode(asked.lastWhere((r) => r.url.path == '/api/packs/save').body) as Map)['meta'] as Map;
    expect([meta['pack_subtitle'], meta['dot_style'], meta['include_working_space'], meta['link_continuation_pages'], meta['subject_header']],
        ['Mock 1', 'squared_5mm', false, false, 'IB Chemistry']);
    await t.pumpWidget(const SizedBox());
  });

  group('the PDF', () {
    String picture(int w, int h) {
      final im = img.Image(width: w, height: h)..clear(img.ColorRgb8(255, 255, 255));
      for (var y = 20; y + 12 < h; y += 40) {
        img.fillRect(im, x1: 20, y1: y, x2: w - 20, y2: y + 12, color: img.ColorRgb8(0, 0, 0));
      }
      return 'data:image/png;base64,${base64Encode(img.encodePng(im))}';
    }

    Future<(String, List<int>, String)> build(List<Map<String, dynamic>> qs, {String theme = 'classic'}) async {
      final s = state();
      final before = answer;
      answer = (r) => r.url.path.endsWith('pack-manifest') ? json({'questions': qs}) : before(r);
      var missing = <int>[];
      final pdf = await PackPdfEngine.buildAndSave(
          api: s.api, store: s.store, questionIds: const [1], meta: {'pack_title': 'P', 'theme': theme}, onMissing: (m) => missing = m);
      return (latin1.decode(File(pdf.filePath).readAsBytesSync()), missing, pdf.filePath);
    }

    int pictures(String pdf) => RegExp(r'/Subtype\s*/Image').allMatches(pdf).length;

    test('a long scan is cut into readable pieces, on white and on dark paper', () async {
      for (final theme in ['classic', 'night']) {
        final (pdf, missing, _) = await build([{...q(1), 'question_urls': [picture(800, 2400)]}], theme: theme);
        expect(missing, isEmpty);
        expect(pictures(pdf), greaterThanOrEqualTo(3));
      }
    });

    test('a picture that fails once is asked for again; one that stays away is named', () async {
      var asks = 0;
      final png = base64Decode(picture(400, 200).split(',').last);
      answer = (r) {
        if (r.url.path == '/api/assets/1') return ++asks <= 1 ? json({'detail': 'gone'}, 404) : http.Response.bytes(png, 200, headers: {'content-type': 'image/png'});
        if (r.url.path == '/api/assets/2') return json({'detail': 'gone'}, 404);
        return null;
      };
      final (_, missing, _) = await build([{...q(1), 'question_urls': ['/api/assets/1']}, {...q(2), 'markscheme_urls': ['/api/assets/2']}]);
      expect(asks, 2);
      expect(missing, [2]);
    });

    test('our own question has its figure, and signing out stops the build', () async {
      await (FontLoader('Inter')..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))).load();
      final own = {...q(1), 'question_text': 'A car moves.', 'content': {'stem': ['A car moves.'], 'figure': {'type': 'vt_graph', 'points': [[0, 0], [4, 8], [9, 8]], 'x_label': 'time / s', 'y_label': 'speed'}}};
      final (pdf, _, path) = await build([own]);
      expect(pictures(pdf), greaterThanOrEqualTo(1));
      final out = Platform.environment['PP_KEEP_PDF'];
      if (out != null) File(path).copySync(out);
      final s = state();
      answer = (r) {
        if (r.url.path.startsWith('/api/assets')) OfflineStore.instance.setUserScope(8);
        return r.url.path.endsWith('pack-manifest') ? json({'questions': [{...q(1), 'question_urls': ['/api/assets/1']}]}) : json({}, 404);
      };
      await expectLater(PackPdfEngine.buildAndSave(api: s.api, store: s.store, questionIds: const [1], meta: {'pack_title': 'P'}), throwsA(isA<ApiException>()));
      expect(await OfflineStore.instance.listLocalPdfs(), isEmpty);
    });
  });
}
