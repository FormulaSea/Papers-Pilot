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
import 'package:paperpilot/core/coursework.dart';
import 'package:paperpilot/core/exam_cards.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/main.dart';
import 'package:paperpilot/screens/cloud_offline_settings.dart';
import 'package:paperpilot/screens/coursework_screen.dart';
import 'package:paperpilot/screens/flashcards_screen.dart';
import 'package:paperpilot/screens/login_screen.dart';
import 'package:paperpilot/screens/notes_screen.dart';
import 'package:paperpilot/screens/packs_screen.dart';
import 'package:paperpilot/screens/question_card.dart';
import 'package:paperpilot/screens/questions_screen.dart';
import 'package:paperpilot/screens/settings_screen.dart';
import 'package:paperpilot/screens/shell.dart';
import 'package:paperpilot/screens/today_screen.dart';
import 'package:paperpilot/screens/you_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';

User _parityUser() => User.fromJson({
      'id': 42,
      'username': 'kerem',
      'display_name': 'Kerem',
      'my_subjects': [
        {'subject': 'Physics', 'level': 'HL'},
        {'subject': 'Chemistry', 'level': 'HL'},
        {'subject': 'Mathematics: Analysis and Approaches', 'level': 'HL'},
      ],
    });

Map<String, dynamic> _sampleExamCardsJson() => {
      'v': 2,
      'shared': {
        'sci': [
          {
            'id': 'sci-cmd-define',
            'cat': 'cmd',
            'code': '',
            't': '',
            'q': 'What does the command term Define ask you to do?',
            'a': 'Give the **precise meaning** of a word, phrase or physical quantity.',
            'p': [
              {
                'k': 'precise meaning',
                'm': ['precise meaning', 'exact meaning']
              },
            ],
            'slip': 'Giving an example instead of the definition.',
            'also': '',
            'w': 2,
            'hl': false,
            'write': true,
          },
        ],
      },
      'subjects': [
        {
          'key': 'physics',
          'name': 'Physics',
          'group': 'sci',
          'shared': 'sci',
          'cats': [
            {'k': 'def', 'name': 'Definitions'},
            {'k': 'law', 'name': 'Laws & principles'},
            {'k': 'cmd', 'name': 'Command terms'},
          ],
          'themes': [
            {'k': 'A', 'name': 'Space, time and motion'},
            {'k': 'D', 'name': 'Fields'},
          ],
          'cards': [
            {
              'id': 'phy-def-g',
              'cat': 'def',
              'code': 'D.1',
              't': 'D',
              'q': 'Define gravitational field strength at a point.',
              'a': 'The **force per unit mass** experienced by a **small test mass** placed at that point.',
              'p': [
                {
                  'k': 'force per unit mass',
                  'm': ['force per mass', 'force per unit mass', 'force/mass']
                },
                {
                  'k': 'small (point) test mass',
                  'm': ['small mass', 'point mass', 'test mass']
                },
              ],
              'slip': 'Writing "the acceleration due to gravity".',
              'also': 'State what is meant by the gravitational field strength at a point.',
              'w': 2,
              'hl': false,
              'write': true,
            },
            {
              'id': 'phy-law-n1',
              'cat': 'law',
              'code': 'A.2',
              't': 'A',
              'q': "State Newton's first law of motion.",
              'a': 'An object **remains at rest or moves with constant velocity** unless a **resultant external force** acts on it.',
              'p': [
                {
                  'k': 'at rest or constant velocity',
                  'm': ['rest', 'constant velocity']
                },
                {
                  'k': 'unless resultant force',
                  'm': ['resultant', 'net']
                },
              ],
              'slip': '',
              'also': '',
              'w': 2,
              'hl': false,
              'write': true,
            },
            {
              'id': 'phy-hl-vg',
              'cat': 'def',
              'code': 'D.1',
              't': 'D',
              'q': 'Define gravitational potential at a point.',
              'a': 'The **work done per unit mass** bringing a small test mass **from infinity** to that point.',
              'p': [],
              'slip': '',
              'also': '',
              'w': 1,
              'hl': true,
              'write': false,
            },
          ],
        },
        {
          'key': 'chemistry',
          'name': 'Chemistry',
          'group': 'sci',
          'shared': 'sci',
          'cats': [
            {'k': 'def', 'name': 'Definitions'},
            {'k': 'cmd', 'name': 'Command terms'},
          ],
          'themes': [
            {'k': 'S1', 'name': 'Particulate nature of matter'},
          ],
          'cards': [
            {
              'id': 'chem-def-iso',
              'cat': 'def',
              'code': 'S1.2',
              't': 'S1',
              'q': 'Define isotopes.',
              'a': 'Atoms of the same element with the **same number of protons** but **different numbers of neutrons**.',
              'p': [
                {
                  'k': 'same protons',
                  'm': ['same proton', 'same number of protons']
                },
              ],
              'slip': '',
              'also': '',
              'w': 2,
              'hl': false,
              'write': true,
            },
          ],
        },
      ],
    };

