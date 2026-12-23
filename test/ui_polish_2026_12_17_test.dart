import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_pack_sync.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/screens/cloud_offline_settings.dart';
import 'package:paperpilot/screens/notes_screen.dart';
import 'package:paperpilot/screens/packs_screen.dart';
import 'package:paperpilot/screens/question_card.dart';
import 'package:paperpilot/screens/question_pager.dart';
import 'package:paperpilot/screens/shell.dart';
import 'package:paperpilot/screens/today_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/brand_details.dart';
import 'package:paperpilot/widgets/lanterns.dart';
import 'package:paperpilot/widgets/common.dart';
import 'package:paperpilot/widgets/math_text.dart';
import 'package:paperpilot/widgets/subject_art.dart';

User _testUser() => User.fromJson({
      'id': 42,
      'username': 'kerem',
      'display_name': 'Kerem',
      'my_subjects': [
        {'subject': 'Physics', 'level': 'HL'},
        {'subject': 'Chemistry', 'level': 'HL'},
        {'subject': 'Mathematics: Analysis and Approaches', 'level': 'HL'},
      ],
    });

Widget _wrapApp(
  Widget child, {
  required AppState appState,
  NavController? nav,
  PPTheme theme = PPTheme.light,
  double textScale = 1.0,
  bool disableAnimations = false,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AppState>.value(value: appState),
      ChangeNotifierProvider<Updater>(create: (_) => Updater()),
      if (nav != null) ChangeNotifierProvider<NavController>.value(value: nav),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(theme, accentFor(theme, 'clay')),
      builder: (ctx, w) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: disableAnimations,
        ),
        child: w!,
      ),
      home: child,
    ),
  );
}

Future<List<FlutterErrorDetails>> _captureFlutterErrors(
  WidgetTester tester,
  Future<void> Function() body,
) async {
  final errors = <FlutterErrorDetails>[];
  final prev = FlutterError.onError;
  FlutterError.onError = (details) {
    errors.add(details);
  };
  try {
    await body();
  } finally {
    FlutterError.onError = prev;
  }
  return errors;
}

