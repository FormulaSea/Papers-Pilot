import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/notification_service.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/pack_pdf_engine.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/screens/cloud_offline_settings.dart';
import 'package:paperpilot/screens/flashcards_screen.dart';
import 'package:paperpilot/screens/login_screen.dart';
import 'package:paperpilot/screens/notes_screen.dart';
import 'package:paperpilot/screens/packs_screen.dart';
import 'package:paperpilot/screens/practice_screen.dart';
import 'package:paperpilot/screens/question_card.dart';
import 'package:paperpilot/screens/question_pager.dart';
import 'package:paperpilot/screens/questions_screen.dart';
import 'package:paperpilot/screens/settings_screen.dart';
import 'package:paperpilot/screens/shell.dart';
import 'package:paperpilot/screens/today_screen.dart';
import 'package:paperpilot/screens/you_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/atmosphere.dart';
import 'package:paperpilot/widgets/ink.dart';

AppState _makeSignedInState() {
  return AppState()
    ..auth = AuthStatus.signedIn
    ..user = User.fromJson({
      'id': 42,
      'username': 'qa_pilot',
      'display_name': 'Mustafa Balikci',
      'my_subjects': [
        {'subject': 'Physics', 'level': 'HL'},
        {'subject': 'Chemistry', 'level': 'HL'},
        {'subject': 'Mathematics: Analysis and Approaches', 'level': 'HL'},
      ],
    });
}

Widget _wrap(Widget child, {AppState? state, PPTheme theme = PPTheme.light, String accent = 'clay'}) {
  final s = state ?? _makeSignedInState();
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: s),
      ChangeNotifierProvider.value(value: Updater()),
      ChangeNotifierProvider(create: (_) => NavController()),
    ],
    child: MaterialApp(
      theme: buildTheme(theme, accentFor(theme, accent)),
      home: child,
    ),
  );
}

// 1x1 transparent-pixel PNG (tests RGBA-over-white compositing in PackPdfEngine)
final Uint8List _transparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAEklEQVR42mP8z8DwnwEIGBggAAAYAgH/r6T4kAAAAABJRU5ErkJggg==',
);