Map<String, dynamic> _sampleCourseworkApiJson() => {
      'v': 1,
      'placeholder': false,
      'notice': '',
      'schemes': {
        'sci': {
          'label': 'Sciences IA',
          'max': 24,
          'criteria': [
            {'k': 'RD', 'name': 'Research design', 'max': 6, 'c': 1, 'hint': 'Focused question and fair test.'},
            {'k': 'DA', 'name': 'Data analysis', 'max': 6, 'c': 2, 'hint': 'Uncertainties propagated clearly.'},
          ],
        },
        'ee': {
          'label': 'Extended essay',
          'max': 30,
          'criteria': [
            {'k': 'A', 'name': 'Framework', 'max': 6, 'c': 1, 'hint': 'Focused research question.'},
          ],
        },
        'tok_essay': {
          'label': 'TOK essay',
          'max': 10,
          'criteria': [
            {'k': 'H', 'name': 'Holistic judgement', 'max': 10, 'c': 1, 'hint': 'Sustained TOK analysis.'},
          ],
        },
      },
      'samples': [
        {
          'id': 'live-ia-chem',
          'kind': 'IA',
          'subject': 'Chemistry',
          'scheme': 'sci',
          'session': 'May 2026',
          'grade': '7',
          'words': 2850,
          'tag': 'exemplar',
          'official': true,
          'title': 'Live API Chemistry IA on reaction kinetics',
          'lede': 'Tight kinetics study refreshed from the authenticated API.',
          'scores': {'RD': 6, 'DA': 5},
          'summary': 'Strong research design with transparent uncertainty propagation.',
          'body': [
            ['Research design', '[[1|Five concentrations were tested in a thermostatted water bath.]]'],
            ['Data analysis', '[[2|No systematic calibration error was estimated.]]'],
          ],
          'notes': [
            {'n': 1, 'crit': 'RD', 'impact': '+', 'title': 'Controls clearly justified', 'text': 'Explains why temperature matters.'},
            {'n': 2, 'crit': 'DA', 'impact': '-', 'title': 'Missing systematic check', 'text': 'Discuss instrument bias too.'},
          ],
        },
        {
          'id': 'live-ee-hist',
          'kind': 'EE',
          'subject': 'History',
          'scheme': 'ee',
          'session': 'May 2026',
          'grade': 'A',
          'words': 3920,
          'tag': 'exemplar',
          'official': false,
          'title': 'Weimar middle-class voting shifts 1923–1930',
          'lede': 'Primary sources weighed carefully.',
          'scores': {'A': 6},
          'summary': 'Focused historical argument.',
          'body': [
            ['Introduction', '[[1|This essay compares 1923 inflation with 1929 depression.]]'],
          ],
          'notes': [
            {'n': 1, 'crit': 'A', 'impact': '+', 'title': 'Clear thesis up front', 'text': 'Sets out the argument early.'},
          ],
        },
        {
          'id': 'live-tok-1',
          'kind': 'TOK',
          'subject': 'TOK',
          'scheme': 'tok_essay',
          'session': 'May 2026',
          'grade': 'A',
          'words': 1580,
          'tag': 'exemplar',
          'official': false,
          'title': 'Does replication always increase reliability of knowledge?',
          'lede': 'Contrasts natural sciences and history.',
          'scores': {'H': 9},
          'summary': 'Nuanced evaluation across two AOKs.',
          'body': [
            ['Natural sciences', '[[1|Replication isolates random error in experimental data.]]'],
          ],
          'notes': [
            {'n': 1, 'crit': 'H', 'impact': '+', 'title': 'Clear knowledge claim', 'text': 'Directly tied to the prescribed title.'},
          ],
        },
      ],
    };

