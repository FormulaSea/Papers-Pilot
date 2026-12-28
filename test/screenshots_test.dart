// Renders the main screens with realistic sample data and saves PNGs for a
// design review. Skipped in the normal test run; the "Screenshots" workflow
// runs it with PP_SHOTS=1 and --update-goldens, then uploads test/shots/.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/local_analytics.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/widgets/data_booklet_edge.dart';
import 'package:paperpilot/widgets/update_ui.dart';
import 'package:paperpilot/screens/cloud_offline_settings.dart';
import 'package:paperpilot/screens/coursework_screen.dart';
import 'package:paperpilot/screens/languages_screen.dart';
import 'package:paperpilot/screens/login_screen.dart';
import 'package:paperpilot/screens/practice_session.dart';
import 'package:paperpilot/screens/settings_screen.dart';
import 'package:paperpilot/screens/shell.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';

final bool _enabled = Platform.environment['PP_SHOTS'] == '1';

const _subjects = [
  {'subject': 'Physics', 'level': 'HL'},
  {'subject': 'Chemistry', 'level': 'HL'},
  {'subject': 'Mathematics: Analysis and Approaches', 'level': 'HL'},
];

const _topics = {
  'Physics': ['A.1 Kinematics', 'A.2 Forces and momentum', 'B.1 Thermal energy transfers', 'D.2 Electric and magnetic fields', 'E.3 Radioactive decay'],
  'Chemistry': ['Structure 1.4 Counting particles by mass: The mole', 'Reactivity 2.2 How fast? The rate of chemical change', 'Reactivity 3.1 Proton transfer reactions', 'Structure 2.1 The ionic model'],
  'Mathematics: Analysis and Approaches': ['Introduction to calculus', 'Transformations of graphs', 'Differentiation rules and the second derivative', 'Stationary points, optimisation and kinematics'],
};

const _stems = {
  'Physics': 'A ball is thrown vertically upwards from the edge of a cliff with an initial speed of 12 m s⁻¹. Air resistance is negligible. Determine the maximum height reached above the cliff and the time taken to return to the launch point.',
  'Chemistry': 'Calcium carbonate reacts with dilute hydrochloric acid. Explain, with reference to collision theory, why increasing the concentration of the acid increases the rate of reaction.',
  'Mathematics: Analysis and Approaches': 'Let f(x) = 3x² − 4x + 1. Find the area of the region enclosed by the graph of f and the x-axis between x = 0 and x = 2.',
};

List<Map<String, dynamic>> _questions() {
  final rnd = math.Random(7);
  const statuses = ['correct', 'correct', 'partial', 'wrong', 'unseen', 'unseen', 'correct'];
  final out = <Map<String, dynamic>>[];
  var id = 1000;
  for (final s in _subjects) {
    final subj = s['subject']!;
    for (final t in _topics[subj]!) {
      for (var k = 0; k < 4; k++) {
        id++;
        final paper = ['1A', '1B', '2'][rnd.nextInt(3)];
        out.add({
          'id': id,
          'db_id': id,
          'subject_name': subj,
          'level': s['level'],
          'topic': t,
          'paper': paper,
          'year': 2019 + rnd.nextInt(6),
          'session': rnd.nextBool() ? 'May' : 'November',
          'tz': 'TZ${1 + rnd.nextInt(2)}',
          'marks': 2 + rnd.nextInt(7),
          'difficulty': ['easy', 'medium', 'hard'][rnd.nextInt(3)],
          'difficulty_score': rnd.nextDouble(),
          'question_text': _stems[subj],
          'answer_text': 'Use v² = u² − 2gh with v = 0 at the top: h = u²/2g ≈ 7.3 m ✓. Time up = u/g ≈ 1.22 s, so total ≈ 2.4 s ✓.',
          'mastery_status': statuses[rnd.nextInt(statuses.length)],
          'is_bookmarked': rnd.nextInt(5) == 0,
          'attempts_count': rnd.nextInt(4),
          'wrong_count': rnd.nextInt(2),
          'marks_verified': true,
        });
      }
    }
  }
  return out;
}

final _qs = _questions();

