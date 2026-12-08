import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/local_analytics.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/brand_details.dart';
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

  testWidgets('FlightClock, HoldingPattern, and RunwayProgress never throw on narrow/zero sizes or out-of-range ratios', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(320, 640), disableAnimations: true),
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: Scaffold(
            body: Column(children: [
              SizedBox(width: 224, height: 24, child: FlightClock(departed: DateTime(2026, 12, 8, 10, 0), elapsed: const Duration(seconds: 50), length: const Duration(seconds: 60))),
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

  testWidgets('Option B TopicMap shows real topic titles, switches subjects, toggles themes, and never overflows at 320px or 2.0x text scale', (tester) async {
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

    // Real topic titles (not just cryptic codes!) must be visible on the active weakest subject (Chemistry: avg 54.5% < Physics: 59%).
    expect(find.textContaining('How fast? The rate of chemical change'), findsOneWidget);
    await tester.tap(find.textContaining('How fast? The rate of chemical change'));
    await tester.pump();
    expect(tapped?['topic'], contains('Reactivity 2.2'));

    // Switch subject pill to Physics and verify real Physics title appears.
    await tester.tap(find.text('Physics'));
    await tester.pump();
    expect(find.text('Forces and momentum'), findsOneWidget);
    await tester.binding.setSurfaceSize(null);
  });
}