Map<String, dynamic> _sampleBankQuestionJson() => {
      'id': 101,
      'db_id': 101,
      'subject_name': 'Physics',
      'paper': '1A',
      'level': 'HL',
      'topic': 'A.1 Kinematics',
      'syllabus_code': 'A.1',
      'marks': 2,
      'year': 2025,
      'session': 'May',
      'question_text': 'A ball is thrown vertically upwards at 12 m/s. Find the maximum height reached.',
      'mcq_options': {
        'A': '3.6 m',
        'B': '7.3 m',
        'C': '14.7 m',
        'D': '24.0 m',
      },
      'mcq_answer': 'B',
      'markscheme_text': 'Using v^2 = u^2 + 2as with v = 0 gives s = 144 / 19.62 = 7.34 m.',
    };

http.Response _jsonResp(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Widget _wrapParityApp(
  Widget child, {
  required AppState appState,
  NavController? nav,
  PPTheme theme = PPTheme.light,
  double textScale = 1.0,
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
          disableAnimations: true,
        ),
        child: w!,
      ),
      home: child,
    ),
  );
}

Future<void> _flush(WidgetTester tester, [int steps = 4]) async {
  for (var i = 0; i < steps; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmpDir = await Directory.systemTemp.createTemp('pp_parity_');
    OfflineStore.instance
      ..configureTestDirectories(tmpDir)
      ..setUserScope(42);
    CourseworkStore.instance.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmpDir.path,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('org.paperpilot/device_power'),
      (call) async => {'metered': false, 'cellular': false},
    );
  });

  tearDown(() async {
    CourseworkStore.instance.reset();
    if (await tmpDir.exists()) {
      await tmpDir.delete(recursive: true);
    }
  });

  // ---------------------------------------------------------------------------
  // X-001: Exam Essentials Cards
  // ---------------------------------------------------------------------------

  group('X-001: Exam Essentials Cards', () {
    testWidgets('loads exam cards from /static/exam_cards.json with subject decks, shared cards, and piles', (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final requestedPaths = <String>[];
      final futureDue = ExamCards.iso(DateTime.now().toUtc().add(const Duration(days: 30)));
      final soonDue = ExamCards.iso(DateTime.now().toUtc().add(const Duration(days: 3)));
      final pastDue = ExamCards.iso(DateTime.now().toUtc().subtract(const Duration(hours: 2)));

      Api.instance
        ..baseUrl = 'http://pp.local'
        ..testClient = MockClient((req) async {
          requestedPaths.add(req.url.path);
          if (req.url.path == '/static/exam_cards.json') {
            return _jsonResp(_sampleExamCardsJson());
          }
          if (req.url.path == '/api/exam-cards/reviews') {
            return _jsonResp({
              'reviews': {
                'phy-def-g': {
                  'due_at': pastDue,
                  'reps': 2,
                  'last_rating': 'good',
                  'next_intervals': {'again': '15m', 'hard': '1d', 'good': '5d', 'easy': '14d'},
                },
                'phy-law-n1': {
                  'due_at': soonDue,
                  'reps': 1,
                  'last_rating': 'hard',
                  'next_intervals': {'again': '15m', 'hard': '12h', 'good': '3d', 'easy': '7d'},
                },
                'phy-hl-vg': {
                  'due_at': futureDue,
                  'reps': 4,
                  'last_rating': 'easy',
                  'next_intervals': {'again': '15m', 'hard': '10d', 'good': '30d', 'easy': '60d'},
                },
              },
              'new_intervals': {'again': '15m', 'hard': '12h', 'good': '1d', 'easy': '4d'},
            });
          }
          return _jsonResp({});
        });

      final app = AppState()
        ..auth = AuthStatus.signedIn
        ..user = _parityUser();
      final nav = NavController()..openFlashcards();
      addTearDown(() {
        nav.dispose();
        app.dispose();
      });

      await tester.pumpWidget(_wrapParityApp(const Scaffold(body: FlashcardsScreen()), appState: app, nav: nav));
      await _flush(tester);

      expect(requestedPaths, contains('/static/exam_cards.json'));
      expect(requestedPaths, contains('/api/exam-cards/reviews'));
      expect(requestedPaths.any((p) => p.contains('concept-cards')), isFalse);

      // Subject decks + piles + next up card from Physics (user's first subject)
      expect(find.text('Physics'), findsWidgets);
      expect(find.text('Chemistry'), findsWidgets);
      expect(find.text('Today'), findsWidgets);
      expect(find.text('1 due · 1 new'), findsOneWidget);
      expect(find.text('Learning'), findsWidgets);
      expect(find.text('Known'), findsWidgets);
      expect(find.text('Define gravitational field strength at a point.'), findsWidgets);
      // Cached offline for next launch
      expect(await app.store.readJson('exam_cards'), isA<Map>());
    });

    testWidgets('posts a review once with Idempotency-Key and toggles Flip / Write-it modes', (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final reviewReqs = <http.Request>[];
      Api.instance
        ..baseUrl = 'http://pp.local'
        ..testClient = MockClient((req) async {
          if (req.url.path == '/static/exam_cards.json') {
            return _jsonResp(_sampleExamCardsJson());
          }
          if (req.url.path == '/api/exam-cards/reviews') {
            return _jsonResp({
              'reviews': {},
              'new_intervals': {'again': '15m', 'hard': '12h', 'good': '1d', 'easy': '4d'},
            });
          }
          if (req.url.path.startsWith('/api/exam-cards/') && req.url.path.endsWith('/review')) {
            reviewReqs.add(req);
            return _jsonResp({
              'ok': true,
              'review': {
                'due_at': ExamCards.iso(DateTime.now().toUtc().add(const Duration(days: 2))),
                'reps': 1,
                'last_rating': jsonDecode(req.body)['rating'],
                'next_intervals': {'again': '15m', 'hard': '1d', 'good': '3d', 'easy': '7d'},
              },
            });
          }
          return _jsonResp({});
        });

      final app = AppState()
        ..auth = AuthStatus.signedIn
        ..user = _parityUser();
      final nav = NavController()..openFlashcards();
      addTearDown(() {
        nav.dispose();
        app.dispose();
      });

      await tester.pumpWidget(_wrapParityApp(const Scaffold(body: FlashcardsScreen()), appState: app, nav: nav));
      await _flush(tester);

      // Start Today's study session
      await tester.ensureVisible(find.text('Study today\'s 4 cards'));
      await tester.pump();
      await tester.tap(find.text('Study today\'s 4 cards'));
      await _flush(tester, 2);

      // Default mode is Flip
      expect(find.text('Show answer'), findsOneWidget);
      expect(find.text('Flip'), findsOneWidget);
      expect(find.text('Write it'), findsOneWidget);

      // Toggle to Write-it mode
      await tester.tap(find.text('Write it'));
      await _flush(tester, 2);
      expect(find.text('Check my wording'), findsOneWidget);

      // Type answer hitting both mark points for phy-def-g
      await tester.enterText(find.byType(TextField), 'Force per unit mass on a small test mass');
      await tester.tap(find.text('Check my wording'));
      await _flush(tester, 2);

      expect(find.text('2 of 2 mark points in your answer:'), findsOneWidget);

      // Rate Good -> posts once with Idempotency-Key
      await tester.ensureVisible(find.text('Good'));
      await tester.pump();
      await tester.tap(find.text('Good'));
      await _flush(tester, 6);

      expect(reviewReqs.length, 1);
      expect(reviewReqs.single.url.path, '/api/exam-cards/phy-def-g/review');
      expect(jsonDecode(reviewReqs.single.body), {'rating': 'good'});
      final key = reviewReqs.single.headers['Idempotency-Key'];
      expect(key, isNotNull);
      expect(key, matches(RegExp(r'^[0-9a-f]{32}$')));

      // Toggle back to Flip mode on the next card
      await tester.ensureVisible(find.text('Flip'));
      await tester.pump();
      await tester.tap(find.text('Flip'));
      await _flush(tester, 2);
      expect(find.text('Show answer'), findsOneWidget);
    });

    testWidgets('queues an offline review and replays it exactly once with the same Idempotency-Key', (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var online = false;
      final attemptedKeys = <String>[];
      final acceptedReqs = <http.Request>[];

      Api.instance
        ..baseUrl = 'http://pp.local'
        ..testClient = MockClient((req) async {
          if (req.url.path == '/static/exam_cards.json') {
            return _jsonResp(_sampleExamCardsJson());
          }
          if (req.url.path == '/api/exam-cards/reviews') {
            return _jsonResp({'reviews': {}, 'new_intervals': {'again': '15m', 'hard': '12h', 'good': '1d', 'easy': '4d'}});
          }
          if (req.url.path.startsWith('/api/exam-cards/') && req.url.path.endsWith('/review')) {
            final k = req.headers['Idempotency-Key'] ?? '';
            attemptedKeys.add(k);
            if (!online) {
              throw const SocketException('Offline');
            }
            acceptedReqs.add(req);
            return _jsonResp({'ok': true, 'review': {'due_at': ExamCards.iso(DateTime.now().toUtc().add(const Duration(days: 1))), 'reps': 1, 'last_rating': 'hard'}});
          }
          return _jsonResp({});
        });

      final app = AppState()
        ..auth = AuthStatus.signedIn
        ..user = _parityUser();
      final nav = NavController()..openFlashcards();
      addTearDown(() {
        nav.dispose();
        app.dispose();
      });

      await tester.pumpWidget(_wrapParityApp(const Scaffold(body: FlashcardsScreen()), appState: app, nav: nav));
      await _flush(tester);

      await tester.ensureVisible(find.text('Study today\'s 4 cards'));
      await tester.pump();
      await tester.tap(find.text('Study today\'s 4 cards'));
      await _flush(tester, 2);
      await tester.ensureVisible(find.text('Show answer'));
      await tester.pump();
      await tester.tap(find.text('Show answer'));
      await _flush(tester, 2);
      await tester.ensureVisible(find.text('Hard'));
      await tester.pump();
      await tester.tap(find.text('Hard'));
      for (var i = 0; i < 25 && app.outboxCount == 0; i++) {
        await _flush(tester, 1);
      }

      // Offline attempt failed and queued exactly once
      expect(attemptedKeys.length, 1);
      final originalKey = attemptedKeys.single;
      final outbox = await tester.runAsync(() => OfflineStore.instance.readOutbox());
      expect(outbox, isNotNull);
      expect(outbox!.length, 1);
      expect(outbox.single.path, '/api/exam-cards/phy-def-g/review');
      expect(outbox.single.body, {'rating': 'hard'});
      expect(outbox.single.idempotencyKey, isNotNull);
      expect(outbox.single.idempotencyKey, originalKey);

      // Reconnect and drain twice concurrently -> sent exactly once with identical key
      online = true;
      var drained = false;
      Future.wait([app.drainOutbox(), app.drainOutbox()]).whenComplete(() => drained = true);
      for (var i = 0; i < 80 && !drained; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(drained, isTrue);
      expect(acceptedReqs.length, 1);
      expect(acceptedReqs.single.headers['Idempotency-Key'], originalKey);
      expect(await tester.runAsync(() => OfflineStore.instance.readOutbox()), isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // X-002: IA & EE Coursework + Navigation + Secret Path
  // ---------------------------------------------------------------------------

  group('X-002: IA & EE Coursework', () {
    test('treats /api/coursework as a secret path and loads bundled coursework asset', () async {
      expect(Api.isSecretPath('/api/coursework/samples'), isTrue);
      expect(Api.isSecretPath('/api/auth/zk/status'), isTrue);
      expect(Api.isSecretPath('/api/auth/recovery/key'), isTrue);
      expect(Api.isSecretPath('/api/exam-cards/reviews'), isFalse);

      final bundled = await CourseworkStore.loadBundled();
      expect(bundled, isNotNull);
      expect(bundled!.samples.length, greaterThanOrEqualTo(10));
      expect(bundled.schemes.containsKey('sci'), isTrue);
      expect(bundled.schemes.containsKey('ee'), isTrue);
    });

    testWidgets('coursework list -> reader -> checklist flow refreshes from API without disk caching', (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var cwCalls = 0;
      Api.instance
        ..baseUrl = 'http://pp.local'
        ..testClient = MockClient((req) async {
          if (req.url.path == '/api/coursework/samples') {
            cwCalls++;
            return _jsonResp(_sampleCourseworkApiJson());
          }
          return _jsonResp({});
        });

      final app = AppState()
        ..auth = AuthStatus.signedIn
        ..user = _parityUser();
      final nav = NavController()..openCoursework();
      addTearDown(() {
        nav.dispose();
        app.dispose();
      });

      await tester.pumpWidget(_wrapParityApp(const Scaffold(body: CourseworkScreen()), appState: app, nav: nav));
      await _flush(tester);

      expect(cwCalls, 1);
      expect(find.text('Live API Chemistry IA on reaction kinetics'), findsOneWidget);
      // Secret path: must not be written to OfflineStore JSON cache
      expect(await tester.runAsync(() => app.store.readJson('coursework_samples')), isNull);

      // Switch to EE and TOK segments
      await tester.tap(find.text('EE'));
      await _flush(tester, 2);
      expect(find.text('Weimar middle-class voting shifts 1923–1930'), findsOneWidget);

      await tester.tap(find.text('TOK'));
      await _flush(tester, 2);
      expect(find.text('Does replication always increase reliability of knowledge?'), findsOneWidget);

      // Switch back to IA and open reader
      await tester.tap(find.text('IA'));
      await _flush(tester, 2);
      await tester.ensureVisible(find.text('Live API Chemistry IA on reaction kinetics'));
      await tester.pump();
      await tester.tap(find.text('Live API Chemistry IA on reaction kinetics'));
      await _flush(tester, 3);

      expect(find.text('Chemistry · IA'), findsOneWidget);
      expect(find.text('Examiner notes (2)'), findsOneWidget);

      // Toggle checklist icon in AppBar -> opens checklist sheet on phone
      await tester.tap(find.byTooltip('Use as checklist'));
      await _flush(tester, 3);
      expect(find.text('Checklist for your draft'), findsWidgets);
      expect(find.text('0 of 2 checked against your draft'), findsOneWidget);
      expect(find.text('Do: Controls clearly justified'), findsOneWidget);

      // Tick one checklist item -> count updates and persists
      await tester.tap(find.text('Do: Controls clearly justified'));
      await _flush(tester, 2);
      expect(find.text('1 of 2 checked against your draft'), findsOneWidget);
    });

    testWidgets('phone Notes tab shows Notes | IA & EE shelf switch; tablet rail shows IA & EE entry', (tester) async {
      Api.instance
        ..baseUrl = 'http://pp.local'
        ..testClient = MockClient((req) async {
          if (req.url.path == '/api/coursework/samples') return _jsonResp(_sampleCourseworkApiJson());
          if (req.url.path == '/api/notes') return _jsonResp({'notes': [], 'topics': []});
          return _jsonResp({});
        });

      final app = AppState()
        ..auth = AuthStatus.signedIn
        ..user = _parityUser();
      addTearDown(app.dispose);

      // Phone (390px): shelf switch inside Notes tab
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrapParityApp(const AppShell(), appState: app));
      await _flush(tester);

      await tester.tap(find.text('Library').last);
      await _flush(tester);
      expect(find.text('Search every note'), findsOneWidget);
      expect(find.text('IA & EE'), findsOneWidget);

      await tester.tap(find.text('IA & EE'));
      await _flush(tester);
      expect(find.text('Marked samples'), findsOneWidget);

      // Switch back to Notes via shelf switch
      await tester.tap(find.text('Notes').first);
      await _flush(tester);
      expect(find.text('Search every note'), findsOneWidget);

      // Tablet (900px): rail entry for IA & EE
      tester.view.physicalSize = const Size(900, 844);
      await tester.pumpWidget(_wrapParityApp(const AppShell(), appState: app));
      await _flush(tester);

      expect(find.text('IA & EE'), findsOneWidget);
      await tester.tap(find.text('IA & EE'));
      await _flush(tester);
      expect(find.text('Marked samples'), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // A-004: Full Font Scaling up to 2.0x + Render Matrix (0 RenderFlex overflows)
  // ---------------------------------------------------------------------------

  group('A-004: Font scaling 2.0x & render matrix', () {
    testWidgets('PaperPilotApp preserves 2.0x system text scale instead of clamping to 1.3', (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(() {
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        tester.view.reset();
      });

      final app = AppState()..auth = AuthStatus.signedOut;
      addTearDown(app.dispose);

      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider<Updater>(create: (_) => Updater()),
        ],
        child: const PaperPilotApp(),
      ));
      await tester.pump(const Duration(milliseconds: 50));

      final ctx = tester.element(find.byType(LoginScreen));
      expect(MediaQuery.textScalerOf(ctx).scale(16), closeTo(32.0, 0.1));
    });

    testWidgets('render matrix: all screens x widths (320,360,412,600,900) x scales (1.0,1.3,2.0) x light/dark have 0 RenderFlex overflows',
        (tester) async {
      final cwData = CWData.tryParse(_sampleCourseworkApiJson())!;
      final sampleQ = Question(_sampleBankQuestionJson());

      Api.instance
        ..baseUrl = 'http://pp.local'
        ..testClient = MockClient((req) async {
          switch (req.url.path) {
            case '/static/exam_cards.json':
              return _jsonResp(_sampleExamCardsJson());
            case '/api/exam-cards/reviews':
              return _jsonResp({'reviews': {}, 'new_intervals': {'again': '15m', 'hard': '12h', 'good': '1d', 'easy': '4d'}});
            case '/api/coursework/samples':
              return _jsonResp(_sampleCourseworkApiJson());
            case '/api/home':
              return _jsonResp({
                'streak': {'current': 5, 'best': 14, 'daily_goal_questions': 8, 'today_distinct_questions': 3},
                'subject_cards': [
                  {'subject': 'Physics', 'level': 'HL', 'attempted': 12, 'total_questions': 40, 'mastery_pct': 72.0},
                  {'subject': 'Chemistry', 'level': 'HL', 'attempted': 8, 'total_questions': 30, 'mastery_pct': 60.0},
                ],
              });
            case '/api/study-plan':
              return _jsonResp({
                'enabled': true,
                'today_schedule': [
                  {'subject': 'Physics', 'topic': 'A.1 Kinematics', 'allocated_minutes': 20, 'done': false},
                ],
              });
            case '/api/notes':
              return _jsonResp({
                'notes': [
                  {
                    'id': 1,
                    'note_key': 'n1',
                    'subject_name': 'Physics',
                    'level': 'HL',
                    'unit_name': 'Theme A: Space, time and motion',
                    'syllabus_code': 'A.1',
                    'title': 'A.1 Kinematics',
                    'topic': 'A.1 Kinematics',
                    'has_pdf': true,
                    'page_count': 8,
                  },
                ],
                'topics': [],
              });
            case '/api/bank':
              return _jsonResp({
                'questions': [_sampleBankQuestionJson()],
                'total': 1,
                'total_matching': 1,
                'total_pages': 1,
                'page': 1,
                'facets': {
                  'subjects': [
                    {
                      'name': 'Physics',
                      'count': 1,
                      'topics': [
                        {'name': 'A.1 Kinematics', 'count': 1}
                      ]
                    },
                  ],
                  'topics': [
                    {'name': 'A.1 Kinematics', 'subject': 'Physics', 'count': 1}
                  ],
                  'papers': [
                    {'name': '1A', 'count': 1}
                  ],
                  'statuses': {'correct': 0, 'partial': 0, 'wrong': 0, 'unseen': 1},
                },
              });
            case '/api/packs':
              return _jsonResp({
                'packs': [
                  {'id': 1, 'name': 'Kinematics mistakes', 'question_count': 12},
                ],
              });
            case '/api/analytics':
              return _jsonResp({'analytics': [], 'topics': [], 'summary': {}});
            case '/api/sessions':
              return _jsonResp({'sessions': []});
            default:
              return _jsonResp({});
          }
        });

      const widths = [320.0, 360.0, 412.0, 600.0, 900.0];
      const scales = [1.0, 1.3, 2.0];
      const themes = [PPTheme.light, PPTheme.midnight];

      final overflows = <String>[];
      final prevErr = FlutterError.onError;
      addTearDown(() {
        FlutterError.onError = prevErr;
        tester.view.reset();
      });

      final app = AppState()
        ..auth = AuthStatus.signedIn
        ..user = _parityUser();
      addTearDown(app.dispose);

      Future<void> checkScreen(String name, Widget Function(NavController nav) builder) async {
        for (final theme in themes) {
          for (final w in widths) {
            for (final scale in scales) {
              tester.view.physicalSize = Size(w, 840);
              tester.view.devicePixelRatio = 1.0;
              final nav = NavController();
              final cellErrors = <String>[];
              FlutterError.onError = (details) {
                final exc = details.exceptionAsString();
                final full = details.toString();
                if (exc.contains('overflowed') || exc.contains('RenderFlex')) {
                  final where = full.split('\n').where((l) => l.contains('package:paperpilot') || l.contains('lib/')).take(2).join(' | ');
                  cellErrors.add('$exc ${where.isEmpty ? '' : '[$where]'}');
                }
              };
              await tester.pumpWidget(_wrapParityApp(
                builder(nav),
                appState: app,
                nav: nav,
                theme: theme,
                textScale: scale,
              ));
              await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
              await tester.pump(const Duration(milliseconds: 60));
              await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
              await tester.pump(const Duration(milliseconds: 60));
              FlutterError.onError = prevErr;
              nav.dispose();
              if (cellErrors.isNotEmpty) {
                overflows.add('$name [${theme.name} w=${w.toInt()} scale=$scale]: ${cellErrors.first}');
              }
            }
          }
        }
      }

      await checkScreen('LoginScreen', (_) => const LoginScreen());
      await checkScreen('AppShell', (_) => const AppShell());
      await checkScreen('TodayScreen', (_) => const Scaffold(body: TodayScreen()));
      await checkScreen('QuestionsScreen', (_) => const Scaffold(body: QuestionsScreen()));
      await checkScreen('QuestionCard', (_) => Scaffold(body: SingleChildScrollView(child: QuestionCard(q: sampleQ))));
      await checkScreen('FlashcardsScreen', (_) => const Scaffold(body: FlashcardsScreen()));
      await checkScreen('PacksScreen', (_) => const Scaffold(body: PacksScreen()));
      await checkScreen('NotesScreen', (nav) {
        nav.notesShelf = 0;
        return const Scaffold(body: NotesScreen());
      });
      await checkScreen('CourseworkScreen', (nav) {
        nav.notesShelf = 1;
        return const Scaffold(body: CourseworkScreen());
      });
      await checkScreen('CourseworkReaderScreen', (_) => CourseworkReaderScreen(sample: cwData.samples.first, data: cwData));
      await checkScreen('YouScreen', (_) => const Scaffold(body: YouScreen()));
      await checkScreen('SettingsScreen', (_) => const SettingsScreen());
      await checkScreen('StudyPlanPage', (_) => const StudyPlanPage());
      await checkScreen('OfflineVaultPage', (_) => const OfflineVaultPage());
      await checkScreen('NotificationsSettingsPage', (_) => const NotificationsSettingsPage());

      // Also verify FlashcardsScreen Study (Flip & Write-it) + List sub-views at 2.0x on narrowest & widest widths
      for (final theme in themes) {
        for (final w in const [320.0, 412.0, 900.0]) {
          tester.view.physicalSize = Size(w, 840);
          tester.view.devicePixelRatio = 1.0;
          final cellErrors = <String>[];
          FlutterError.onError = (details) {
            final exc = details.exceptionAsString();
            if (exc.contains('overflowed') || exc.contains('RenderFlex')) {
              cellErrors.add(exc);
            }
          };
          await tester.pumpWidget(_wrapParityApp(
            const Scaffold(body: FlashcardsScreen()),
            appState: app,
            theme: theme,
            textScale: 2.0,
          ));
          await _flush(tester, 3);
          if (find.text('Browse all').evaluate().isNotEmpty) {
            await tester.ensureVisible(find.text('Browse all'));
            await tester.pump();
            await tester.tap(find.text('Browse all'));
            await _flush(tester, 2);
          }
          if (find.textContaining('Study all').evaluate().isNotEmpty) {
            await tester.ensureVisible(find.textContaining('Study all'));
            await tester.pump();
            await tester.tap(find.textContaining('Study all'));
            await _flush(tester, 2);
            if (find.text('Write it').evaluate().isNotEmpty) {
              await tester.ensureVisible(find.text('Write it'));
              await tester.pump();
              await tester.tap(find.text('Write it'));
              await _flush(tester, 2);
            }
            if (find.text('Flip').evaluate().isNotEmpty) {
              await tester.ensureVisible(find.text('Flip'));
              await tester.pump();
              await tester.tap(find.text('Flip'));
              await _flush(tester, 2);
            }
            if (find.text('Show answer').evaluate().isNotEmpty) {
              await tester.ensureVisible(find.text('Show answer'));
              await tester.pump();
              await tester.tap(find.text('Show answer'));
              await _flush(tester, 2);
            }
          }
          FlutterError.onError = prevErr;
          if (cellErrors.isNotEmpty) {
            overflows.add('FlashcardsSubViews [${theme.name} w=${w.toInt()} scale=2.0]: ${cellErrors.first}');
          }
        }
      }

      expect(overflows, isEmpty, reason: 'Found ${overflows.length} RenderFlex overflows:\n${overflows.join('\n')}');
    });
  });
}
