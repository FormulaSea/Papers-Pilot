import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/local_analytics.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/brand_details.dart';
import 'package:paperpilot/widgets/lanterns.dart';
import 'package:paperpilot/widgets/topic_map.dart';

void main() {
  test('offline home carries totals so Today does not read 0 offline', () {
    final qs = [
      {'id': 1, 'subject_name': 'Physics', 'topic': 'A.1 Kinematics', 'mastery_status': 'correct'},
      {'id': 2, 'subject_name': 'Physics', 'topic': 'A.1 Kinematics', 'mastery_status': 'wrong'},
      {'id': 3, 'subject_name': 'Physics', 'topic': 'A.2 Forces', 'mastery_status': 'partial'},
      {'id': 4, 'subject_name': 'Physics', 'topic': 'A.2 Forces', 'mastery_status': 'unseen'},
    ];
    final home = LocalAnalytics.buildOfflineHome(qs, const []);
    final totals = home['totals'] as Map;
    expect(totals['attempted'], 3);
    expect(totals['mistakes'], 2);
  });

  testWidgets('SplitFlap under disableAnimations & 2.0x text scale mounts cleanly without setState-in-initState or timer leak', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(360, 780),
          disableAnimations: true,
          textScaler: TextScaler.linear(2.0),
        ),
        child: MaterialApp(
          theme: buildTheme(PPTheme.midnight, accentFor(PPTheme.midnight, 'clay')),
          home: const Scaffold(
            body: Center(child: SplitFlap('042', size: 13)),
          ),
        ),
      ),
    );
    expect(find.text('4'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('IncenseClock, HoldingPattern, and RunwayProgress never throw on narrow/zero sizes or out-of-range ratios', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(320, 640), disableAnimations: true),
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: Scaffold(
            body: Column(children: [
              SizedBox(width: 224, height: 24, child: IncenseClock(started: DateTime(2026, 12, 8, 10, 0), elapsed: const Duration(seconds: 50), length: const Duration(seconds: 60))),
              const SizedBox(width: 0, height: 0, child: HoldingPattern(height: 0)),
              const SizedBox(width: 16, height: 30, child: RunwayProgress(done: 8, total: 4)),
            ]),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('TopicMap shows real topic titles, opens and closes subjects, has a table, and never overflows at 320px or 2.0x text scale', (tester) async {
    final topics = [
      {'subject_name': 'IB Physics', 'topic': 'A.1 Kinematics', 'attempted': 6, 'mastery_pct': 82.0},
      {'subject_name': 'IB Physics', 'topic': 'A.2 Forces and momentum', 'attempted': 5, 'mastery_pct': 36.0},
      {'subject_name': 'IB Physics', 'topic': 'B.1 Thermal energy transfers', 'attempted': 0, 'mastery_pct': 0.0},
      {'subject_name': 'IB Chemistry', 'topic': 'Structure 1.1 Models of the particulate nature of matter', 'attempted': 4, 'mastery_pct': 64.0},
      {'subject_name': 'IB Chemistry', 'topic': 'Reactivity 2.2 How fast? The rate of chemical change', 'attempted': 3, 'mastery_pct': 45.0},
    ];
    Map<String, dynamic>? tapped;

    for (final cfg in const [
      (Size(320, 568), 1.0),
      (Size(360, 780), 1.0),
      (Size(390, 844), 1.5),
      (Size(360, 780), 2.0),
      (Size(768, 1024), 1.0),
    ]) {
      await tester.binding.setSurfaceSize(cfg.$1);
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(size: cfg.$1, textScaler: TextScaler.linear(cfg.$2), disableAnimations: true),
          child: MaterialApp(
            theme: buildTheme(PPTheme.midnight, accentFor(PPTheme.midnight, 'clay')),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: TopicMap(topics: topics, onTap: (t) => tapped = t),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'Overflow or error at ${cfg.$1} @ ${cfg.$2}x');
    }

    // The first two subjects start open, as on the website; a tile opens its topic.
    final rates = find.text('How fast? The rate of chemical change');
    expect(rates, findsOneWidget);
    await tester.ensureVisible(rates);
    await tester.tap(rates);
    await tester.pump();
    expect(tapped?['topic'], contains('Reactivity 2.2'));

    // A subject's own row closes it; "Close all" and "Expand all" work on every subject.
    await tester.ensureVisible(find.text('Chemistry'));
    await tester.tap(find.text('Chemistry'));
    await tester.pump();
    expect(rates, findsNothing);
    expect(find.text('Forces and momentum'), findsOneWidget);
    await tester.ensureVisible(find.text('Expand all'));
    await tester.tap(find.text('Expand all'));
    await tester.pump();
    expect(rates, findsOneWidget);
    await tester.tap(find.text('Close all'));
    await tester.pump();
    expect(find.text('Forces and momentum'), findsNothing);

    // The same topics as a table.
    await tester.tap(find.text('Table'));
    await tester.pump();
    expect(find.text('A.2 Forces and momentum'), findsOneWidget);
    await tester.binding.setSurfaceSize(null);
  });

  test('topicTitle strips duplicate single-number prefix and Note.topic strips duplicate [SL] [SL]', () {
    expect(topicTitle('1. Algebra', code: '1'), 'Algebra');
    expect(topicTitle('A.2 Forces and momentum', code: 'A.2'), 'Forces and momentum');
    final n = Note({'topic': 'Models of Bonding & Structure · The Ionic Model [SL] [SL]'});
    expect(n.topic, 'Models of Bonding & Structure · The Ionic Model [SL]');
  });

  test('resolveTopicUnitByName categorizes IB 2025 unnumbered, single-number, and ExamMate topics with zero Other topics', () {
    // Chemistry FA2025 & legacy (the exact bug from user screenshot!)
    final r34 = resolveTopicUnitByName('IB Chemistry', 'Electron-pair Sharing Reactions');
    expect(r34.key, 'R3');
    expect(r34.code, 'R3.4');
    expect(resolveTopicUnitByName('IB Chemistry', '1. Structure: Models of particulate matter & bonding').key, 'S1');
    expect(resolveTopicUnitByName('IB Chemistry', 'Measuring Enthalpy Changes').key, 'R1');
    expect(resolveTopicUnitByName('IB Chemistry', 'The Covalent Model').key, 'S2');
    expect(resolveTopicUnitByName('IB Chemistry', 'Periodic Table').key, 'S3');
    expect(resolveTopicUnitByName('IB Chemistry', 'How Fast? The Rate of Chemical Change').key, 'R2');

    // Physics FA2025 & single-number
    expect(resolveTopicUnitByName('IB Physics', '1. Space, time & motion (Kinematics & Mechanics)').key, 'A');
    expect(resolveTopicUnitByName('IB Physics', '2. The particulate nature of matter (Thermal & Gas Laws)').key, 'B');
    expect(resolveTopicUnitByName('IB Physics', '3. Wave behaviour & Imaging').key, 'C');
    expect(resolveTopicUnitByName('IB Physics', '4. Fields (Gravitational, Electric & Magnetic)').key, 'D');
    expect(resolveTopicUnitByName('IB Physics', '5. Nuclear & quantum physics').key, 'E');
    expect(resolveTopicUnitByName('IB Physics', 'Simple Harmonic Motion').code, 'C.1');

    // Math AA: 1.1, single-number, legacy 6.1 Calculus, and ExamMate chapter names -> Units 1..5
    expect(resolveTopicUnitByName('IB Mathematics: Analysis & Approaches', '1. Algebra').key, 'T1');
    expect(resolveTopicUnitByName('IB Mathematics: Analysis & Approaches', 'Quadratics').key, 'T2');
    expect(resolveTopicUnitByName('IB Mathematics: Analysis & Approaches', 'Vectors - Lines - Planes').key, 'T3');
    expect(resolveTopicUnitByName('IB Mathematics: Analysis & Approaches', 'Probability').key, 'T4');
    expect(resolveTopicUnitByName('IB Mathematics: Analysis & Approaches', '6.1 Differentiation').key, 'T5');
    expect(resolveTopicUnitByName('IB Mathematics: Analysis & Approaches', 'Differential Equations').key, 'T5');
    expect(resolveTopicUnitByName('IB Mathematics: Analysis & Approaches', 'Complex Numbers').key, 'T1');
  });
}