List<Map<String, dynamic>> _attempts() {
  final now = DateTime.now();
  final out = <Map<String, dynamic>>[];
  final rnd = math.Random(3);
  for (var d = 26; d >= 0; d--) {
    if (d > 0 && rnd.nextInt(5) == 0) continue;
    final n = d == 0 ? 3 : 1 + rnd.nextInt(9);
    for (var i = 0; i < n; i++) {
      out.add({'at': now.subtract(Duration(days: d, minutes: i * 7)).toIso8601String(), 'qid': _qs[(d * 5 + i) % _qs.length]['id']});
    }
  }
  return out;
}

Map<String, dynamic> _strip(Map<String, dynamic> m) => Map.of(m)..remove('is_offline_deterministic');

Map<String, dynamic> _facets() {
  final subjects = _subjects.map((s) => {'name': s['subject'], 'count': _qs.where((q) => q['subject_name'] == s['subject']).length}).toList();
  final topics = <Map<String, dynamic>>[];
  _topics.forEach((s, ts) {
    for (final t in ts) {
      topics.add({'name': t, 'subject': s, 'count': 4});
    }
  });
  return {
    'subjects': subjects,
    'topics': topics,
    'papers': [
      {'name': '1A', 'count': 22},
      {'name': '1B', 'count': 14},
      {'name': '2', 'count': 16},
    ],
    'statuses': {'correct': 21, 'partial': 8, 'wrong': 7, 'unseen': 16},
  };
}

const _languages = {
  'lang_courses': [
    {'course': 'lit', 'language': 'Turkish', 'level': 'HL'},
    {'course': 'b', 'language': 'English', 'level': 'SL'},
  ],
};

User _user() => User.fromJson({'id': 42, 'username': 'kerem', 'display_name': 'Kerem', 'my_subjects': _subjects, 'ui_prefs': _languages});

