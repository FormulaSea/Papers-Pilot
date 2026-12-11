import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/local_analytics.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/notification_service.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/pack_pdf_engine.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/screens/cloud_offline_settings.dart';
import 'package:paperpilot/screens/login_screen.dart';
import 'package:paperpilot/screens/question_card.dart';
import 'package:paperpilot/screens/shell.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/ink.dart';
import 'package:paperpilot/widgets/tearable_boarding_pass.dart';

/// setSurfaceSize no longer drives MediaQuery; size the view itself at 1x.
void _setView(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
}

void main() {
  test('every theme has the same six accent ids', () {
    final ids = kAccents[PPTheme.light]!.map((a) => a.id).toSet();
    expect(ids.length, 6);
    for (final t in PPTheme.values) {
      expect(kAccents[t]!.map((a) => a.id).toSet(), ids);
    }
  });

  test('PDF paper palettes expose all 6 editorial palettes and normalize aliases', () {
    expect(kPdfPalettes.length, 6);
    expect(pdfPaletteById('white').id, 'classic');
    expect(pdfPaletteById('cream').id, 'warm_ivory');
    expect(pdfPaletteById('sage').id, 'botanical_sage');
    expect(pdfPaletteById('plum').id, 'dusty_plum');
    expect(pdfPaletteById('midnight').id, 'night');
    expect(pdfPaletteById('slate').id, 'night');
    expect(pdfPaletteById('dusk_plum').id, 'midnight_plum');
    expect(pdfPaletteById('night').isDark, isTrue);
    expect(pdfPaletteById('midnight_plum').lutBg, isNotNull);
    expect(pdfPaletteById('botanical_sage').isTintedLight, isTrue);
  });

  test('InkDoc supports undo/redo, multi-touch revert, and scoped surface clear', () {
    final doc = InkDoc();
    doc.checkpoint();
    doc.objects.add({'id': 'a', 'type': 'pen', 'surface': 'q', 'points': [[0.1, 0.1], [0.2, 0.2]]});
    doc.objects.add({'id': 'b', 'type': 'pen', 'surface': 'sp', 'points': [[0.3, 0.3], [0.4, 0.4]]});
    doc.changed();
    expect(doc.objects.length, 2);

    // Scoped clear removes only 'q' strokes
    doc.clearSurface('q');
    expect(doc.objects.map((o) => o['id']).toList(), ['b']);
    expect(doc.deletedIds.contains('a'), isTrue);

    // Undo restores 'a'
    doc.undo();
    expect(doc.objects.length, 2);

    // Multi-touch false-tap revert
    doc.checkpoint();
    doc.objects.add({'id': 'stray', 'type': 'pen', 'surface': 'sp', 'points': [[0.5, 0.5]]});
    doc.revertLastCheckpoint();
    expect(doc.objects.any((o) => o['id'] == 'stray'), isFalse);
  });

  test('Question falls back to reconstructed_text and User preserves uiPrefs', () {
    final q = Question({
      'db_id': 42,
      'reconstructed_text': 'Find the derivative of x^2.',
      'marks_verified': false,
      'difficulty_score': 78.5,
    });
    expect(q.id, 42);
    expect(q.text, 'Find the derivative of x^2.');
    expect(q.marksVerified, isFalse);
    expect(q.difficultyScore, 78.5);

    final u = User.fromJson({
      'id': 7,
      'username': 'ada',
      'display_name': 'Ada',
      'ui_prefs': {'theme': 'midnight', 'accent': 'violet'},
    });
    expect(u.uiPrefs['theme'], 'midnight');
    final u2 = u.copyWith(displayName: 'Ada L.');
    expect(u2.displayName, 'Ada L.');
    expect(u2.uiPrefs['accent'], 'violet');
  });

  testWidgets('LoginScreen builds offline without google_fonts network errors', (tester) async {
    final state = AppState()..auth = AuthStatus.signedOut;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: const LoginScreen(),
        ),
      ),
    );
    expect(find.text('Sign in'), findsWidgets);
    expect(find.text('Username'), findsOneWidget);
  });

  testWidgets('InkToolbar toggles Pen Width sublayer cleanly', (tester) async {
    final tools = InkTools()..tool = InkTool.pen;
    final doc = InkDoc();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(PPTheme.midnight, accentFor(PPTheme.midnight, 'clay')),
        home: Scaffold(
          body: Center(
            child: InkToolbar(tools: tools, doc: doc, onDone: () {}),
          ),
        ),
      ),
    );
    expect(find.text('Fine'), findsNothing);
    tools.toggleSubpanel('pen');
    await tester.pump();
    expect(find.text('Fine'), findsOneWidget);
    expect(find.text('Bold'), findsOneWidget);
  });

  test('OfflineStore vault query engine + LocalAnalytics deterministic report', () async {
    final tmp = await Directory.systemTemp.createTemp('pp_offline_test_');
    try {
      final store = OfflineStore.instance;
      store.configureTestDirectories(tmp);
      store.setUserScope(99);

      await store.writeVaultQuestions([
        {
          'db_id': 1,
          'subject_name': 'Physics',
          'topic': 'Mechanics',
          'level': 'HL',
          'paper': 'Paper 1A',
          'is_mcq': true,
          'year': 2024,
          'marks': 1,
          'difficulty': 'medium',
          'mastery_status': 'wrong',
          'wrong_count': 2,
          'is_bookmarked': true,
        },
        {
          'db_id': 2,
          'subject_name': 'Physics',
          'topic': 'Waves',
          'level': 'HL',
          'paper': 'Paper 2',
          'is_mcq': false,
          'year': 2025,
          'marks': 6,
          'difficulty': 'hard',
          'mastery_status': 'correct',
          'wrong_count': 0,
        },
        {
          'db_id': 3,
          'subject_name': 'Chemistry',
          'topic': 'Bonding',
          'level': 'SL',
          'paper': 'Paper 1',
          'is_mcq': true,
          'year': 2023,
          'marks': 1,
          'difficulty': 'easy',
          'mastery_status': 'unseen',
          'wrong_count': 0,
        },
      ]);

      final res = await store.queryOfflineBank(subject: 'Physics', status: 'mistakes');
      expect(res['total_matching'], 1);
      expect((res['questions'] as List).length, 1);

      final p1 = await store.queryOfflinePaper1();
      expect(p1.length, 2);

      // Update local attempt & check deterministic report
      await store.updateOfflineQuestion(3, {'mastery_status': 'correct', 'attempts_count': 1});
      await store.recordLocalAttempt(qid: 3, subject: 'Chemistry', topic: 'Bonding', status: 'correct', marksAwarded: 1, maxMarks: 1);

      final vq = await store.readVaultQuestions();
      final la = await store.readLocalAttempts();
      final an = LocalAnalytics.buildOfflineAnalytics(vq);
      expect(an['is_offline_deterministic'], isTrue);
      expect((an['kpis'] as Map)['attempted'], 3);
      expect((an['kpis'] as Map)['mistakes'], 1);
      // Mechanics has a wrong attempt so it must rank #1 priority recommendation!
      expect(((an['recommendations'] as List).first as Map)['topic'], 'Mechanics');

      final home = LocalAnalytics.buildOfflineHome(vq, la);
      expect((home['streak'] as Map)['today_distinct_questions'], 1);
      expect((home['subject_cards'] as List).length, 2);

      final plan = LocalAnalytics.buildOfflineStudyPlan(vq, la);
      expect(plan['enabled'], isTrue);
      expect((plan['today_schedule'] as List).isNotEmpty, isTrue);

      // Logout wipe clears vault completely
      await store.purgeAllUserData();
      store.setUserScope(99);
      expect(await store.readVaultQuestions(), isEmpty);
    } finally {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    }
  });

  test('NotificationPrefs roundtrip and defaults stay valid', () {
    const p = NotificationPrefs();
    expect(p.enabled, isTrue);
    expect(p.aiCoachArtifacts, isTrue);
    expect(p.formattedTime, '19:30');

    final custom = p.copyWith(reminderHour: 21, reminderMinute: 5, aiCoachArtifacts: false, examBriefing: false);
    final decoded = NotificationPrefs.fromJson(custom.toJson());
    expect(decoded.formattedTime, '21:05');
    expect(decoded.aiCoachArtifacts, isFalse);
    expect(decoded.examBriefing, isFalse);

    // Offline reminder pool directly addresses student by name & avoids repeating back-to-back.
    final (first, idx1) = NotificationService.pickOfflineReminder(
      firstName: 'Mustafa',
      weakTopic: 'Mechanics',
      weakSubject: 'Physics',
      mistakes: 4,
      streak: 3,
      seed: 0,
    );
    expect(first.$1.contains('Mustafa'), isTrue);
    final (second, idx2) = NotificationService.pickOfflineReminder(
      firstName: 'Mustafa',
      weakTopic: 'Mechanics',
      weakSubject: 'Physics',
      mistakes: 4,
      streak: 3,
      lastIndex: idx1,
      seed: 0,
    );
    expect(idx2, isNot(idx1));
    expect(second.$1.contains('Mustafa'), isTrue);
  });

  testWidgets('Tablet landscape (1280x800) & portrait (800x1280) render rail, vault, notifications & 2x2 MCQ cleanly', (tester) async {
    final state = AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({
        'id': 1,
        'username': 'tablet_student',
        'display_name': 'Ada Lovelace',
        'my_subjects': [
          {'subject': 'Physics', 'level': 'HL'},
          {'subject': 'Chemistry', 'level': 'HL'},
        ],
      });

    // 1) Landscape Tablet (1280x800) — AppShell uses left rail without bottom nav overflow
    _setView(tester, const Size(1280, 800));
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: state),
          ChangeNotifierProvider.value(value: Updater()),
        ],
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: const AppShell(),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Today'), findsOneWidget);
    // Tablet rail splits Practice into Questions / Cards / Packs.
    expect(find.text('Questions'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 2) Compact split-screen tablet (700x500) — scrollable rail does not overflow
    _setView(tester, const Size(700, 500));
    await tester.pump();
    expect(tester.takeException(), isNull);

    // 3) Cloud & Offline Vault + Notifications on 1280x800 landscape
    _setView(tester, const Size(1280, 800));
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: const OfflineVaultPage(),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Offline downloads'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: const NotificationsSettingsPage(),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Notifications'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 4) QuestionCard MCQ renders 2x2 grid cleanly on 800x1280 portrait tablet
    _setView(tester, const Size(800, 1280));
    final mcq = Question({
      'db_id': 77,
      'subject_name': 'Physics',
      'topic': 'Mechanics',
      'level': 'HL',
      'paper': 'Paper 1A',
      'year': 2025,
      'marks': 1,
      'is_mcq': true,
      'mcq_answer': 'B',
      'question_text': 'What is the SI unit of impulse?',
    });
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: Scaffold(body: QuestionCard(q: mcq)),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('A'), findsOneWidget);
    expect(find.text('D'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('GoodNotes engine: highlighter auto-straighten, hold-to-snap shapes & duplicateSelected', () {
    // 1. Nearly horizontal highlighter swipe flattens cleanly to a straight 2-point line
    final hl = smoothHighlighterPoints([
      [0.10, 0.40],
      [0.25, 0.405],
      [0.45, 0.398],
      [0.65, 0.402],
      [0.80, 0.401],
    ]);
    expect(hl.length, 2);
    expect(hl[0][1], hl[1][1]);

    // 2. Straight freehand pen stroke snaps to crisp `line`
    final snappedLine = trySnapFreehandShape({
      'id': 's1',
      'type': 'pen',
      'color': '#2563eb',
      'width': 0.0042,
      'points': [
        [0.10, 0.20, 0.8],
        [0.20, 0.201, 0.85],
        [0.30, 0.199, 0.9],
        [0.40, 0.202, 0.85],
        [0.50, 0.20, 0.8],
        [0.60, 0.201, 0.8],
      ],
    });
    expect(snappedLine, isNotNull);
    expect(snappedLine!['type'], 'line');

    // 3. Closed circle-like stroke snaps to `ellipse`
    final circlePts = <List<double>>[];
    for (var i = 0; i <= 16; i++) {
      final ang = i * (2 * 3.14159265 / 16);
      circlePts.add([0.5 + 0.15 * (ang == 0 ? 1.0 : (i == 4 ? 0.0 : (i == 8 ? -1.0 : (i == 12 ? 0.0 : (i < 4 ? 0.7 : (i < 8 ? -0.7 : (i < 12 ? -0.7 : 0.7))))))),
          0.5 + 0.15 * (i == 0 || i == 8 || i == 16 ? 0.0 : (i == 4 ? 1.0 : (i == 12 ? -1.0 : (i < 8 ? 0.7 : -0.7))))]);
    }
    final snappedCircle = trySnapFreehandShape({
      'id': 's2',
      'type': 'pen',
      'color': '#2563eb',
      'width': 0.0042,
      'points': circlePts,
    });
    expect(snappedCircle, isNotNull);
    expect(snappedCircle!['type'], 'ellipse');

    // 4. duplicateSelected clones & offsets cleanly
    final doc = InkDoc(objects: [
      {'id': 't1', 'type': 'text', 'x': 0.2, 'y': 0.3, 'text': 'Force = ma', 'font': 'serif', 'bold': true},
    ]);
    doc.select('t1');
    doc.duplicateSelected();
    expect(doc.objects.length, 2);
    expect(doc.selectedId, isNot('t1'));
    expect(doc.selectedObject!['text'], 'Force = ma');
    expect((doc.selectedObject!['x'] as double), greaterThan(0.2));
  });

  test('Api.isValidPdfBytes rejects HTML/JSON and Api.isSameOrigin protects external B2/R2 URLs', () {
    expect(Api.isValidPdfBytes(Uint8List.fromList('<html>502 Bad Gateway</html>'.codeUnits)), isFalse);
    expect(Api.isValidPdfBytes(Uint8List.fromList('{"url":"https://example.com/a.pdf"}'.codeUnits)), isFalse);
    expect(Api.isValidPdfBytes(Uint8List.fromList('%PDF-1.7\n1 0 obj\n<<>>\nendobj'.codeUnits)), isTrue);

    final api = Api.instance;
    api.baseUrl = 'https://ibpaperpilot.onrender.com';
    expect(api.isSameOrigin('/api/notes/1/pdf'), isTrue);
    expect(api.isSameOrigin('https://ibpaperpilot.onrender.com/api/assets/42'), isTrue);
    expect(api.isSameOrigin('https://f005.backblazeb2.com/file/paperpilot/note.pdf'), isFalse);
  });

  test('PackPdfEngine builds valid A4 PDFs on-device across classic & night palettes without MultiPage assertion errors', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final tmp = await Directory.systemTemp.createTemp('pp_pdf_build_test_');
    try {
      final store = OfflineStore.instance;
      store.configureTestDirectories(tmp);
      store.setUserScope(77);
      final api = Api.instance..baseUrl = 'http://127.0.0.1:9'; // forces instant fallback to fallbackQuestions

      final sampleQs = [
        {
          'db_id': 101,
          'title': 'Kinematics — Free Fall',
          'subject_name': 'Physics',
          'topic': 'Mechanics',
          'marks': 4,
          'question_text': 'A ball is dropped from rest from a height of 20 m. Calculate its impact velocity.',
          'answer_text': 'v = sqrt(2gh) = sqrt(2 * 9.81 * 20) = 19.8 m/s.',
          'question_urls': const <String>[],
          'markscheme_urls': const <String>[],
        },
        {
          'db_id': 102,
          'title': 'Atomic Structure — Shells',
          'subject_name': 'Chemistry',
          'topic': 'Structure 1',
          'marks': 1,
          'is_mcq': true,
          'mcq_answer': 'D',
          'question_text': 'Maximum electrons in n=4 shell? A. 8  B. 16  C. 18  D. 32',
          'question_urls': const <String>[],
          'markscheme_urls': const <String>[],
        },
      ];

      for (final palette in const ['classic', 'night']) {
        final saved = await PackPdfEngine.buildAndSave(
          api: api,
          store: store,
          questionIds: const [101, 102],
          meta: {
            'pack_title': 'Test Pack $palette',
            'pack_subtitle': 'Unit Test',
            'subject_header': 'IB Physics',
            'theme': palette,
            'dot_style': 'grid_5mm',
            'include_working_space': true,
            'link_continuation_pages': true,
          },
          fallbackQuestions: sampleQs,
        );
        final file = File(saved.filePath);
        expect(await file.exists(), isTrue);
        final bytes = await file.readAsBytes();
        expect(Api.isValidPdfBytes(bytes), isTrue);
        expect(bytes.length, greaterThan(1500));
      }
      final listed = await store.listLocalPdfs();
      expect(listed.length, 2);
    } finally {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    }
  });

  testWidgets('Full interactive navigation crawl across all tabs on phone (412x915) with atmospheric Today UI', (tester) async {
    final state = AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({
        'id': 5,
        'username': 'e2e_student',
        'display_name': 'Mustafa',
        'my_subjects': [
          {'subject': 'Physics', 'level': 'HL'},
          {'subject': 'Chemistry', 'level': 'SL'},
        ],
      });

    _setView(tester, const Size(412, 915));
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: state),
          ChangeNotifierProvider.value(value: Updater()),
        ],
        child: MaterialApp(
          theme: buildTheme(PPTheme.midnight, accentFor(PPTheme.midnight, 'violet')),
          home: const AppShell(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);

    // Crawl every bottom nav tab and verify zero layout/runtime exceptions
    for (final label in const ['Practice', 'Notes', 'You', 'Today']) {
      await tester.tap(find.text(label).last);
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('InkLayer in unbounded ListView normalizes touch to exact live RenderBox height (no vertical offset)', (tester) async {
    _setView(tester, const Size(400, 900));
    addTearDown(tester.view.reset);

    final tools = InkTools()..tool = InkTool.pen;
    final doc = InkDoc();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
        home: Scaffold(
          body: ListView(
            children: [
              InkLayer(
                tools: tools,
                doc: doc,
                surface: 'q',
                child: const SizedBox(width: 400, height: 800),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    // Touch at y=400 on an 800px-tall child -> normalized y MUST be 0.500 (not 400 / 565.6 = 0.707!).
    final g = await tester.startGesture(const Offset(200, 400));
    await tester.pump(const Duration(milliseconds: 20));
    await g.moveTo(const Offset(220, 400));
    await tester.pump(const Duration(milliseconds: 20));
    await g.up();
    await tester.pump();

    expect(doc.objects, isNotEmpty);
    final pts = doc.objects.first['points'] as List;
    final firstY = ((pts.first as List)[1] as num).toDouble();
    expect(firstY, closeTo(0.5, 0.015));
  });

  testWidgets('TearableBoardingPass tracks midway tear, continues tearing, navigates on full tear, and resets on generation bump', (tester) async {
    _setView(tester, const Size(400, 800));
    addTearDown(tester.view.reset);

    var tornCount = 0;
    var gen = 0;
    late StateSetter setHostState;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(PPTheme.midnight, accentFor(PPTheme.midnight, 'clay')),
        home: Scaffold(
          body: StatefulBuilder(builder: (context, setState) {
            setHostState = setState;
            return Padding(
              padding: const EdgeInsets.all(20),
              child: TearableBoardingPass(
                resetGeneration: gen,
                onTearComplete: () => tornCount++,
                topContent: const SizedBox(height: 110, child: Center(child: Text('TOP TICKET'))),
                stubContent: const SizedBox(height: 60, child: Center(child: Text('STUB CONTENT'))),
              ),
            );
          }),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Slide to tear'), findsOneWidget);

    // Drag halfway across (~180px of 360px card) and release -> stays torn (does not snap back!) & swings under gravity
    final stubCenter = tester.getCenter(find.text('STUB CONTENT'));
    final g1 = await tester.startGesture(Offset(stubCenter.dx - 120, stubCenter.dy));
    await g1.moveBy(const Offset(180, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g1.up();
    await tester.pump(const Duration(milliseconds: 120));

    expect(tornCount, 0);
    expect(find.textContaining('% torn'), findsOneWidget);

    // Continue tearing the rest of the way -> detaches and fires onTearComplete
    final g2 = await tester.startGesture(Offset(stubCenter.dx, stubCenter.dy));
    await g2.moveBy(const Offset(220, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g2.up();
    await tester.pump(const Duration(milliseconds: 350));

    expect(tornCount, 1);

    // Increment resetGeneration (e.g. refresh or tab change) -> regenerates cleanly to untorn state
    setHostState(() => gen++);
    await tester.pump();
    expect(find.text('Slide to tear'), findsOneWidget);
  });

  test('UpdateInfo resolves exact device ABI, safely falls back to universal, and bundles skipped changelogs', () {
    final info = UpdateInfo.fromJson({
      'version': '1.3.0',
      'build': 10300,
      'min_build': 0,
      'apk_url': 'https://example.com/PaperPilot-1.3.0.apk',
      'sha256': 'univsha',
      'size': 73000000,
      'notes': 'Latest polish',
      'apks': {
        'arm64-v8a': {'url': 'https://example.com/arm64.apk', 'sha256': 'arm64sha', 'size': 25000000},
        'armeabi-v7a': {'url': 'https://example.com/arm32.apk', 'sha256': 'arm32sha', 'size': 24000000},
        'x86_64': {'url': 'https://example.com/x64.apk', 'sha256': 'x64sha', 'size': 26000000},
        'universal': {'url': 'https://example.com/PaperPilot-1.3.0.apk', 'sha256': 'univsha', 'size': 73000000},
      },
      'history': [
        {'version': '1.3.0', 'build': 10300, 'notes': 'Latest polish'},
        {'version': '1.2.0', 'build': 10200, 'notes': 'Plum theme & tear-off ticket'},
        {'version': '1.1.0', 'build': 10100, 'notes': 'Offline PDFs & flashcards'},
      ],
    });

    // Modern 64-bit Android phone
    expect(info.resolveForAbis(const ['arm64-v8a', 'armeabi-v7a']).abi, 'arm64-v8a');
    expect(info.resolveForAbis(const ['arm64-v8a', 'armeabi-v7a']).size, 25000000);
    // 32-bit-only Android OS on budget/older hardware
    expect(info.resolveForAbis(const ['armeabi-v7a', 'armeabi']).abi, 'armeabi-v7a');
    // x86_64 tablet / Chromebook / emulator
    expect(info.resolveForAbis(const ['x86_64', 'x86']).abi, 'x86_64');
    // Unknown/future ABI or empty list -> safe universal fallback
    expect(info.resolveForAbis(const ['riscv64']).abi, 'universal');
    expect(info.resolveForAbis(const []).abi, 'universal');

    // User skipping multiple versions sees bundled changelog for all missed releases
    final bundled = info.notesSince(10000);
    expect(bundled, contains('v1.3.0 — Latest polish'));
    expect(bundled, contains('v1.2.0 — Plum theme & tear-off ticket'));
    expect(bundled, contains('v1.1.0 — Offline PDFs & flashcards'));
    // User only 1 version behind sees plain latest notes
    expect(info.notesSince(10200), 'Latest polish');

    // Backwards-compatible legacy latest.json (no apks map or history)
    final legacy = UpdateInfo.fromJson({
      'version': '1.1.0',
      'build': 10100,
      'apk_url': 'https://example.com/legacy.apk',
      'sha256': 'legsha',
      'size': 70000000,
      'notes': 'Legacy note',
    });
    expect(legacy.resolveForAbis(const ['arm64-v8a']).url, 'https://example.com/legacy.apk');
    expect(legacy.notesSince(10000), 'Legacy note');
  });
}