void _setPhoneViewport(WidgetTester tester, {Size size = const Size(360, 800)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  final tmpDir = Directory.systemTemp.createTempSync('pp_ui_polish_test');
  tearDownAll(() {
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmpDir.path,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('org.paperpilot/device_power'),
      (call) async => {'metered': false, 'cellular': false},
    );
    Api.instance
      ..baseUrl = 'https://ibpaperpilot.onrender.com'
      ..testClient = MockClient((req) async {
      final path = req.url.path;
      Object body = <String, dynamic>{};
      if (path == '/api/home') {
        body = {
          'streak': {'current': 0, 'best': 14, 'daily_goal_questions': 8, 'today_distinct_questions': 3},
          'subject_cards': [
            {'subject': 'Physics', 'level': 'HL', 'attempted': 12, 'total_questions': 40, 'mastery_pct': 72.0},
            {'subject': 'Chemistry', 'level': 'HL', 'attempted': 8, 'total_questions': 30, 'mastery_pct': 60.0},
          ],
        };
      } else if (path == '/api/study-plan') {
        body = {
          'enabled': true,
          'today_schedule': [
            {'subject': 'Physics', 'topic': 'A.1 Kinematics', 'allocated_minutes': 20, 'done': true},
            {'subject': 'Physics', 'topic': 'A.2 Forces and momentum', 'allocated_minutes': 20, 'done': false},
          ],
        };
      } else if (path == '/api/notes') {
        body = {
          'notes': [
            {
              'id': 1,
              'note_key': 'n1',
              'subject_name': 'IB Chemistry',
              'level': 'HL',
              'unit_name': 'Theme A: Space, time and motion',
              'syllabus_code': 'A.1',
              'title': 'Structure 1.4 Counting particles by mass',
              'topic': 'Structure 1.4 Counting particles by mass',
              'has_pdf': true,
              'page_count': 11,
            },
          ],
          'topics': [],
        };
      } else if (path == '/api/bank') {
        body = {
          'questions': [],
          'total': 24,
          'total_matching': 24,
          'total_pages': 2,
          'page': 1,
          'facets': {
            'subjects': [
              {'name': 'Physics', 'count': 12, 'topics': [{'name': 'A.1 Kinematics', 'count': 12}]},
            ],
            'topics': [{'name': 'A.1 Kinematics', 'subject': 'Physics', 'count': 12}],
            'papers': [{'name': '1A', 'count': 12}],
            'statuses': {'correct': 4, 'partial': 2, 'wrong': 2, 'unseen': 4},
          },
        };
      } else if (path == '/api/packs') {
        body = {
          'packs': [
            {'id': 1, 'name': 'Kinematics mistakes', 'question_count': 12},
            {'id': 2, 'name': 'Rates of reaction — P2', 'question_count': 8},
          ],
        };
      }
      return http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
  });

  tearDown(() {
    OfflineVaultSync.instance.meta = const OfflineVaultMeta();
  });

  testWidgets('A-002: wide inline math in MathText does not overflow at 360x800 (1.0x and 1.3x)', (tester) async {
    _setPhoneViewport(tester);
    final s = AppState()
      ..auth = AuthStatus.signedIn
      ..user = _testUser();
    addTearDown(s.dispose);

    const wideFormula =
        r'Use $v^2 = u^2 + 2as \Rightarrow s = \frac{144}{19.62} = 7.34\text{ m}$ and $x + 1$.';

    for (final scale in [1.0, 1.3, 2.0]) {
      final errors = await _captureFlutterErrors(tester, () async {
        await tester.pumpWidget(_wrapApp(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: Builder(
                builder: (ctx) => MathText(
                  wideFormula,
                  style: PPType.serif(ctx, size: 17),
                ),
              ),
            ),
          ),
          appState: s,
          textScale: scale,
        ));
        await tester.pump();
      });
      expect(errors, isEmpty, reason: 'Unexpected FlutterError at scale $scale: $errors');
      expect(find.byType(SingleChildScrollView), findsAtLeastNWidgets(2));
    }
  });

  testWidgets('A-003: OfflineDownloadsScreen has no overflow at 360x800 (1.0x and 1.3x)', (tester) async {
    _setPhoneViewport(tester);
    final s = AppState()
      ..auth = AuthStatus.signedIn
      ..user = _testUser();
    addTearDown(s.dispose);

    OfflineVaultSync.instance.meta = OfflineVaultMeta(
      downloadedAt: DateTime(2026, 12, 16),
      questionCount: 420,
      noteCount: 28,
      pdfCount: 28,
      mediaCount: 95,
      conceptCount: 140,
      complete: false,
      pinnedSubjects: const ['Physics', 'Chemistry'],
    );

    for (final scale in [1.0, 1.3, 2.0]) {
      final errors = await _captureFlutterErrors(tester, () async {
        await tester.pumpWidget(_wrapApp(
          const OfflineVaultPage(),
          appState: s,
          theme: PPTheme.midnight,
          textScale: scale,
        ));
        await tester.pump(const Duration(milliseconds: 50));
      });
      expect(errors, isEmpty, reason: 'Unexpected FlutterError at scale $scale: $errors');
    }
  });

  testWidgets('A-005: PPType.serif and PPType.mono include Inter fontFamilyFallback', (tester) async {
    late TextStyle serifStyle;
    late TextStyle monoStyle;
    final s = AppState();
    addTearDown(s.dispose);

    await tester.pumpWidget(_wrapApp(
      Builder(builder: (ctx) {
        serifStyle = PPType.serif(ctx);
        monoStyle = PPType.mono(ctx);
        return const SizedBox.shrink();
      }),
      appState: s,
    ));

    expect(serifStyle.fontFamilyFallback, contains('Inter'));
    expect(monoStyle.fontFamilyFallback, contains('Inter'));
  });

  testWidgets('A-009: NotesScreen separates unit title from count and keeps SubjectBanner above Read next', (tester) async {
    _setPhoneViewport(tester);
    final s = AppState()
      ..auth = AuthStatus.signedIn
      ..user = _testUser();
    final nav = NavController()..go(2);
    addTearDown(() {
      nav.dispose();
      s.dispose();
    });

    for (final scale in [1.0, 1.3, 2.0]) {
      final errors = await _captureFlutterErrors(tester, () async {
        await tester.pumpWidget(_wrapApp(
          const Scaffold(body: NotesScreen()),
          appState: s,
          nav: nav,
          textScale: scale,
        ));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        // Notes opens on the library (1.9.0): open the Chemistry book to see its shelf.
        if (find.text('Theme A: Space, time and motion').evaluate().isEmpty && find.text('Chemistry').evaluate().isNotEmpty) {
          await tester.tap(find.text('Chemistry').first);
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
        }
      });
      expect(errors, isEmpty, reason: 'Unexpected FlutterError at scale $scale: $errors');

      if (scale == 1.0) {
        final titleRect = tester.getRect(find.text('Theme A: Space, time and motion'));
        final countRect = tester.getRect(find.text('0 of 1 opened'));
        expect(countRect.left - titleRect.right, greaterThanOrEqualTo(8.0));

        final bannerRect = tester.getRect(find.byType(SubjectBanner).first);
        final readNextRect = tester.getRect(find.text('Read next'));
        expect(bannerRect.bottom, lessThanOrEqualTo(readNextRect.top));
      }
    }
  });

  testWidgets('A-010: PacksScreen stepper − / + glyphs are vertically centered with count', (tester) async {
    _setPhoneViewport(tester);
    final s = AppState()
      ..auth = AuthStatus.signedIn
      ..user = _testUser();
    final nav = NavController()..goPractice(2);
    addTearDown(() {
      nav.dispose();
      s.dispose();
    });

    for (final scale in [1.0, 1.3, 2.0]) {
      final errors = await _captureFlutterErrors(tester, () async {
        await tester.pumpWidget(_wrapApp(
          const Scaffold(body: PacksScreen()),
          appState: s,
          nav: nav,
          textScale: scale,
        ));
        await tester.pump(const Duration(milliseconds: 100));
      });
      expect(errors, isEmpty, reason: 'Unexpected FlutterError at scale $scale: $errors');

      final minusBtnFinder = find.ancestor(of: find.text('−'), matching: find.byType(IconButton)).first;
      final minusBtn = tester.widget<IconButton>(minusBtnFinder);
      final stepperContainerFinder = find.ancestor(of: minusBtnFinder, matching: find.byType(Container)).first;
      final minusBtnRect = tester.getRect(minusBtnFinder);
      final minusTextRect = tester.getRect(find.text('−'));
      final containerRect = tester.getRect(stepperContainerFinder);
      expect(minusBtn.padding, equals(EdgeInsets.zero));
      expect(minusBtnRect.height, lessThanOrEqualTo(containerRect.height));
      expect(minusTextRect.top, greaterThanOrEqualTo(containerRect.top));
      expect(minusTextRect.bottom, lessThanOrEqualTo(containerRect.bottom));

      final minusCenter = tester.getCenter(find.text('−')).dy;
      final countCenter = tester.getCenter(find.text('10')).dy;
      final plusCenter = tester.getCenter(find.text('+')).dy;
      expect((minusCenter - countCenter).abs(), lessThanOrEqualTo(2.0));
      expect((plusCenter - countCenter).abs(), lessThanOrEqualTo(2.0));
    }
  });

  testWidgets('A-011: QuestionPager header buttons have an opaque surface over SubjectBanner', (tester) async {
    _setPhoneViewport(tester);
    final s = AppState()
      ..auth = AuthStatus.signedIn
      ..user = _testUser();
    addTearDown(s.dispose);

    final qs = [
      Question({
        'id': 1,
        'subject_name': 'Physics',
        'topic': 'A.1 Kinematics',
        'paper': '1B',
        'level': 'HL',
        'marks': 5,
        'question_text': 'A ball is thrown vertically upwards at 12 m s⁻¹.',
        'answer_text': 'Use \$v^2 = u^2 - 2gh\$.',
      }),
      Question({
        'id': 2,
        'subject_name': 'Physics',
        'topic': 'A.2 Forces',
        'paper': '2',
        'level': 'HL',
        'marks': 4,
        'question_text': 'State Newton\'s second law.',
        'answer_text': 'F = ma.',
      }),
    ];

    for (final scale in [1.0, 1.3, 2.0]) {
      final errors = await _captureFlutterErrors(tester, () async {
        await tester.pumpWidget(_wrapApp(
          Scaffold(body: QuestionPager(questions: qs, onClose: () {})),
          appState: s,
          theme: PPTheme.light,
          textScale: scale,
        ));
        await tester.pump(const Duration(milliseconds: 50));
      });
      expect(errors, isEmpty, reason: 'Unexpected FlutterError at scale $scale: $errors');

      final timerContainer = tester.widget<Container>(
        find.ancestor(of: find.text('Timer'), matching: find.byType(Container)).first,
      );
      final timerDeco = timerContainer.decoration as BoxDecoration;
      expect(timerDeco.color, isNotNull);
      expect(timerDeco.color!.a, greaterThan(0.5));

      final pagerBox = tester.widget<DecoratedBox>(
        find.ancestor(of: find.text('1 / 2'), matching: find.byType(DecoratedBox)).first,
      );
      final pagerDeco = pagerBox.decoration as BoxDecoration;
      expect(pagerDeco.color, isNotNull);
      expect(pagerDeco.color!.a, greaterThan(0.5));
    }
  });

  testWidgets('A-012: QuestionCard _markBtn grows without overflow at large text scale', (tester) async {
    _setPhoneViewport(tester);
    final s = AppState()
      ..auth = AuthStatus.signedIn
      ..user = _testUser();
    addTearDown(s.dispose);

    final q = Question({
      'id': 10,
      'subject_name': 'Physics',
      'topic': 'A.1 Kinematics',
      'paper': '2',
      'level': 'HL',
      'marks': 5,
      'question_text': 'Determine the maximum height reached.',
      'answer_text': 'Use \$v^2 = u^2 - 2gh\$.',
    });

    for (final scale in [1.0, 1.3, 2.0]) {
      final errors = await _captureFlutterErrors(tester, () async {
        await tester.pumpWidget(_wrapApp(
          Scaffold(body: QuestionCard(key: ValueKey('qc_$scale'), q: q, number: 1, paged: true)),
          appState: s,
          textScale: scale,
        ));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(find.text('Markscheme'));
        await tester.pump(const Duration(milliseconds: 100));
      });
      expect(errors, isEmpty, reason: 'Unexpected FlutterError at scale $scale: $errors');
    }
  });

  testWidgets('A-013: MessageView scrolls cleanly when height is tight or text scale is large', (tester) async {
    _setPhoneViewport(tester);
    final s = AppState();
    addTearDown(s.dispose);

    for (final scale in [1.0, 1.3, 2.0]) {
      final errors = await _captureFlutterErrors(tester, () async {
        await tester.pumpWidget(_wrapApp(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                height: 120,
                child: MessageView(
                  title: "Couldn't load cards",
                  body: 'Server unavailable (503) — offline simulation with a longer explanation message.',
                  actionLabel: 'Try again',
                  onAction: () {},
                ),
              ),
            ),
          ),
          appState: s,
          textScale: scale,
        ));
        await tester.pump();
      });
      expect(errors, isEmpty, reason: 'Unexpected FlutterError at scale $scale: $errors');
      expect(find.byType(SingleChildScrollView), findsOneWidget);
    }
  });

  testWidgets('A-014: TodayScreen _subjectsPanel scales height with text scale without overflow', (tester) async {
    _setPhoneViewport(tester);
    final s = AppState()
      ..auth = AuthStatus.signedIn
      ..user = _testUser();
    final nav = NavController();
    addTearDown(() {
      nav.dispose();
      s.dispose();
    });

    double? heightAt13;
    for (final scale in [1.0, 1.3, 2.0]) {
      final errors = await _captureFlutterErrors(tester, () async {
        await tester.pumpWidget(_wrapApp(
          Scaffold(body: TodayScreen(key: ValueKey('today_$scale'))),
          appState: s,
          nav: nav,
          textScale: scale,
        ));
        for (var i = 0; i < 3; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.drag(find.byType(ListView).first, const Offset(0, -500));
        await tester.pump(const Duration(milliseconds: 100));
      });
      expect(errors, isEmpty, reason: 'Unexpected FlutterError at scale $scale: $errors');

      if (scale == 1.3) {
        final horizList = find.byWidgetPredicate(
          (w) => w is ListView && w.scrollDirection == Axis.horizontal,
        );
        expect(horizList, findsOneWidget);
        heightAt13 = tester.getSize(horizList).height;
      }
    }
    expect(heightAt13, greaterThan(176.0));
  });

  testWidgets('Today cards-due tile uses exam_cards_due like the Cards screen, web and iOS', (tester) async {
    _setPhoneViewport(tester);
    final s = AppState()
      ..auth = AuthStatus.signedIn
      ..user = _testUser();
    final nav = NavController();
    addTearDown(() {
      nav.dispose();
      s.dispose();
    });
    Api.instance.testClient = MockClient((req) async {
      if (req.url.path == '/api/home') {
        return http.Response(jsonEncode({
          'streak': {'current': 0, 'best': 1, 'daily_goal_questions': 8, 'today_distinct_questions': 0},
          'subject_cards': [],
          'totals': {'exam_cards_due': 37, 'cards_due': 99},
        }), 200, headers: {'content-type': 'application/json'});
      }
      return http.Response('{}', 200, headers: {'content-type': 'application/json'});
    });
    await tester.pumpWidget(_wrapApp(Scaffold(body: TodayScreen()), appState: s, nav: nav));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('37', skipOffstage: false), findsWidgets);
    expect(find.text('99', skipOffstage: false), findsNothing);
  });

  testWidgets('A-015: AppShell bottom nav scales labels cleanly without fade clipping', (tester) async {
    _setPhoneViewport(tester);
    final s = AppState()
      ..auth = AuthStatus.signedIn
      ..user = _testUser();
    addTearDown(s.dispose);

    for (final scale in [1.0, 1.3, 2.0]) {
      final errors = await _captureFlutterErrors(tester, () async {
        await tester.pumpWidget(_wrapApp(
          const AppShell(),
          appState: s,
          textScale: scale,
        ));
        await tester.pump(const Duration(milliseconds: 100));
      });
      expect(errors, isEmpty, reason: 'Unexpected FlutterError at scale $scale: $errors');

      final practiceFitted = find.ancestor(
        of: find.text('Questions'),
        matching: find.byType(FittedBox),
      );
      expect(practiceFitted, findsOneWidget);

      if (scale == 1.0) {
        final avatarBottom = tester.getRect(find.byType(AvatarCircle)).bottom;
        final youTop = tester.getRect(find.text('Progress')).top;
        expect(avatarBottom, lessThanOrEqualTo(youTop));
      }
    }
  });

  testWidgets('A-016: SplitFlap renders bordered tiles in dark mode and keeps light mode unchanged', (tester) async {
    _setPhoneViewport(tester);
    final s = AppState();
    addTearDown(s.dispose);

    await tester.pumpWidget(_wrapApp(
      const Scaffold(body: Center(child: SplitFlap('SIGN IN'))),
      appState: s,
      theme: PPTheme.midnight,
      disableAnimations: true,
    ));
    await tester.pump();

    final darkContainers = tester.widgetList<Container>(find.descendant(
      of: find.byType(SplitFlap),
      matching: find.byType(Container),
    ));
    final borderedDark = darkContainers.where((c) {
      final d = c.decoration;
      return d is BoxDecoration && d.border != null;
    });
    expect(borderedDark.length, equals('SIGN IN'.length));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pumpWidget(_wrapApp(
      const Scaffold(body: Center(child: SplitFlap('SIGN IN'))),
      appState: s,
      theme: PPTheme.light,
      disableAnimations: true,
    ));
    await tester.pump();

    final lightContainers = tester.widgetList<Container>(find.descendant(
      of: find.byType(SplitFlap),
      matching: find.byType(Container),
    ));
    final borderedLight = lightContainers.where((c) {
      final d = c.decoration;
      return d is BoxDecoration && d.border != null;
    });
    expect(borderedLight, isEmpty);
  });

  testWidgets('A-017: Today\'s lantern string does not tick with disableAnimations or in inactive tab', (tester) async {
    _setPhoneViewport(tester);
    final s = AppState()
      ..auth = AuthStatus.signedIn
      ..user = _testUser();
    addTearDown(s.dispose);

    // 1. disableAnimations = true -> _AnimatedFlightPath mounts and schedules zero frames
    await tester.pumpWidget(_wrapApp(
      const AppShell(),
      appState: s,
      theme: PPTheme.midnight,
      disableAnimations: true,
    ));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    // Scroll down so the Today's plan card containing _AnimatedFlightPath is built.
    await tester.drag(find.byType(ListView).first, const Offset(0, -400));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
    expect(
      find.byWidgetPredicate((w) => w is CustomPaint && w.painter is LanternRopePainter),
      findsOneWidget,
    );
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.binding.transientCallbackCount, equals(0));

    // 2. Active tab switches away from Today -> TodayScreen TickerMode is disabled
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pumpWidget(_wrapApp(
      const AppShell(),
      appState: s,
      theme: PPTheme.midnight,
      disableAnimations: false,
    ));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('Progress'));
    await tester.pump(const Duration(milliseconds: 300));
    final todayEl = tester.element(find.byType(TodayScreen, skipOffstage: false));
    expect(TickerMode.valuesOf(todayEl).enabled, isFalse);
  });

  testWidgets('A-018: PacksScreen list includes bottom clearance and ActionBar top border', (tester) async {
    _setPhoneViewport(tester);
    final s = AppState()
      ..auth = AuthStatus.signedIn
      ..user = _testUser();
    addTearDown(s.dispose);

    for (final scale in [1.0, 1.3, 2.0]) {
      final errors = await _captureFlutterErrors(tester, () async {
        await tester.pumpWidget(_wrapApp(
          const AppShell(),
          appState: s,
          textScale: scale,
        ));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.text('Questions'));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.byTooltip('Pack builder'));
        await tester.pump(const Duration(milliseconds: 100));
      });
      expect(errors, isEmpty, reason: 'Unexpected FlutterError at scale $scale: $errors');

      final packsList = tester.widget<ListView>(
        find.descendant(of: find.byType(PacksScreen), matching: find.byType(ListView)).first,
      );
      final pad = packsList.padding as EdgeInsets;
      expect(pad.bottom, greaterThan(60.0));

      final actionBar = tester.widget<ActionBar>(
        find.descendant(of: find.byType(PacksScreen), matching: find.byType(ActionBar)).first,
      );
      expect(actionBar.border, isTrue);
    }
  });
}