Object? _route(String path, Map<String, String> q) {
  final user = _user();
  final attempts = _attempts();
  final home = _strip(LocalAnalytics.buildOfflineHome(_qs, attempts, user: user, cachedHome: {
    'streak': {'current': 6, 'best': 14, 'daily_goal_questions': 8, 'today_distinct_questions': 3},
  }));
  final analytics = _strip(LocalAnalytics.buildOfflineAnalytics(_qs));
  switch (path) {
    case '/api/classes':
      return {
        'classes': [
          {'id': 'abcdefabcdef', 'name': 'DP1 Physics', 'role': 'student'},
          {'id': 'fedcbafedcba', 'name': 'DP1 Economics', 'role': 'student'},
        ],
        'may_make': false,
      };
    case '/api/classes/home':
      String at(int days) => DateTime.now().toUtc().add(Duration(days: days)).toIso8601String();
      return {
        'classes': [
          {'id': 'abcdefabcdef', 'name': 'DP1 Physics', 'subject': 'IB Physics', 'role': 'student', 'teacher': 'Ms Kaya', 'students': 14, 'files': 1, 'homework': 2, 'waiting': 1, 'next': {'title': 'Forces 1', 'due': at(3)}},
          {'id': 'fedcbafedcba', 'name': 'DP1 Economics', 'subject': 'Economics', 'role': 'student', 'teacher': 'Mr Demir', 'students': 18, 'files': 0, 'homework': 1, 'waiting': 0},
        ],
        'todo': [{'cid': 'abcdefabcdef', 'class': 'DP1 Physics', 'id': 'w1', 'title': 'Forces 1', 'due': at(3), 'count': 6, 'total': 24, 'done': 2}],
        'marked': [{'cid': 'fedcbafedcba', 'class': 'DP1 Economics', 'id': 'w2', 'title': 'Elasticity', 'due': at(-2), 'score': 17, 'total': 20}],
        'to_mark': [], 'closing': [],
      };
    case '/api/classes/abcdefabcdef/room':
      final soon = DateTime.now().toUtc().add(const Duration(days: 3)).toIso8601String();
      return {
        'id': 'abcdefabcdef', 'name': 'DP1 Physics', 'subject': 'IB Physics', 'role': 'student', 'owner': false, 'teacher': 'Ms Kaya', 'students': 14,
        'files': [{'id': 'f1', 'title': 'Forces summary', 'size': 2097152, 'at': DateTime.now().toUtc().toIso8601String()}],
        'homework': [{'id': 'w1', 'title': 'Forces 1', 'due': soon, 'count': 6, 'total': 24, 'done': 2, 'handed': '', 'late': false}],
      };
    case '/api/auth/me':
      return {'user': {'id': 42, 'username': 'kerem', 'display_name': 'Kerem', 'my_subjects': _subjects, 'ui_prefs': _languages}};
    case '/api/home':
      return {...home, 'user': {'id': 42, 'username': 'kerem', 'display_name': 'Kerem', 'my_subjects': _subjects, 'ui_prefs': _languages}};
    case '/api/analytics':
      return {...analytics, 'facets': _facets()};
    case '/api/study-plan':
      return {
        ..._strip(LocalAnalytics.buildOfflineStudyPlan(_qs, attempts)),
        'enabled': true,
        'daily_minutes_target': 60,
        'exam_date': '2027-05-04',
      };
    case '/api/announcements':
      return {
        'announcements': [
          {'id': 1, 'title': 'All notes have new covers', 'severity': 'update', 'created_at': '2026-12-28T09:00:00Z'},
        ]
      };
    case '/api/bank':
      final subj = q['subject'] ?? '';
      final list = subj.isEmpty ? _qs : _qs.where((e) => e['subject_name'] == subj).toList();
      return {'questions': list.take(20).toList(), 'total': list.length, 'total_matching': list.length, 'total_pages': (list.length / 20).ceil(), 'page': 1, 'facets': _facets()};
    case '/api/paper1/flashcards':
      final mcq = _qs.where((e) => e['subject_name'] == 'Physics').take(8).map((e) => {...e, 'is_mcq': true, 'mcq_answer': 'B'}).toList();
      return {'cards': mcq, 'total': mcq.length, 'total_pages': 1, 'facets': _facets()};
    case '/api/concept-cards':
      final cards = [
        for (var i = 0; i < 6; i++)
          {
            'card_id': 'c$i',
            'subject_name': i.isEven ? 'Physics' : 'Chemistry',
            'topic': i.isEven ? 'A.1 Kinematics' : 'Reactivity 2.2 How fast? The rate of chemical change',
            'card_type': 'definition',
            'front_text': i.isEven ? 'What does the gradient of a velocity–time graph represent?' : 'Define activation energy.',
            'back_text': i.isEven ? 'Acceleration.' : 'The minimum energy colliding particles need for a reaction to occur.',
            'status': 'due',
            'next_intervals': {'again': '1m', 'hard': '6m', 'good': '1d', 'easy': '4d'},
          }
      ];
      return {'cards': cards, 'due_count': cards.length, 'deck_sources': [], 'total': cards.length};
    case '/api/notes':
      final notes = <Map<String, dynamic>>[];
      var id = 1;
      final units = {'Physics': 'Theme A: Space, time and motion', 'Chemistry': 'Structure 1: Models of the particulate nature of matter', 'Mathematics: Analysis and Approaches': 'Topic 5: Calculus'};
      final now = DateTime.now();
      _topics.forEach((s, ts) {
        for (final t in ts) {
          final code = t.split(' ').first;
          final read = id % 3 == 1
              ? {'last_page': 4, 'max_page': 4, 'page_count': 11, 'opened_at': now.subtract(Duration(hours: id)).toIso8601String()}
              : (id % 3 == 2 ? {'last_page': 9, 'max_page': 9, 'page_count': 9, 'opened_at': now.subtract(const Duration(days: 20)).toIso8601String()} : null);
          notes.add({
            'id': id,
            'note_key': 'n$id',
            'subject_name': s,
            'level': 'HL',
            'unit_name': units[s],
            'syllabus_code': code.startsWith('Structure') || code.startsWith('Reactivity') ? '${code[0]}${t.split(' ')[1]}' : code,
            'title': t,
            'topic': t,
            'has_pdf': true,
            'page_count': 11,
            'annotation_count': id % 4 == 0 ? 2 : 0,
            'read': read,
          });
          id++;
        }
      });
      final topics = (asList(analytics['analytics'])).map((e) => {
            'name': (e as Map)['topic'],
            'mastery_pct': e['mastery_pct'],
            'attempted': e['attempted'],
          }).toList();
      return {'notes': notes, 'topics': topics};
    case '/api/bootstrap':
      return {
        'facets': _facets(),
        'packs': [
          {'id': 1, 'pack_title': 'Kinematics mistakes', 'question_count': 12, 'total_marks': 58, 'theme': 'classic'},
          {'id': 2, 'pack_title': 'Rates of reaction — P2', 'question_count': 8, 'total_marks': 47, 'theme': 'classic'},
        ],
      };
    case '/api/topics':
      return {'topics': (_topics[q['subject']] ?? const []).map((t) => {'name': t}).toList()};
    case '/api/packs/draft':
      return {'pack': null};
    case '/api/packs/autofill-preview':
      return {'matched_count': 24, 'total_matching': 24, 'topic_counts': {}};
    case '/api/notifications/coach':
      return {'notifications': []};
    case '/static/exam_cards.json':
      // A slice of the website's exam cards (Physics and Chemistry).
      return jsonDecode(File('test/fixtures/exam_cards.json').readAsStringSync());
    case '/api/exam-cards/reviews':
      return {'reviews': {}};
  }
  return <String, dynamic>{};
}

