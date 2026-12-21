import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/core/zk_crypto.dart';
import 'package:paperpilot/screens/login_screen.dart';
import 'package:paperpilot/screens/question_card.dart';
import 'package:paperpilot/screens/shell.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/motion.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/brand_details.dart';
import 'package:paperpilot/widgets/lanterns.dart';
import 'package:paperpilot/widgets/icons.dart';

User _motionTestUser() => User.fromJson({
      'id': 42,
      'username': 'kerem',
      'display_name': 'Kerem',
      'my_subjects': [
        {'subject': 'Physics', 'level': 'HL'},
        {'subject': 'Chemistry', 'level': 'HL'},
      ],
    });

http.Response _motionMockRespond(http.Request req) {
  final u = _motionTestUser();
  Object body = <String, dynamic>{};
  switch (req.url.path) {
    case '/api/home':
      body = {
        'user': u.raw,
        'streak': {'current': 6, 'best': 14, 'daily_goal_questions': 8, 'today_distinct_questions': 3},
        'totals': {'attempted': 12, 'correct': 9, 'mistakes': 3, 'due_cards': 4},
        'subject_cards': [
          {'subject': 'Physics', 'level': 'HL', 'attempted': 6, 'total': 20, 'mastery_pct': 75},
          {'subject': 'Chemistry', 'level': 'HL', 'attempted': 4, 'total': 16, 'mastery_pct': 60},
        ],
        'calendar': [],
      };
      break;
    case '/api/study-plan':
      body = {'enabled': false, 'today_schedule': [], 'exam_calendar': []};
      break;
    case '/api/announcements':
      body = {'announcements': []};
      break;
    case '/api/bank':
      body = {
        'questions': [
          {
            'id': 1001,
            'db_id': 1001,
            'subject_name': 'Physics',
            'level': 'HL',
            'topic': 'A.1 Kinematics',
            'paper': '2',
            'year': 2024,
            'session': 'May',
            'marks': 5,
            'question_text': 'A ball is thrown upwards at 12 m s⁻¹.',
            'answer_text': 'Use v^2 = u^2 - 2gh.',
            'mastery_status': 'unseen',
          }
        ],
        'total': 1,
        'total_matching': 1,
        'total_pages': 1,
        'page': 1,
        'facets': {
          'subjects': [
            {
              'name': 'Physics',
              'count': 12,
              'topics': [
                {'name': 'A.1 Kinematics', 'count': 6},
              ]
            }
          ],
          'topics': [
            {'name': 'A.1 Kinematics', 'subject': 'Physics', 'count': 6}
          ],
          'papers': [
            {'name': '2', 'count': 12}
          ],
          'statuses': {'correct': 4, 'partial': 2, 'wrong': 1, 'unseen': 5},
        },
      };
      break;
    case '/api/concept-cards':
      body = {
        'cards': [
          {
            'card_id': 'c1',
            'subject_name': 'Physics',
            'topic': 'A.1 Kinematics',
            'front_text': 'Define acceleration.',
            'back_text': 'Rate of change of velocity.',
            'status': 'due',
          }
        ],
        'due_count': 1,
        'deck_sources': [],
        'total': 1,
      };
      break;
    case '/api/notes':
      body = {
        'notes': [
          {
            'id': 1,
            'note_key': 'n1',
            'subject_name': 'Physics',
            'level': 'HL',
            'unit_name': 'Theme A',
            'syllabus_code': 'A.1',
            'title': 'Kinematics',
            'topic': 'A.1 Kinematics',
            'has_pdf': true,
            'page_count': 8,
          }
        ],
        'topics': [],
      };
      break;
    case '/api/bootstrap':
      body = {'facets': {}, 'subject_choices': ['Physics', 'Chemistry'], 'packs': []};
      break;
    case '/api/analytics':
      body = {
        'facets': {
          'statuses': {'correct': 4, 'partial': 2, 'wrong': 1, 'unseen': 5},
          'overall_mastery_pct': 68.0,
        },
        'analytics': [],
        'recommendations': [],
        'top_error_tags': [],
        'sessions': [],
      };
      break;
    case '/api/packs/draft':
      body = {'pack': null};
      break;
    case '/api/packs/autofill-preview':
      body = {'matched_count': 12, 'total_matching': 12, 'topic_counts': {}};
      break;
    default:
      body = {};
  }
  return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
}

