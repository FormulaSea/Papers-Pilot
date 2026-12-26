import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/languages.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/screens/languages_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';

Widget _wrap(Widget child, AppState s, {PPTheme look = PPTheme.light}) => MultiProvider(
      providers: [ChangeNotifierProvider.value(value: s), ChangeNotifierProvider(create: (_) => Updater())],
      child: MaterialApp(theme: buildTheme(look, accentFor(look, 'clay')), home: child),
    );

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
}