http.Client _mock() => MockClient((req) async {
      final body = _route(req.url.path, req.url.queryParameters);
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });

Future<void> _loadFonts() async {
  Future<void> fam(String name, List<String> files) async {
    final l = FontLoader(name);
    for (final f in files) {
      l.addFont(rootBundle.load('assets/fonts/$f'));
    }
    await l.load();
  }

  await fam('Inter', ['Inter-Regular.ttf', 'Inter-Medium.ttf', 'Inter-SemiBold.ttf', 'Inter-Bold.ttf']);
  await fam('InterTight', ['InterTight-Medium.ttf', 'InterTight-SemiBold.ttf', 'InterTight-Bold.ttf']);
  await fam('JetBrainsMono', ['JetBrainsMono-Regular.ttf', 'JetBrainsMono-Medium.ttf', 'JetBrainsMono-SemiBold.ttf']);
  await fam('SourceSerif4', ['SourceSerif4-Regular.ttf', 'SourceSerif4-Italic.ttf', 'SourceSerif4-SemiBold.ttf', 'SourceSerif4-Bold.ttf']);
  // Roboto is Material's default; map it to Inter so stray default text is readable.
  await fam('Roboto', ['Inter-Regular.ttf', 'Inter-Medium.ttf', 'Inter-SemiBold.ttf', 'Inter-Bold.ttf']);
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) {
    final icons = File('$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) {
      final l = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(icons.readAsBytesSync().buffer)));
      await l.load();
    }
  }
}

AppState _state() => AppState()
  ..auth = AuthStatus.signedIn
  ..user = _user();

Widget _wrap(Widget child, AppState s, PPTheme theme) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: s),
        ChangeNotifierProvider.value(value: Updater()),
        ChangeNotifierProvider(create: (_) => NavController()),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(theme, accentFor(theme, 'clay')),
        home: child,
      ),
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 400));
  }
}