void _expectRectClose(Rect actual, Rect expected, {double tol = 0.5, String? reason}) {
  expect(actual.left, closeTo(expected.left, tol), reason: '$reason left');
  expect(actual.top, closeTo(expected.top, tol), reason: '$reason top');
  expect(actual.right, closeTo(expected.right, tol), reason: '$reason right');
  expect(actual.bottom, closeTo(expected.bottom, tol), reason: '$reason bottom');
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Api.instance
      ..baseUrl = 'https://ibpaperpilot.onrender.com'
      ..testClient = MockClient((req) async => _motionMockRespond(req));
  });

  group('Motion tokens & reduced motion', () {
    test('PPMotion duration, curve, pressScale, and theme transition tokens match web', () {
      expect(PPMotion.instant, const Duration(milliseconds: 80));
      expect(PPMotion.short, const Duration(milliseconds: 150));
      expect(PPMotion.medium, const Duration(milliseconds: 240));
      expect(PPMotion.long, const Duration(milliseconds: 360));
      expect(PPMotion.hero, const Duration(milliseconds: 550));

      expect(PPMotion.easeOut, const Cubic(0.22, 1.0, 0.36, 1.0));
      expect(PPMotion.easeInOut, const Cubic(0.45, 0.0, 0.2, 1.0));
      expect(PPMotion.spring, const Cubic(0.34, 1.32, 0.64, 1.0));
      expect(PPMotion.pressScale, 0.98);

      final theme = buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay'));
      expect(theme.pageTransitionsTheme.builders[TargetPlatform.android], isA<PredictiveBackPageTransitionsBuilder>());
      expect(theme.pageTransitionsTheme.builders[TargetPlatform.iOS], isA<CupertinoPageTransitionsBuilder>());
    });

    testWidgets('PPMotion.of and sheetStyle return zero/noAnimation when disableAnimations is true', (tester) async {
      Duration? dShortOff, dMedOff, dLongOff, dHeroOff;
      Duration? dShortOn, dMedOn, dLongOn, dHeroOn;
      AnimationStyle? sheetOff, sheetOn;

      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(disableAnimations: false),
        child: Builder(builder: (ctx) {
          dShortOff = PPMotion.of(ctx, PPMotion.short);
          dMedOff = PPMotion.of(ctx, PPMotion.medium);
          dLongOff = PPMotion.of(ctx, PPMotion.long);
          dHeroOff = PPMotion.of(ctx, PPMotion.hero);
          sheetOff = PPMotion.sheetStyle(ctx);
          return const SizedBox.shrink();
        }),
      ));
      expect(dShortOff, PPMotion.short);
      expect(dMedOff, PPMotion.medium);
      expect(dLongOff, PPMotion.long);
      expect(dHeroOff, PPMotion.hero);
      expect(sheetOff?.duration, PPMotion.long);
      expect(sheetOff?.reverseDuration, PPMotion.medium);
      expect(sheetOff?.curve, PPMotion.easeOut);

      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Builder(builder: (ctx) {
          dShortOn = PPMotion.of(ctx, PPMotion.short);
          dMedOn = PPMotion.of(ctx, PPMotion.medium);
          dLongOn = PPMotion.of(ctx, PPMotion.long);
          dHeroOn = PPMotion.of(ctx, PPMotion.hero);
          sheetOn = PPMotion.sheetStyle(ctx);
          return const SizedBox.shrink();
        }),
      ));
      expect(dShortOn, Duration.zero);
      expect(dMedOn, Duration.zero);
      expect(dLongOn, Duration.zero);
      expect(dHeroOn, Duration.zero);
      expect(sheetOn, AnimationStyle.noAnimation);
    });

    testWidgets('PPPressable scales to 0.98 on press and disables scaling under reduced motion', (tester) async {
      await tester.pumpWidget(const Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(disableAnimations: false),
          child: Center(
            child: PPPressable(
              child: SizedBox(width: 120, height: 60, child: Text('Card')),
            ),
          ),
        ),
      ));

      expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1.0);
      final g = await tester.startGesture(tester.getCenter(find.text('Card')));
      await tester.pump();
      expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, PPMotion.pressScale);
      await g.up();
      await tester.pump();
      expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1.0);

      // Under reduced motion, PPPressable returns child directly without AnimatedScale.
      await tester.pumpWidget(const Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Center(
            child: PPPressable(
              child: SizedBox(width: 120, height: 60, child: Text('Card')),
            ),
          ),
        ),
      ));
      expect(find.byType(AnimatedScale), findsNothing);
    });
  });

  group('A-020: FadeTransition & RepaintBoundary & reduced-motion tickers', () {
    testWidgets('Animated brand CustomPaints are wrapped in RepaintBoundary and StreakFlame halts on reduced motion',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: Column(children: [
            const StreakFlame(state: 'active', accent: Colors.orange, off: Colors.grey),
            const RunwayProgress(done: 2, total: 4),
            IncenseClock(
              started: DateTime(2026, 12, 17, 9, 0),
              length: const Duration(minutes: 30),
              elapsed: const Duration(minutes: 10),
            ),
            const HoldingPattern(height: 60),
          ]),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 50));

      for (final widgetType in [StreakFlame, RunwayProgress, IncenseClock, HoldingPattern]) {
        expect(
          find.descendant(of: find.byType(widgetType), matching: find.byType(RepaintBoundary)),
          findsWidgets,
          reason: '$widgetType should isolate its animated CustomPaint in a RepaintBoundary',
        );
      }
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('notebookOpenRoute uses FadeTransition (not Opacity) during animation', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
        home: Builder(builder: (ctx) {
          return Scaffold(
            body: ElevatedButton(
              onPressed: () {
                Navigator.of(ctx).push(notebookOpenRoute<void>(
                  builder: (_) => const Scaffold(body: Text('Reader')),
                  from: const Rect.fromLTWH(20, 40, 120, 160),
                  cover: Colors.brown,
                  page: Colors.white,
                ));
              },
              child: const Text('Open'),
            ),
          );
        }),
      ));
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(find.byType(FadeTransition), findsWidgets);
      expect(find.byType(Opacity), findsNothing);
    });
  });

  group('A-008: ZkCrypto.derivePasswordKek off UI isolate & byte-identical', () {
    test('derivePasswordKek matches reference PBKDF2+HKDF byte-for-byte and does not stall UI isolate', () async {
      final salt = Uint8List.fromList(List.generate(16, (i) => i + 1));

      // 1. Low-iteration direct reference verification
      final lowParams = {'alg': 'PBKDF2-SHA256', 'iterations': 1000, 'dkLen': 32};
      final directPbkdf2 = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: 1000, bits: 256);
      final directSeedKey = await directPbkdf2.deriveKey(
        secretKey: SecretKey(utf8.encode('TestPass123!')),
        nonce: salt,
      );
      final directSeed = Uint8List.fromList(await directSeedKey.extractBytes());
      final expectedLow = await ZkCrypto.hkdfExpand(directSeed, 'pp-kek-pw-v1', salt: salt);
      final actualLow = await ZkCrypto.derivePasswordKek('TestPass123!', salt, lowParams);
      expect(actualLow, orderedEquals(expectedLow));

      // 2. Full 600,000-iteration byte-identity against base 73faf71 golden vector + UI isolate responsiveness
      int ticks2ms = 0;
      int maxGapMs = 0;
      final gapSw = Stopwatch()..start();
      final sw = Stopwatch()..start();
      final timer = Timer.periodic(const Duration(milliseconds: 2), (_) {
        ticks2ms++;
        final g = gapSw.elapsedMilliseconds;
        if (g > maxGapMs) maxGapMs = g;
        gapSw.reset();
      });
      final kek = await ZkCrypto.derivePasswordKek('TestPass123!', salt, ZkCrypto.defaultKdfParams);
      sw.stop();
      timer.cancel();

      expect(base64Encode(kek), 'y2ZdhQEu9r4eN78niG5UAvOHvUDAL3J7QDGr7NbGxFQ=');
      final ticksPerSec = ticks2ms * 1000.0 / (sw.elapsedMilliseconds == 0 ? 1 : sw.elapsedMilliseconds);
      expect(ticksPerSec, greaterThan(380), reason: 'UI isolate 2ms timer starved during PBKDF2 ($ticksPerSec ticks/s)');
      expect(maxGapMs, lessThan(15), reason: 'UI isolate stalled for ${maxGapMs}ms during PBKDF2');
    });
  });

  group('A-007: Narrowed rebuild counts', () {
    testWidgets('togglePack does not rebuild unrelated tabs or QuestionCards', (tester) async {
      final s = AppState()
        ..auth = AuthStatus.signedIn
        ..user = _motionTestUser();

      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: s),
          ChangeNotifierProvider.value(value: Updater()),
        ],
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: const AppShell(),
        ),
      ));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 200));
      }

      final rebuilt = <String>[];
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
        rebuilt.add(e.widget.runtimeType.toString());
      };
      final q = Question({'id': 999, 'subject_name': 'Physics', 'topic': 'A.1 Kinematics', 'marks': 4});
      s.togglePack(q);
      await tester.pump();
      debugOnRebuildDirtyWidget = prevHook;

      final rebuiltScreens = rebuilt.where((w) => w.endsWith('Screen') || w.contains('AppShell')).toSet();
      expect(rebuiltScreens, isNot(contains('AppShell')));
      expect(rebuiltScreens, isNot(contains('TodayScreen')));
      expect(rebuiltScreens, isNot(contains('PracticeScreen')));
      expect(rebuiltScreens, isNot(contains('NotesScreen')));
      expect(rebuiltScreens, isNot(contains('YouScreen')));
      expect(rebuilt.length, lessThan(700), reason: 'Base 73faf71 rebuilt 1492 elements');

      // QuestionCard should not rebuild on unrelated togglePack
      final q1 = Question({'id': 101, 'subject_name': 'Physics', 'topic': 'A.1', 'question_text': 'Q1', 'marks': 3});
      final q2 = Question({'id': 102, 'subject_name': 'Physics', 'topic': 'A.1', 'question_text': 'Q2', 'marks': 4});
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: s),
          ChangeNotifierProvider.value(value: Updater()),
        ],
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: Scaffold(
            body: ListView(children: [
              QuestionCard(q: q1, paged: false),
              QuestionCard(q: q2, paged: false),
            ]),
          ),
        ),
      ));
      await tester.pump();

      final cardRebuilt = <String>[];
      final prevHook2 = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
        cardRebuilt.add(e.widget.runtimeType.toString());
      };
      s.togglePack(q);
      await tester.pump();
      debugOnRebuildDirtyWidget = prevHook2;

      expect(cardRebuilt.where((w) => w == 'QuestionCard').length, 0);
      s.dispose();
    });
  });

  group('No layout change at text scale 1.0 (412x915)', () {
    testWidgets('main screen bounding boxes match base 73faf71 within 0.5px (bar and Notes: 1.9.0 layout)', (tester) async {
      tester.view.physicalSize = const Size(412 * 2, 915 * 2);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final errors = <String>[];
      final prevErr = FlutterError.onError;
      FlutterError.onError = (d) {
        // A failing expect() must still be reported as a normal test failure; swallowing it here made the
        // binding assert and the test hang for its full 10-minute timeout instead of printing the mismatch.
        if (d.exception is TestFailure) {
          prevErr?.call(d);
          return;
        }
        errors.add(d.exceptionAsString());
      };
      addTearDown(() => FlutterError.onError = prevErr);

      final s = AppState()
        ..auth = AuthStatus.signedIn
        ..user = _motionTestUser();

      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: s),
          ChangeNotifierProvider.value(value: Updater()),
        ],
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: const AppShell(),
        ),
      ));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 250));
      }

      // Today + bottom nav bar (recorded on base 73faf71 at 412x915 text scale 1.0)
      // The date line and the Online pill above the welcome share one Wrap: on long dates ("Thursday 17 December") the
      // pill moves to a second line at this width, so the welcome's y depends on today's date. The baseline (top 65.0)
      // was recorded with a two-line header ending at y=59; compare against the header as rendered today.
      final headerWrap = tester.getRect(find.ancestor(of: find.text('Online'), matching: find.byType(Wrap)).first);
      _expectRectClose(tester.getRect(find.text('Welcome, Kerem').first),
          const Rect.fromLTRB(16.0, 65.0, 334.8, 99.0).translate(0, headerWrap.bottom - 59.0),
          reason: 'Today welcome');
      expect(headerWrap.top, closeTo(14.0, 0.5), reason: 'Today header top (14 + 45 two-line header + 6 = 65 on base)');
      // Bottom bar (1.9.0: five tabs). All labels sit on one line, in order, equally spaced, inside the screen.
      final navLabels = ['Today', 'Practice', 'Cards', 'Notes', 'You'];
      final navRects = [for (final l in navLabels) tester.getRect(find.text(l).last)];
      for (var i = 0; i < navRects.length; i++) {
        expect(navRects[i].center.dy, closeTo(navRects[0].center.dy, 1.5), reason: 'Nav ${navLabels[i]} on the bar line');
        expect(navRects[i].bottom, lessThan(915), reason: 'Nav ${navLabels[i]} on screen');
        if (i > 0) expect(navRects[i].center.dx, greaterThan(navRects[i - 1].center.dx), reason: 'Nav order');
      }
      final gaps = [for (var i = 1; i < navRects.length; i++) navRects[i].center.dx - navRects[i - 1].center.dx];
      for (final g in gaps) {
        expect(g, closeTo(gaps.first, 1.0), reason: 'Nav items equally spaced');
      }

      // Practice: Questions with its toolbar (no Questions/Cards/Packs bar any more).
      await tester.tap(find.text('Practice').last);
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(find.byTooltip('Pack builder'), findsOneWidget);

      // Notes tab opens on the library
      await tester.tap(find.text('Notes').last);
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(find.text('Revision notes'), findsOneWidget);

      // You tab
      await tester.tap(find.text('You').last);
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 250));
      }
      _expectRectClose(tester.getRect(find.text('Kerem').first), const Rect.fromLTRB(84.0, 18.5, 221.2, 49.5), reason: 'You display name');

      // Login screen
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: AppState()),
          ChangeNotifierProvider.value(value: Updater()),
        ],
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: const LoginScreen(),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      _expectRectClose(tester.getRect(find.text('Welcome back').first), const Rect.fromLTRB(22.0, 309.1, 327.8, 338.1), reason: 'Login title');
      _expectRectClose(tester.getRect(find.text('Sign in').last), const Rect.fromLTRB(157.9, 620.6, 254.1, 635.6), reason: 'Login button');

      expect(errors, isEmpty, reason: 'Unexpected layout/Flutter errors: $errors');
      s.dispose();
    });
  });

  test('A-007: reading further in a note already on the shelf changes what screens select on', () {
    final app = AppState();
    app.rememberNote({'id': 7, 'page': 2, 'pages': 10, 'title': 'Waves'});
    final v1 = app.noteReadsVersion;
    final len1 = app.noteReads.length;
    final last1 = app.lastNote;
    app.rememberNote({'id': 7, 'page': 5, 'pages': 10, 'title': 'Waves'});
    // same note, so the map length is unchanged: the version (and lastNote identity) must move
    expect(app.noteReads.length, len1);
    expect(app.noteReadsVersion, greaterThan(v1));
    expect(identical(app.lastNote, last1), isFalse);
    expect(app.noteReads[7]?['max_page'], 5);
    app.dispose();
  });
}