void main() {
  group('Exhaustive Responsive & Theme Matrix (Zero Overflow / Zero Exceptions)', () {
    final viewports = <String, Size>{
      'compact_phone_360x780': const Size(360, 780),
      'phone_412x915': const Size(412, 915),
      'landscape_phone_844x390': const Size(844, 390),
      'tablet_portrait_800x1280': const Size(800, 1280),
      'tablet_landscape_1280x800': const Size(1280, 800),
    };

    for (final entry in viewports.entries) {
      testWidgets('AppShell + Today/Practice/Notes/You on ${entry.key}', (tester) async {
        // setSurfaceSize no longer drives MediaQuery; size the view itself at 1x.
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = entry.value;
        addTearDown(tester.view.reset);

        final state = _makeSignedInState();
        await tester.pumpWidget(_wrap(const AppShell(), state: state, theme: PPTheme.midnight, accent: 'violet'));
        await tester.pump(const Duration(milliseconds: 60));
        expect(tester.takeException(), isNull);
        expect(find.byType(AtmosphericBackdrop), findsWidgets);

        // Tablet rail (>= 700 dp wide) lists Questions/Cards/Packs instead of one Practice tab.
        final practiceLabel = entry.value.width >= 700 ? 'Questions' : 'Practice';
        for (final tab in [practiceLabel, 'Notes', 'You', 'Today']) {
          final finder = find.text(tab);
          expect(finder, findsWidgets, reason: 'Missing nav tab $tab on ${entry.key}');
          await tester.tap(finder.last);
          await tester.pump(const Duration(milliseconds: 80));
          expect(tester.takeException(), isNull, reason: 'Exception after tapping $tab on ${entry.key}');
        }
      });
    }

    for (final theme in PPTheme.values) {
      testWidgets('All standalone screens render cleanly in theme ${theme.name}', (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final state = _makeSignedInState();

        final screens = <String, Widget>{
          'LoginScreen': const LoginScreen(),
          'TodayScreen': const Scaffold(body: TodayScreen()),
          'PracticeScreen': const Scaffold(body: PracticeScreen()),
          'QuestionsScreen': const Scaffold(body: QuestionsScreen()),
          'FlashcardsScreen': const Scaffold(body: FlashcardsScreen()),
          'PacksScreen': const Scaffold(body: PacksScreen()),
          'NotesScreen': const Scaffold(body: NotesScreen()),
          'YouScreen': const Scaffold(body: YouScreen()),
          'SettingsScreen': const SettingsScreen(),
          'StudyPlanPage': const StudyPlanPage(),
          'OfflineVaultPage': const OfflineVaultPage(),
          'NotificationsSettingsPage': const NotificationsSettingsPage(),
        };

        for (final s in screens.entries) {
          await tester.pumpWidget(_wrap(s.value, state: state, theme: theme));
          await tester.pump(const Duration(milliseconds: 50));
          expect(tester.takeException(), isNull, reason: '${s.key} threw in ${theme.name}');
        }
      });
    }
  });

  group('Interactive Feature Crawl (Every Major Screen & Control)', () {
    testWidgets('PracticeScreen goes Questions -> Packs (Pack button) -> back cleanly on narrow 360px phone', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final state = _makeSignedInState();
      await tester.pumpWidget(_wrap(const Scaffold(body: PracticeScreen()), state: state));
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.takeException(), isNull);

      // Packs is no longer a sub-tab: the Pack button in the Questions toolbar opens it (1.9.0).
      expect(find.text('Cards'), findsNothing);
      await tester.tap(find.byTooltip('Pack builder'));
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.takeException(), isNull);
      expect(find.text('Questions'), findsWidgets, reason: 'the pack builder has a way back to Questions');

      // Inside PacksScreen: step tabs should be interactive
      for (final step in const ['2. Make PDF', '3. Library', '1. Pick']) {
        final f = find.text(step);
        if (f.evaluate().isNotEmpty) {
          await tester.tap(f.first);
          await tester.pump(const Duration(milliseconds: 60));
          expect(tester.takeException(), isNull, reason: 'Packs step $step failed');
        }
      }

      await tester.tap(find.text('Questions').first);
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('Pack builder'), findsOneWidget);
    });

    testWidgets('QuestionCard MCQ + Markscheme + GoodNotes InkToolbar full tool cycle', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final q = Question({
        'db_id': 501,
        'subject_name': 'Physics',
        'topic': 'Mechanics',
        'level': 'HL',
        'paper': 'Paper 1A',
        'year': 2025,
        'marks': 1,
        'is_mcq': true,
        'mcq_answer': 'C',
        'question_text': 'A projectile is launched horizontally. What happens to its horizontal velocity ignoring air resistance?',
        'answer_text': 'C — remains constant because horizontal acceleration is zero.',
      });

      await tester.pumpWidget(_wrap(Scaffold(body: QuestionCard(q: q))));
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);

      // Toggle Markscheme button
      final msBtn = find.text('Markscheme');
      expect(msBtn, findsOneWidget);
      await tester.tap(msBtn);
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.takeException(), isNull);

      // Cycle all InkTool states and subpanels
      final tools = InkTools();
      final doc = InkDoc();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: Scaffold(body: Center(child: InkToolbar(tools: tools, doc: doc, onDone: () {}))),
        ),
      );
      for (final panel in const ['pen', 'highlighter', 'shapes', 'eraser', 'text']) {
        tools.toggleSubpanel(panel);
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'InkToolbar subpanel $panel threw');
        tools.toggleSubpanel(panel);
        await tester.pump();
      }
    });

    testWidgets('QuestionPager renders and steps cleanly across questions', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final qs = [
        Question({'db_id': 1, 'subject_name': 'Physics', 'topic': 'Waves', 'marks': 3, 'question_text': 'Define diffraction.'}),
        Question({'db_id': 2, 'subject_name': 'Physics', 'topic': 'Fields', 'marks': 4, 'question_text': 'State Newton law of gravitation.'}),
      ];
      await tester.pumpWidget(_wrap(QuestionPager(title: 'QA Pack', questions: qs)));
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('1 / 2'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final next = find.text('Next');
      if (next.evaluate().isNotEmpty) {
        await tester.tap(next.first);
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('NotificationsSettingsPage renders autonomous status, toggles, and controls cleanly', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(_wrap(const NotificationsSettingsPage()));
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('Allow notifications'), findsOneWidget);
      expect(find.text('Send a test notification'), findsOneWidget);
      expect(find.text('Test in 15s'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('Midnight greeting (00:00-04:59) says Late night instead of Good morning', () {
      expect(TodayScreen.greetingForHour(0, 'Mustafa'), 'Late night, Mustafa');
      expect(TodayScreen.greetingForHour(3, 'Mustafa'), 'Late night, Mustafa');
      expect(TodayScreen.greetingForHour(5, 'Mustafa'), 'Good morning, Mustafa');
      expect(TodayScreen.greetingForHour(13, 'Mustafa'), 'Good afternoon, Mustafa');
      expect(TodayScreen.greetingForHour(21, 'Mustafa'), 'Good evening, Mustafa');
      expect(TodayScreen.moodLabelForHour(0, false), 'Late night · Online');
      expect(TodayScreen.moodLabelForHour(0, true), 'Offline');
    });

    testWidgets('Already answered QuestionCard hides prior picks/outcomes and prevents spam retries', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final answeredQ = Question({
        'db_id': 901,
        'subject_name': 'Physics',
        'topic': 'Waves',
        'level': 'HL',
        'paper': 'Paper 2',
        'year': 2025,
        'marks': 4,
        'is_mcq': false,
        'mastery_status': 'wrong',
        'wrong_count': 2,
        'attempts_count': 2,
        'question_text': 'State the principle of superposition.',
      });

      await tester.pumpWidget(_wrap(Scaffold(body: QuestionCard(q: answeredQ))));
      await tester.pump(const Duration(milliseconds: 50));
      // Must NOT show prior pick/outcome or spammy Try again button on revisit!
      expect(find.text('Try again'), findsNothing);
      expect(find.textContaining('Previously'), findsNothing);
      expect(find.text('Review it'), findsNothing);
      // Opening Markscheme reveals clean neutral self-grade controls
      await tester.tap(find.text('Markscheme'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('How did it go?'), findsOneWidget);
      expect(find.text('Full marks'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Single-finger drag on InkLayer draws a stroke instead of scrolling ListView', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final doc = InkDoc();
      final tools = InkTools()..tool = InkTool.pen..stylusOnly = false;
      final scroll = ScrollController();
      addTearDown(scroll.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: Scaffold(
            body: ListView(
              controller: scroll,
              children: [
                SizedBox(
                  height: 500,
                  child: InkLayer(doc: doc, tools: tools, surface: 'q', child: const ColoredBox(color: Colors.white)),
                ),
                const SizedBox(height: 1200),
              ],
            ),
          ),
        ),
      );

      // Drag vertically downward with 1 finger directly on the InkLayer
      await tester.drag(find.byType(InkLayer), const Offset(0, -140));
      await tester.pump(const Duration(milliseconds: 50));

      expect(doc.objects.length, 1, reason: 'Single-finger drag must record a pen stroke');
      expect(scroll.offset, 0.0, reason: 'Single-finger drag on InkLayer must NOT scroll parent ListView');
      expect(tester.takeException(), isNull);
    });

    test('OfflineVaultMeta default pinnedSubjects copy & sort never throws UnmodifiableList error', () {
      const meta = OfflineVaultMeta();
      final copied = List<String>.from(meta.pinnedSubjects)..sort();
      expect(copied, isEmpty);
    });
  });

  group('PDF Builder All-6-Palettes + Transparent PNG + Notification Pool Integrity', () {
    test('PackPdfEngine builds valid PDF across all 6 palettes with embedded RGBA data-URI diagram', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final tmp = await Directory.systemTemp.createTemp('pp_all_palettes_');
      try {
        final store = OfflineStore.instance;
        store.configureTestDirectories(tmp);
        store.setUserScope(88);
        final api = Api.instance..baseUrl = 'http://127.0.0.1:9';
        final dataUri = 'data:image/png;base64,${base64Encode(_transparentPng)}';

        final sampleQs = [
          {
            'db_id': 201,
            'title': 'Circuit Diagram Analysis',
            'subject_name': 'Physics',
            'topic': 'Electricity',
            'marks': 5,
            'question_text': 'Calculate total resistance across R1 and R2.',
            'answer_text': 'R_total = R1 + R2 = 12 ohms.',
            'question_urls': [dataUri],
            'markscheme_urls': [dataUri],
          },
        ];

        for (final pal in kPdfPalettes) {
          final saved = await PackPdfEngine.buildAndSave(
            api: api,
            store: store,
            questionIds: const [201],
            meta: {
              'pack_title': 'Palette ${pal.label}',
              'pack_subtitle': 'QA Verification',
              'subject_header': 'IB Physics HL',
              'theme': pal.id,
              'dot_style': 'dot_5mm',
              'include_working_space': true,
              'link_continuation_pages': true,
            },
            fallbackQuestions: sampleQs,
          );
          final bytes = await File(saved.filePath).readAsBytes();
          expect(Api.isValidPdfBytes(bytes), isTrue, reason: 'Invalid PDF for palette ${pal.id}');
          expect(bytes.length, greaterThan(1500), reason: 'PDF too small for palette ${pal.id}');
        }
        expect((await store.listLocalPdfs()).length, kPdfPalettes.length);
      } finally {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });

    test('Offline Duolingo-style reminder pool never repeats back-to-back over 14 days', () {
      int lastIdx = -1;
      final bodies = <String>{};
      for (var day = 0; day < 14; day++) {
        final (msg, idx) = NotificationService.pickOfflineReminder(
          firstName: 'Mustafa',
          weakTopic: 'Electromagnetism',
          weakSubject: 'Physics',
          mistakes: 5,
          streak: 4,
          lastIndex: lastIdx,
          seed: day,
        );
        if (lastIdx >= 0) {
          expect(idx, isNot(lastIdx), reason: 'Back-to-back repeat on day $day');
        }
        expect(msg.$1.contains('Mustafa'), isTrue);
        expect(msg.$2.isNotEmpty, isTrue);
        bodies.add(msg.$2);
        lastIdx = idx;
      }
      expect(bodies.length, greaterThanOrEqualTo(5));
    });
  });
}