/// Prints what does not fit on this screen: cut text, words broken in the middle, targets too small for a finger.
void _fitAudit(WidgetTester tester, String name) {
  final screen = Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
  final seen = <String>{};
  void say(String what) {
    if (seen.add(what)) debugPrint('FIT $name: $what');
  }

  void text(RenderObject o) {
    if (o is RenderParagraph && o.attached && o.hasSize) {
      final r = MatrixUtils.transformRect(o.getTransformTo(null), Offset.zero & o.size);
      final t = o.text.toPlainText(includePlaceholders: false).trim();
      if (t.length > 1 && r.overlaps(screen) && t.codeUnits.any((c) => c > 32 && c < 0xE000)) {
        final short = t.length > 46 ? '${t.substring(0, 46)}…' : t;
        if (o.didExceedMaxLines) say('cut "$short" (${r.width.round()} wide)');
        if (o.getMinIntrinsicWidth(double.infinity) > o.size.width + 1) say('broken word "$short" (${r.width.round()} wide)');
      }
    }
    o.visitChildren(text);
  }

  text(tester.binding.rootElement!.findRenderObject()!);
  for (final e in find.byWidgetPredicate((w) => (w is GestureDetector && w.onTap != null) || (w is InkResponse && w.onTap != null)).hitTestable().evaluate()) {
    final box = e.renderObject;
    if (box is! RenderBox || !box.hasSize) continue;
    final r = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
    if (!r.overlaps(screen) || (r.width >= 43.5 && r.height >= 39.5)) continue;
    var label = '';
    void firstText(RenderObject o) {
      if (label.isEmpty && o is RenderParagraph) label = o.text.toPlainText(includePlaceholders: false);
      o.visitChildren(firstText);
    }

    firstText(box);
    say('small target ${r.width.round()}x${r.height.round()} "${label.trim()}" at ${r.left.round()},${r.top.round()}');
  }
}

Future<void> _shot(WidgetTester tester, String name) async {
  await _settle(tester);
  _fitAudit(tester, name);
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
  if (Platform.environment['PP_SHOTS_FAST'] != '1') await _scrollAudit(tester, name);
}

/// Drags the main vertical list from several points and reports any spot where
/// a one-finger drag does not scroll (a gesture swallowing the scroll).
Future<void> _scrollAudit(WidgetTester tester, String name) async {
  ScrollableState? main;
  for (final e in find.byType(Scrollable).hitTestable().evaluate()) {
    final st = (e as StatefulElement).state as ScrollableState;
    if (st.axisDirection != AxisDirection.down || !st.position.hasContentDimensions) continue;
    if (st.position.maxScrollExtent < 60) continue;
    if (main == null || st.position.viewportDimension > main.position.viewportDimension) main = st;
  }
  if (main == null) {
    debugPrint('SCROLL-AUDIT $name: no scrollable content');
    return;
  }
  final box = main.context.findRenderObject() as RenderBox;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  final pos = main.position;
  for (final fy in const [0.2, 0.4, 0.6, 0.8]) {
    for (final fx in const [0.2, 0.5, 0.85]) {
      final start = pos.pixels;
      if (start > pos.maxScrollExtent - 40) pos.jumpTo(0);
      final before = pos.pixels;
      final p = Offset(rect.left + rect.width * fx, rect.top + rect.height * fy);
      await tester.dragFrom(p, const Offset(0, -180));
      await tester.pump(const Duration(milliseconds: 400));
      final moved = pos.pixels - before;
      if (moved < 40) {
        final hit = HitTestResult();
        WidgetsBinding.instance.hitTestInView(hit, p, tester.view.viewId);
        final path = hit.path
            .map((e) => e.target)
            .whereType<RenderObject>()
            .map((r) => r.debugCreator?.toString().split('←').first.trim() ?? r.runtimeType.toString())
            .take(6)
            .join(' < ');
        debugPrint('SCROLL-BLOCK $name @(${fx.toStringAsFixed(2)},${fy.toStringAsFixed(2)}) moved=${moved.toStringAsFixed(0)} hit: $path');
      }
      pos.jumpTo(before);
      await tester.pump();
    }
  }
  pos.jumpTo(0);
  await tester.pump();
}

Future<void> _tapTooltip(WidgetTester tester, String text) async {
  final f = find.byTooltip(text);
  if (f.evaluate().isEmpty) return;
  await tester.tap(f.first, warnIfMissed: false);
  await _settle(tester);
}

Future<void> _tapText(WidgetTester tester, String text) async {
  final f = find.text(text);
  if (f.evaluate().isEmpty) return;
  await tester.tap(f.last, warnIfMissed: false);
  await _settle(tester);
}

