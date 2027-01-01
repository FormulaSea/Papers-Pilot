import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/screens/plan_calendar_screen.dart';
import 'package:paperpilot/screens/settings_screen.dart';
import 'package:paperpilot/screens/today_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';

String _in(int days) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day + days).toIso8601String().substring(0, 10);
}

/// An IB Mocks plan in which a subject has no exam date yet, because the student has not confirmed one.
Map<String, dynamic> _plan({bool oneSet = false}) => {
      'enabled': true,
      'curriculum_mode': 'meb_ib',
      'mode': 'steady',
      'daily_minutes_target': 60,
      'validation': {'is_valid': true, 'issues': []},
      'today_schedule': [
        {'subject': 'IB Biology', 'topic': 'A1.1 Water', 'allocated_minutes': 20},
      ],
      'exam_calendar': [
        {'subject': 'IB Biology', 'exam_date': '', 'days_left': null, 'is_estimate': false, 'needs_confirm': true, 'no_mock': false, 'typed_date': _in(12), 'issues': ['confirm_date']},
        {'subject': 'IB Physics', 'exam_date': oneSet ? _in(9) : '', 'days_left': oneSet ? 9 : null, 'is_estimate': false, 'needs_confirm': false, 'no_mock': !oneSet, 'issues': []},
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, dynamic> plan;
  final sent = <Map<String, dynamic>>[];

  Future<void> load(WidgetTester t) async {
    for (var i = 0; i < 25; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> open(WidgetTester t, Widget screen) async {
    t.view.physicalSize = const Size(360, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    sent.clear();
    late Directory dir;
    late AppState app;
    await t.runAsync(() async {
      dir = Directory.systemTemp.createTempSync('pp_mocks_');
      OfflineStore.instance
        ..configureTestDirectories(dir)
        ..setUserScope(7);
      Api.instance
        ..baseUrl = 'http://pp.test'
        ..testClient = MockClient((r) async {
          if (r.method != 'GET' && r.url.path == '/api/study-plan/config') sent.add(jsonDecode(r.body) as Map<String, dynamic>);
          final body = switch (r.url.path) {
            '/api/study-plan' || '/api/study-plan/config' => plan,
            '/api/home' => {'totals': {'attempted': 12, 'cards_due': 0}, 'streak': {'current': 1}, 'recovery_key': true, 'subject_cards': []},
            _ => <String, dynamic>{},
          };
          return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
        });
      app = AppState()
        ..auth = AuthStatus.signedIn
        ..user = User.fromJson({'id': 7, 'username': 'u', 'my_subjects': [{'subject': 'IB Physics', 'level': 'HL'}, {'subject': 'IB Biology', 'level': 'SL'}]});
    });
    addTearDown(() => dir.existsSync() ? dir.deleteSync(recursive: true) : null);
    await t.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider(create: (_) => NavController()),
        ChangeNotifierProvider(create: (_) => Updater()),
      ],
      child: MaterialApp(theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')), home: Scaffold(body: screen)),
    ));
    await load(t);
  }

  Future<void> close(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('Today has no countdown without a date, and does not say the exams are over', (t) async {
    plan = _plan();
    await open(t, const TodayScreen());
    expect(find.text('Plan your day'), findsOneWidget);
    expect(find.text('Your exam dates have passed'), findsNothing);
    expect(find.text('Mocks in'), findsNothing);
    await close(t);
  });

  testWidgets('Today counts to the one date that is set', (t) async {
    plan = _plan(oneSet: true);
    await open(t, const TodayScreen());
    expect(find.text('Mocks in'), findsOneWidget);
    await close(t);
  });

  testWidgets('the calendar opens without a date', (t) async {
    plan = _plan();
    await open(t, PlanCalendarScreen(plan: plan, days: const [], onBlock: (_) {}, onSubject: (_) {}));
    await close(t);
  });

  testWidgets('the plan page offers to set the date and sends the day picked', (t) async {
    plan = _plan();
    await open(t, const StudyPlanPage());
    expect(find.text('Set date'), findsNWidgets(2));
    await t.tap(find.text('Set date').first);
    await load(t);
    await t.tap(find.text('Change date'));
    await load(t);
    await t.tap(find.text('OK'));
    await load(t);
    expect(sent.single['exam_dates'], {'IB Biology': matches(RegExp(r'^\d{4}-\d{2}-\d{2}$'))});
    await close(t);
  });
}
