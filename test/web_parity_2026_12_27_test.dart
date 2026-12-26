import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/languages.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/own_photo.dart';
import 'package:paperpilot/core/photo_check.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/screens/languages_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';

Widget _wrap(Widget child, AppState s, {PPTheme look = PPTheme.light}) => MultiProvider(
      providers: [ChangeNotifierProvider.value(value: s), ChangeNotifierProvider(create: (_) => Updater())],
      child: MaterialApp(theme: buildTheme(look, accentFor(look, 'clay')), home: child),
    );

final _dot = 'data:image/png;base64,${base64Encode(img.encodePng(img.Image(width: 2, height: 2)))}';

/// Taps the words of a mark inside a longer text.
void _tapWords(WidgetTester t, String words) {
  TapGestureRecognizer? hit;
  for (final x in t.widgetList<RichText>(find.byType(RichText))) {
    x.text.visitChildren((s) {
      if (s is TextSpan && s.text == words && s.recognizer is TapGestureRecognizer) hit = s.recognizer! as TapGestureRecognizer;
      return hit == null;
    });
  }
  expect(hit, isNotNull, reason: 'no mark on "$words"');
  hit!.onTap!();
}

Future<void> _reach(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('full texts', () {
    late LangData data;
    setUpAll(() async => data = await LangData.load());

    test('each course sees the kind its Paper 1 uses first, and ab initio none', () {
      final lit = data.fullTexts(const LangCourse('lit', 'Turkish', 'HL'));
      expect(lit, hasLength(13));
      expect(lit.first.title, 'Kaşağı');
      expect(lit.first.words, 881);
      expect(data.fullTexts(const LangCourse('langlit', 'English', 'SL')).first.kind, 'non-literary');
      expect(data.fullTexts(const LangCourse('b', 'English', 'SL')), hasLength(16));
      expect(data.fullTexts(const LangCourse('abinitio', 'English', 'SL')), isEmpty);
      expect(data.fullTexts(const LangCourse('lit', 'French', 'SL')), isEmpty);
    });

    test('every note is on words that are in its paragraph, and every question has an answer', () {
      for (final lang in const ['Turkish', 'English']) {
        for (final x in data.fullTexts(LangCourse('b', lang, 'SL'))) {
          for (final n in x.notes) {
            expect(x.paras[n.para], contains(n.quote), reason: '${x.id}: ${n.quote}');
            expect(const ['t', 'e', 'k'], contains(n.kind));
          }
          for (final q in x.questions) {
            final right = switch (q['t']) { 'mc' => '${q['a']}', 'tf' => q['a'] == true ? 't' : 'f', _ => '${(q['a'] as List).first}' };
            expect(langAnswerRight(q, right, q['t'] == 'tf' ? (q['j'] as List).join(' ') : ''), isTrue, reason: '${x.id}: $q');
          }
          for (final g in x.guides) {
            expect(x.where(g.from, g.to), isNotEmpty);
          }
        }
      }
    });

    test('a Turkish answer counts with either i', () {
      expect(langNorm('İSTANBUL'), langNorm('istanbul'));
      expect(langNorm('Kapı'), langNorm('kapi'));
    });

    test('a question on part of a poem names its lines', () {
      final x = FullText(const {'poem': true, 'paras': ['a\nb', 'c\nd\ne', 'f']});
      expect(x.where(null, null), 'Whole text');
      expect(x.where(1, 1), 'Lines 3–5');
      expect(x.where(1, null), 'Lines 3–6');
      expect(FullText(const {'paras': ['a', 'b']}).where(0, 1), 'Paragraphs 1–2');
    });

    testWidgets('a mark opens its note, the analysis leads back to it, and the score is saved', (t) async {
      t.view.physicalSize = const Size(412, 915);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final sent = <Map<String, dynamic>>[];
      final api = Api.instance
        ..baseUrl = 'https://x.test'
        ..testClient = MockClient((r) async {
          if (r.method == 'PUT') sent.add(jsonDecode(r.body) as Map<String, dynamic>);
          return http.Response(jsonEncode(r.method == 'PUT' ? {'version': 1} : {'exists': false, 'version': 0, 'docs': []}), 200, headers: {'content-type': 'application/json'});
        });
      final s = AppState()..user = User.fromJson({'id': 1, 'username': 'k'});
      addTearDown(s.dispose);
      const k = LangCourse('lit', 'English', 'HL');
      final store = LangStore(api, data);
      await t.runAsync(() => store.open(k, user: 1));
      expect(store.failed, isFalse);
      final text = data.fullTexts(k).firstWhere((x) => x.id == 'en-ft-hope');
      await t.pumpWidget(_wrap(LanguagePage(route: LangRoute.full(text), course: k, store: store, data: data), s));
      await t.pumpAndSettle();

      final n = text.notes.first;
      expect(find.text(n.text), findsNothing);
      _tapWords(t, n.quote.split('\n').first);
      await t.pumpAndSettle();
      expect(find.text(n.text), findsOneWidget);
      await t.tap(find.text('Hide notes'));
      await t.pumpAndSettle();
      expect(find.text(n.text), findsNothing);

      await t.tap(find.text('Analysis'));
      await t.pumpAndSettle();
      final last = find.text(text.notes.last.name);
      await _reach(t, last);
      await t.pumpAndSettle();
      expect(find.text('Hide notes'), findsOneWidget); // back on the text, with its notes on
      expect(find.text(text.notes.last.text), findsOneWidget);

      await t.tap(find.byTooltip('Close'));
      await t.pumpAndSettle();
      await _reach(t, find.text('Questions'));
      await t.pumpAndSettle();
      final plan = find.text('Show a plan').first;
      await _reach(t, plan);
      await t.pumpAndSettle();
      expect(find.text(text.guides.first.thesis), findsOneWidget);
      await _reach(t, find.text('Check answers'));
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      expect(store.read(text.id)['max'], text.questions.length);
      expect(sent.last['doc']['reads'][text.id]['score'], 0);
      await t.pumpWidget(const SizedBox());
      store.dispose();
      await t.pump(const Duration(seconds: 2));
    });

    testWidgets('every full text fits small screens and large type', (t) async {
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final s = AppState()..user = User.fromJson({'id': 1, 'username': 'k'});
      addTearDown(s.dispose);
      final store = LangStore(Api.instance, data);
      for (final (size, scale) in const [(Size(320, 640), 2.0), (Size(412, 915), 1.0)]) {
        t.view.physicalSize = size;
        t.platformDispatcher.textScaleFactorTestValue = scale;
        for (final lang in const ['Turkish', 'English']) {
          final k = LangCourse('lit', lang, 'SL');
          for (final x in data.fullTexts(k)) {
            await t.pumpWidget(_wrap(LanguagePage(key: ValueKey('${x.id}$size'), route: LangRoute.full(x), course: k, store: store, data: data), s));
            await t.pumpAndSettle();
            for (final tab in const ['Analysis', 'Questions']) {
              await _reach(t, find.text(tab));
              await t.pumpAndSettle();
            }
            expect(t.takeException(), isNull, reason: '${x.id} $size x$scale');
          }
        }
      }
      await t.pumpWidget(const SizedBox());
      store.dispose();
    });
  });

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
        debugPrint('photo check ${clock.elapsedMilliseconds} ms');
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
