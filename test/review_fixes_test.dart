import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/local_analytics.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/brand_details.dart';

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
}
