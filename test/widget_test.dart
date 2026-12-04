import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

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
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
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
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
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
    expect(find.text('Practice'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 2) Compact split-screen tablet (700x500) — scrollable rail does not overflow
    await tester.binding.setSurfaceSize(const Size(700, 500));
    await tester.pump();
    expect(tester.takeException(), isNull);

    // 3) Cloud & Offline Vault + Notifications on 1280x800 landscape
    await tester.binding.setSurfaceSize(const Size(1280, 800));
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
    expect(find.text('Cloud & Offline Vault'), findsOneWidget);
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
    expect(find.text('Notifications & Coach'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 4) QuestionCard MCQ renders 2x2 grid cleanly on 800x1280 portrait tablet
    await tester.binding.setSurfaceSize(const Size(800, 1280));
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
}