void main() {
  final tmp = Directory.systemTemp.createTempSync('pp_shots');
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmp.path,
    );
  });

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await _loadFonts();
    Api.instance
      ..baseUrl = 'https://ibpaperpilot.onrender.com'
      ..testClient = _mock();
  });

  const phone = Size(412, 915);
  for (final (theme, scale, size) in [
    (PPTheme.light, 1.0, phone),
    (PPTheme.plum, 1.0, phone),
    (PPTheme.light, 1.3, phone),
    (PPTheme.light, 1.0, const Size(320, 640)),
    (PPTheme.light, 1.0, const Size(360, 740)),
    (PPTheme.light, 1.3, const Size(360, 740)),
    (PPTheme.light, 1.0, const Size(430, 932)),
    (PPTheme.light, 1.0, const Size(844, 390)),
    (PPTheme.light, 1.0, const Size(800, 1280)),
  ]) {
    final t = '${theme.name}${size == phone ? '' : '-${size.width.round()}'}${scale == 1.0 ? '' : '-big'}';
    testWidgets('screens · $t', (tester) async {
      debugDisableShadows = false;
      tester.view.physicalSize = size * 2.0;
      tester.view.devicePixelRatio = 2.0;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final s = _state();

      await tester.pumpWidget(_wrap(const LoginScreen(), AppState(), theme));
      await _shot(tester, '${t}_01_login');

      await tester.pumpWidget(_wrap(const AppShell(), s, theme));
      await _shot(tester, '${t}_02_today');
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -700), warnIfMissed: false);
      await _shot(tester, '${t}_03_today_scrolled');

      await _tapText(tester, 'Questions');
      await _shot(tester, '${t}_04_questions');
      await tester.tap(find.text('Filters').first);
      await _shot(tester, '${t}_04b_filters');
      for (var i = 0; i < 3; i++) {
        await tester.drag(find.byType(ListView).last, const Offset(0, -1200));
        await _settle(tester);
      }
      await _shot(tester, '${t}_04c_filters_end');
      await tester.tap(find.text('Show questions'));
      await _settle(tester);
      await _tapTooltip(tester, 'Pack builder');
      await _shot(tester, '${t}_06_packs');
      await _tapText(tester, 'Cards');
      await _shot(tester, '${t}_05_flashcards');
      // Tablets name the three shelves in the rail; phones have one Library tab.
      await tester.tap(find.text(find.text('Library').evaluate().isEmpty ? 'Notes' : 'Library').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/${t}_07_moving.png'));
      await _settle(tester);
      await _shot(tester, '${t}_07_notes');
      await _tapText(tester, 'Chemistry');
      await _shot(tester, '${t}_07b_notes_book');
      await _tapText(tester, 'Class');
      await _shot(tester, '${t}_07c_class');
      await _tapText(tester, 'Progress');
      await _shot(tester, '${t}_08_you');
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -700), warnIfMissed: false);
      await _shot(tester, '${t}_09_you_scrolled');

      await tester.drag(find.byType(Scrollable).first, const Offset(0, -700), warnIfMissed: false);
      await _shot(tester, '${t}_09b_you_map');
      final cell = find.text('A.1');
      if (cell.evaluate().isNotEmpty) {
        await tester.tap(cell.first, warnIfMissed: false);
        await _shot(tester, '${t}_09c_topic_sheet');
      }
      await tester.pumpWidget(const SizedBox()); // the sheet would stay open over the next screens

      await tester.pumpWidget(_wrap(const SettingsScreen(), s, theme));
      await _shot(tester, '${t}_10_settings');
      for (final x in SettingsSection.values) {
        await tester.pumpWidget(_wrap(SettingsScreen(key: ValueKey(x), section: x), s, theme));
        await _shot(tester, '${t}_10_settings_${x.name}');
      }
      await tester.pumpWidget(_wrap(const Scaffold(body: SafeArea(child: CourseworkScreen())), s, theme));
      await _shot(tester, '${t}_18_coursework');
      await tester.pumpWidget(_wrap(const Scaffold(body: SafeArea(child: LanguagesScreen())), s, theme));
      await _shot(tester, '${t}_19_languages');
      final book = find.byType(LanguageBook);
      if (book.evaluate().isNotEmpty) {
        await tester.tap(book.first);
        await _shot(tester, '${t}_19b_language_book');
      }
      await tester.pumpWidget(_wrap(const OfflineVaultPage(), s, theme));
      await _shot(tester, '${t}_11_offline');
      await tester.pumpWidget(_wrap(const NotificationsSettingsPage(), s, theme));
      await _shot(tester, '${t}_12_notifications');
      await tester.pumpWidget(_wrap(const StudyPlanPage(), s, theme));
      await _shot(tester, '${t}_13_study_plan');

      final qs = _qs.take(5).map((e) => Question(Map<String, dynamic>.of(e))).toList();
      DataBookletRegistry.instance.debugSeed(const {
        'booklets': {
          'physics': {'id': 'physics', 'subject_keywords': ['physics'], 'pages': 30, 'accent': '#2563EB', 'v': '1', 'url': '/x'},
        },
      });
      await tester.pumpWidget(_wrap(PracticeSession(title: 'Kinematics', questions: qs), s, theme));
      await _shot(tester, '${t}_14_question');
      await _tapText(tester, 'Show answer');
      await _tapText(tester, 'Markscheme');
      await _shot(tester, '${t}_15_question_answer');
      await _tapText(tester, 'Partly');
      await _shot(tester, '${t}_15b_question_marked');

      await tester.pumpWidget(_wrap(PracticeSession(title: '30-minute paper', questions: qs, timedMinutes: 30), s, theme));
      await _shot(tester, '${t}_16_timed');

      // the full-screen update page (Dec 2026)
      final up = Updater(currentBuildOverride: 10901)
        ..supportedAbis = const ['arm64-v8a']
        ..latest = UpdateInfo.fromJson({
          'version': '1.9.2',
          'build': 10902,
          'min_build': 0,
          'apk_url': 'https://example.test/PaperPilot-1.9.2.apk',
          'sha256': '',
          'size': 33000000,
          'notes': 'The lamp seal shows on every home screen now.\nUpdates open full screen.',
        });
      await tester.pumpWidget(MultiProvider(
        providers: [ChangeNotifierProvider.value(value: s), ChangeNotifierProvider<Updater>.value(value: up)],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(theme, accentFor(theme, 'clay')),
          home: UpdateScreen(onClose: () {}),
        ),
      ));
      await _shot(tester, '${t}_17_update');

      await tester.pumpWidget(const SizedBox());
      await _settle(tester);
      debugDisableShadows = true;
    }, skip: !_enabled);
  }

  // The experimental themes, one Today each.
  testWidgets('screens · experimental themes', (tester) async {
    debugDisableShadows = false;
    tester.view.physicalSize = const Size(412 * 2.0, 915 * 2.0);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    for (final th in PPTheme.experimental) {
      final s = _state()..theme = th;
      await tester.pumpWidget(_wrap(AppShell(key: ValueKey(th)), s, th));
      await _shot(tester, 'x_${th.name}');
    }
    await tester.pumpWidget(const SizedBox());
    await _settle(tester);
    debugDisableShadows = true;
  }, skip: !_enabled);

  // Tablet (landscape): the rail with every section and the wide layouts.
  testWidgets('screens · tablet', (tester) async {
    debugDisableShadows = false;
    tester.view.physicalSize = const Size(1280 * 2.0, 800 * 2.0);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final s = _state();
    await tester.pumpWidget(_wrap(const AppShell(), s, PPTheme.light));
    await _shot(tester, 'tablet_02_today');
    await _tapText(tester, 'Questions');
    await _shot(tester, 'tablet_04_questions');
    await _tapText(tester, 'Cards');
    await _shot(tester, 'tablet_05_cards');
    await _tapText(tester, 'Notes');
    await _shot(tester, 'tablet_07_notes');
    await _tapText(tester, 'Class');
    await _shot(tester, 'tablet_07c_class');
    await _tapText(tester, 'Progress');
    await _shot(tester, 'tablet_08_you');
    final tqs = _qs.take(5).map((e) => Question(Map<String, dynamic>.of(e))).toList();
    await tester.pumpWidget(_wrap(PracticeSession(title: 'Kinematics', questions: tqs), s, PPTheme.light));
    await _tapText(tester, 'Markscheme');
    await _shot(tester, 'tablet_14_question');
    await tester.pumpWidget(const SizedBox());
    await _settle(tester);
    debugDisableShadows = true;
  }, skip: !_enabled);
}
