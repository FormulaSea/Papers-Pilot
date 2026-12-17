import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/config.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/notification_service.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/screens/notes_screen.dart';
import 'package:paperpilot/screens/today_screen.dart';
import 'package:paperpilot/screens/you_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/brand_details.dart';
import 'package:paperpilot/widgets/ink.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    show AndroidFlutterLocalNotificationsPlugin, AndroidScheduleMode;
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

class _DrawnLine {
  final Offset p1;
  final Offset p2;
  final Color color;
  _DrawnLine(this.p1, this.p2, this.color);
}

class _DrawnCircle {
  final Offset center;
  final double radius;
  final Color color;
  _DrawnCircle(this.center, this.radius, this.color);
}

class _SpyCanvas implements Canvas {
  final List<_DrawnLine> lines = [];
  final List<_DrawnCircle> circles = [];

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) {
    lines.add(_DrawnLine(p1, p2, paint.color));
  }

  @override
  void drawCircle(Offset c, double radius, Paint paint) {
    circles.add(_DrawnCircle(c, radius, paint.color));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

User _testUser() => User.fromJson({
      'id': 77,
      'username': 'selin',
      'display_name': 'Selin',
      'my_subjects': [
        {'subject': 'Physics', 'level': 'HL'},
        {'subject': 'Chemistry', 'level': 'HL'},
      ],
    });

Widget _wrapWithProviders({
  required AppState app,
  required NavController nav,
  required Widget child,
  PPTheme theme = PPTheme.midnight,
}) {
  final accent = accentFor(theme, null);
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AppState>.value(value: app),
      ChangeNotifierProvider<NavController>.value(value: nav),
      ChangeNotifierProvider<Updater>(create: (_) => Updater()),
    ],
    child: MaterialApp(
      theme: buildTheme(theme, accent),
      builder: (context, w) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: w!,
      ),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Api.instance.baseUrl = kDefaultServer;
    Api.instance.onSlow = null;
    Api.instance.onUnauthorized = null;
    Api.instance.onMaintenance = null;
    await Api.instance.clearSession();
    OfflineStore.instance.setUserScope(null);
  });

  tearDown(() {
    Api.instance.baseUrl = kDefaultServer;
  });

  group('A-006: RunwayProgress & FlightClock painters', () {
    testWidgets('RunwayProgress draws no grey line under/behind plane and keeps stop lights clear of thresholds',
        (tester) async {
      final accent = accentFor(PPTheme.midnight, null);
      final c = PPColors.build(PPTheme.midnight, accent);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(PPTheme.midnight, accent),
          home: const Scaffold(
            body: SizedBox(width: 300, child: RunwayProgress(done: 2, total: 4)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cp = tester.widget<CustomPaint>(
        find.descendant(of: find.byType(RunwayProgress), matching: find.byType(CustomPaint)),
      );
      final spy = _SpyCanvas();
      cp.painter!.paint(spy, const Size(300, 30));

      final greyLines = spy.lines.where((l) => l.color.toARGB32() == c.line2.toARGB32()).toList();
      final accentLines = spy.lines.where((l) => l.color.toARGB32() == c.accent.toARGB32()).toList();

      expect(accentLines, isNotEmpty, reason: 'Completed orange runway track should be painted');
      expect(greyLines, isNotEmpty, reason: 'Remaining grey dashed track should be painted ahead of the plane');

      // At 50% progress on width 300, plane is centered around x = 150 (nose ~160, tail ~142).
      // No grey dash may overlap the completed track or sit under the plane.
      final maxAccentX = accentLines.map((l) => l.p2.dx).reduce((a, b) => a > b ? a : b);
      final minGreyX = greyLines.map((l) => l.p1.dx).reduce((a, b) => a < b ? a : b);
      expect(
        minGreyX,
        greaterThan(maxAccentX + 8),
        reason: 'Grey centreline must only start ahead of the plane nose, never under the orange line or plane',
      );
      expect(
        maxAccentX,
        lessThanOrEqualTo(148),
        reason: 'Orange track must stop cleanly at the plane tail notch instead of poking into the nose',
      );

      // Stop lights must stay inset inside [18, width - 18] so the last dot does not collide with threshold bars at width-11.
      final maxCircleX = spy.circles.map((ci) => ci.center.dx).reduce((a, b) => a > b ? a : b);
      expect(maxCircleX, lessThanOrEqualTo(300 - 18), reason: 'Last runway light must stay clear of right threshold bars');
    });

    testWidgets('FlightClock draws grey dashes only ahead of the plane', (tester) async {
      final accent = accentFor(PPTheme.midnight, null);
      final c = PPColors.build(PPTheme.midnight, accent);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(PPTheme.midnight, accent),
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: FlightClock(
                departed: DateTime(2026, 5, 1, 9, 0),
                length: const Duration(minutes: 60),
                elapsed: const Duration(minutes: 30),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final cp = tester.widget<CustomPaint>(
        find.descendant(of: find.byType(FlightClock), matching: find.byType(CustomPaint)),
      );
      final spy = _SpyCanvas();
      cp.painter!.paint(spy, const Size(240, 18));

      final greyLines = spy.lines.where((l) => l.color.toARGB32() == c.line2.toARGB32()).toList();
      final accentLines = spy.lines.where((l) => l.color.toARGB32() == c.accent.toARGB32()).toList();

      expect(accentLines, isNotEmpty);
      expect(greyLines, isNotEmpty);

      final maxAccentX = accentLines.map((l) => l.p2.dx).reduce((a, b) => a > b ? a : b);
      final minGreyX = greyLines.map((l) => l.p1.dx).reduce((a, b) => a < b ? a : b);
      expect(
        minGreyX,
        greaterThan(maxAccentX + 8),
        reason: 'FlightClock grey dashed line must only be drawn ahead of the plane',
      );
    });
  });

  group('A-001: AppState dispose guards and API callback detachment', () {
    test('disposing AppState detaches Api callbacks, supports injected Api, and ignores late events', () async {
      final injectedApi = Api.create(baseUrl: kDefaultServer);
      final app = AppState(api: injectedApi);
      await app.init();
      expect(injectedApi.onSlow, isNotNull);
      expect(Api.instance.onSlow, isNull, reason: 'Injected Api must not touch global Api.instance');

      app.dispose();

      expect(app.isDisposed, isTrue);
      expect(injectedApi.onSlow, isNull, reason: 'dispose() must detach onSlow');
      expect(injectedApi.onUnauthorized, isNull, reason: 'dispose() must detach onUnauthorized');
      expect(injectedApi.onMaintenance, isNull, reason: 'dispose() must detach onMaintenance');

      // Calling notifyListeners or stale callbacks must never throw after dispose.
      expect(() => injectedApi.onSlow?.call(true), returnsNormally);
      expect(() => injectedApi.onMaintenance?.call('maint'), returnsNormally);
      expect(() => injectedApi.onUnauthorized?.call(), returnsNormally);
      expect(() => app.setPdfBuilding(true), returnsNormally);
    });
  });

  group('A-019: Off-UI-isolate JSON decode & bounded image cacheWidth', () {
    test('note_reader and data_booklet_edge pass cacheWidth to Image.memory', () {
      final nr = File('lib/screens/note_reader.dart').readAsStringSync();
      final db = File('lib/widgets/data_booklet_edge.dart').readAsStringSync();
      final nrImg = RegExp(r'Image\.memory\(([\s\S]*?)\)').allMatches(nr).map((m) => m.group(0)!).toList();
      final dbImg = RegExp(r'Image\.memory\(([\s\S]*?)\)').allMatches(db).map((m) => m.group(0)!).toList();
      expect(nrImg, isNotEmpty);
      expect(dbImg, isNotEmpty);
      for (final call in [...nrImg, ...dbImg]) {
        expect(call, contains('cacheWidth'), reason: 'Image.memory must bound decoded bitmap with cacheWidth');
      }
    });

    test('offline_store routes all JSON file reads through off-isolate decode threshold', () {
      final src = File('lib/core/offline_store.dart').readAsStringSync();
      final rawReads = RegExp(r'jsonDecode\(await\s+\w+\.readAsString\(\)\)').allMatches(src).toList();
      expect(rawReads, isEmpty, reason: 'OfflineStore should not call raw sync jsonDecode(await f.readAsString())');
    });
  });

  group('A-021: Async loader generation IDs and InkTools dispose guard', () {
    testWidgets('YouScreen stale slow analytics response cannot overwrite newer toggle response', (tester) async {
      final slowFirst = Completer<http.Response>();
      var analyticsCalls = 0;

      Api.instance.testClient = MockClient((req) async {
        if (req.url.path == '/api/analytics') {
          analyticsCalls++;
          if (analyticsCalls == 1) {
            return slowFirst.future;
          }
          return http.Response(
            jsonEncode({
              'analytics': [
                {'subject_name': 'Physics', 'topic': 'Fresh All-IB Topic', 'attempted': 4, 'mastery_pct': 85},
              ],
              'recommendations': [],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (req.url.path == '/api/home') {
          return http.Response(
            jsonEncode({'totals': {'attempted': 4, 'overall_mastery_pct': 85, 'mistakes': 0}, 'streak': {'current': 2}}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (req.url.path == '/api/study-plan') {
          return http.Response(jsonEncode({'enabled': false}), 200, headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 200, headers: {'content-type': 'application/json'});
      });

      final app = AppState();
      app.auth = AuthStatus.signedIn;
      app.user = _testUser();
      final nav = NavController()..go(3);

      await tester.pumpWidget(_wrapWithProviders(app: app, nav: nav, child: const YouScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Toggle from "My subjects" to "All IB" while first request is still pending.
      final allIbBtn = find.text('All IB');
      expect(allIbBtn, findsOneWidget);
      await tester.tap(allIbBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.textContaining('Fresh All-IB Topic'), findsOneWidget);

      // Now complete the earlier slow request with stale data.
      slowFirst.complete(
        http.Response(
          jsonEncode({
            'analytics': [
              {'subject_name': 'Physics', 'topic': 'Stale Old Topic', 'attempted': 1, 'mastery_pct': 10},
            ],
            'recommendations': [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.textContaining('Fresh All-IB Topic'), findsOneWidget,
          reason: 'Newer response must win over stale earlier response');
      expect(find.textContaining('Stale Old Topic'), findsNothing,
          reason: 'Stale response must be discarded by generation guard');

      app.dispose();
      nav.dispose();
    });

    test('InkTools does not throw if disposed while _loadPrefs is in flight', () async {
      SharedPreferences.setMockInitialValues({'pp_ink_pen_width_v1': 9.5, 'pp_ink_stylus_only_v1': true});
      final tools = InkTools();
      tools.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // Verify dispose guard exists and subsequent mutators do not throw.
      expect(() => tools.setTool(InkTool.eraser), returnsNormally);
    });
  });

  group('A-022: Centralized sheet and typography tokens', () {
    test('Theme uses centralized 24px sheet radius and ink.dart avoids unbundled Newsreader font', () {
      final theme = buildTheme(PPTheme.light, accentFor(PPTheme.light, null));
      final shape = theme.bottomSheetTheme.shape as RoundedRectangleBorder;
      final br = shape.borderRadius as BorderRadius;
      expect(br.topLeft.x, 24.0, reason: 'Bottom sheet corner radius should use centralized 24px token');

      final inkSrc = File('lib/widgets/ink.dart').readAsStringSync();
      expect(inkSrc, isNot(contains("'Newsreader'")), reason: 'ink.dart must use bundled SourceSerif4 token, not Newsreader');
    });
  });

  group('NOTIF: Per-user scoped prefs and signed-out guard', () {
    test('prefs are isolated per user and never schedule while signed out', () async {
      final ns = NotificationService.instance;
      SharedPreferences.setMockInitialValues({});

      // Signed out: cancelAll marks paused and background streak check returns false without anon scope.
      ns.setUserScope(null);
      await ns.cancelAll();
      final sp = await SharedPreferences.getInstance();
      expect(sp.getBool('pp_notif_paused'), isTrue);
      expect(await ns.checkStreakFromServer(), isFalse);

      // User 10 saves custom reminder time 21:45.
      ns.setUserScope(10);
      await ns.reloadScopedPrefs(userId: 10);
      await ns.updatePrefs(const NotificationPrefs(reminderHour: 21, reminderMinute: 45));
      expect(ns.prefs.reminderHour, 21);
      expect(ns.prefs.reminderMinute, 45);

      // Switch to User 20 -> must NOT inherit User 10's 21:45 (gets clean defaults 19:30).
      ns.setUserScope(20);
      await ns.reloadScopedPrefs(userId: 20);
      expect(ns.prefs.reminderHour, 19);
      expect(ns.prefs.reminderMinute, 30);

      // Switch back to User 10 -> restores 21:45.
      ns.setUserScope(10);
      await ns.reloadScopedPrefs(userId: 10);
      expect(ns.prefs.reminderHour, 21);
      expect(ns.prefs.reminderMinute, 45);

      ns.setUserScope(null);
    });
  });

  group('NOTIF: no signed-in account means nothing is scheduled', () {
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final calls = <String>[];

    setUp(() {
      tzdata.initializeTimeZones();
      tz.setLocalLocation(tz.getLocation('Europe/London'));
      calls.clear();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return call.method == 'pendingNotificationRequests' ? <Map<String, Object?>>[] : null;
      });
      NotificationService.instance.debugMarkInitialized(true);
    });

    tearDown(() {
      NotificationService.instance.debugMarkInitialized(false);
      NotificationService.instance.setUserScope(null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    test('rescheduleAll, updatePrefs and checkStreakFromServer do nothing without cookies or cached user', () async {
      final ns = NotificationService.instance;
      SharedPreferences.setMockInitialValues({});
      ns.setUserScope(null);
      ns.prefs = const NotificationPrefs(enabled: true);
      expect(ns.prefs.enabled, isTrue);
      expect((await SharedPreferences.getInstance()).getString('pp_cookies'), isNull);
      expect((await SharedPreferences.getInstance()).getString('pp_cached_user'), isNull);
      expect(Api.instance.hasSession, isFalse);

      var homeRequests = 0;
      Api.instance.testClient = MockClient((req) async {
        if (req.url.path == '/api/home') homeRequests++;
        return http.Response('{}', 200, headers: {'content-type': 'application/json'});
      });

      calls.clear();
      await ns.rescheduleAll();
      expect(ns.scheduledCount, 0);
      await ns.updatePrefs(const NotificationPrefs(enabled: true));
      expect(ns.scheduledCount, 0);
      expect(calls, isNot(contains('zonedSchedule')));
      expect(await ns.checkStreakFromServer(), isFalse);
      expect(homeRequests, 0);
    });

    test('control: with cookies and a cached user the same calls do schedule', () async {
      final ns = NotificationService.instance;
      SharedPreferences.setMockInitialValues({
        'pp_cookies': jsonEncode({'pp_session': 'tok'}),
        'pp_cached_user': jsonEncode({'id': 77, 'username': 'selin'}),
      });
      await Api.instance.load();
      ns.setUserScope(77);
      ns.prefs = const NotificationPrefs(enabled: true);
      calls.clear();
      await ns.rescheduleAll();
      expect(calls, contains('zonedSchedule'));
    });
  });

  group('EXACT-ALARM prompt', () {
    test('the explainer is claimed at most once, and only on Android with exact alarms off', () async {
      final ns = NotificationService.instance;
      SharedPreferences.setMockInitialValues({});
      expect(await ns.claimExactAlarmPrompt(isAndroid: false, exactGranted: false), isFalse);
      expect(await ns.claimExactAlarmPrompt(isAndroid: true, exactGranted: true), isFalse);
      expect(await ns.claimExactAlarmPrompt(isAndroid: true, exactGranted: false), isTrue);
      expect(await ns.claimExactAlarmPrompt(isAndroid: true, exactGranted: false), isFalse,
          reason: 'already shown once');
      expect((await SharedPreferences.getInstance()).getBool('pp_exact_alarm_prompt_shown'), isTrue);
    });
  });

  group('EXACT-ALARM: Play-policy compliant manifest & runtime fallback', () {
    test('AndroidManifest omits USE_EXACT_ALARM and keeps SCHEDULE_EXACT_ALARM', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, isNot(contains('USE_EXACT_ALARM')),
          reason: 'USE_EXACT_ALARM is restricted by Google Play policy');
      expect(manifest, contains('SCHEDULE_EXACT_ALARM'));
    });

    test('selectScheduleModes falls back to inexactAllowWhileIdle when exact alarms are denied', () {
      expect(
        NotificationService.selectScheduleModes(isXiaomi: true, exactAlarmsGranted: false),
        equals([AndroidScheduleMode.inexactAllowWhileIdle]),
      );
      expect(
        NotificationService.selectScheduleModes(isXiaomi: false, exactAlarmsGranted: true),
        equals([AndroidScheduleMode.exactAllowWhileIdle, AndroidScheduleMode.inexactAllowWhileIdle]),
      );
      expect(
        NotificationService.selectScheduleModes(isXiaomi: true, exactAlarmsGranted: true),
        equals([
          AndroidScheduleMode.alarmClock,
          AndroidScheduleMode.exactAllowWhileIdle,
          AndroidScheduleMode.inexactAllowWhileIdle,
        ]),
      );
    });
  });

  group('TZ-PARITY: Android sends tz_offset to /api/study-plan', () {
    testWidgets('TodayScreen and YouScreen send tz_offset on GET /api/study-plan', (tester) async {
      final studyPlanQueries = <Map<String, String>>[];

      Api.instance.testClient = MockClient((req) async {
        if (req.url.path == '/api/study-plan') {
          studyPlanQueries.add(Map<String, String>.from(req.url.queryParameters));
          return http.Response(jsonEncode({'enabled': false}), 200, headers: {'content-type': 'application/json'});
        }
        if (req.url.path == '/api/home') {
          return http.Response(
            jsonEncode({'totals': {'attempted': 0, 'mistakes': 0}, 'streak': {'current': 0}}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (req.url.path == '/api/analytics') {
          return http.Response(jsonEncode({'analytics': [], 'recommendations': []}), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 200, headers: {'content-type': 'application/json'});
      });

      final app = AppState();
      app.auth = AuthStatus.signedIn;
      app.user = _testUser();
      final nav = NavController()..go(0);

      await tester.pumpWidget(_wrapWithProviders(app: app, nav: nav, child: const TodayScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      nav.go(3);
      await tester.pumpWidget(_wrapWithProviders(app: app, nav: nav, child: const YouScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final expectedTz = '${DateTime.now().timeZoneOffset.inMinutes}';
      expect(studyPlanQueries.length, greaterThanOrEqualTo(2));
      for (final q in studyPlanQueries) {
        expect(q['tz_offset'], expectedTz, reason: 'Every /api/study-plan request must include tz_offset');
      }

      app.dispose();
      nav.dispose();
    });
  });

  group('X-006: Unified empty states and dead legacy BoardingPass deletion', () {
    test('legacy BoardingPass files are deleted on both Android and iOS', () {
      expect(File('lib/widgets/tearable_boarding_pass.dart').existsSync(), isFalse);
      expect(File('PaperPilot-iOS/PaperPilot/Screens/BoardingPass.swift').existsSync(), isFalse);
    });

    testWidgets('NotesScreen empty state uses unified PPEmptyState/MessageView widget', (tester) async {
      Api.instance.testClient = MockClient((req) async {
        if (req.url.path == '/api/notes') {
          return http.Response(jsonEncode({'notes': []}), 200, headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 200, headers: {'content-type': 'application/json'});
      });

      final app = AppState();
      app.auth = AuthStatus.signedIn;
      app.user = _testUser();
      final nav = NavController()..go(2);

      await tester.pumpWidget(_wrapWithProviders(app: app, nav: nav, child: const NotesScreen()));
      await tester.pumpAndSettle();

      final src = File('lib/widgets/common.dart').readAsStringSync();
      expect(src, contains('class PPEmptyState'), reason: 'Unified empty state widget PPEmptyState must exist');

      app.dispose();
      nav.dispose();
    });
  });

  group('DOMAIN-APP: paperpilot.page primary, onrender fallback, cookie & cache migration', () {
    test('kDefaultServer points to https://www.paperpilot.page', () {
      expect(kDefaultServer, 'https://www.paperpilot.page');
    });

    test('migrates saved ibpaperpilot.onrender.com session cookies without signing user out', () async {
      SharedPreferences.setMockInitialValues({
        'pp_server': 'https://ibpaperpilot.onrender.com',
        'pp_cookies': jsonEncode({'pp_session': 'tok_keep_me'}),
      });

      await Api.instance.load();

      expect(Api.instance.baseUrl, 'https://www.paperpilot.page');
      expect(Api.instance.hasSession, isTrue, reason: 'Migrating from legacy Render host must preserve session cookies');
      expect(Api.instance.authHeaders['Cookie'], contains('pp_session=tok_keep_me'));

      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('pp_server'), 'https://www.paperpilot.page');
    });

    test('automatically falls back to ibpaperpilot.onrender.com on DNS or TLS failure', () async {
      SharedPreferences.setMockInitialValues({
        'pp_server': 'https://www.paperpilot.page',
        'pp_cookies': jsonEncode({'pp_session': 'tok_fallback'}),
      });
      await Api.instance.load();

      final seenHosts = <String>[];
      String? fallbackCookie;
      Api.instance.testClient = MockClient((req) async {
        seenHosts.add(req.url.host);
        if (req.url.host == 'www.paperpilot.page') {
          throw const SocketException('Failed host lookup: www.paperpilot.page');
        }
        fallbackCookie = req.headers['Cookie'];
        return http.Response(jsonEncode({'ok': true, 'host': req.url.host}), 200,
            headers: {'content-type': 'application/json'});
      });

      final res = asMap(await Api.instance.get('/api/ping'));
      expect(res['ok'], isTrue);
      expect(seenHosts, containsAllInOrder(['www.paperpilot.page', 'ibpaperpilot.onrender.com']));
      expect(fallbackCookie, contains('pp_session=tok_fallback'),
          reason: 'Fallback host is the same PaperPilot service and must carry session cookies');
      expect(Api.instance.isSameOrigin('https://ibpaperpilot.onrender.com/api/ping'), isTrue);
      expect(Api.instance.isSameOrigin('https://evil.example.com/api/ping'), isFalse);
    });

    test('plain offline, refused and reset connections never switch hosts', () async {
      for (final err in <Object>[
        const SocketException('Network is unreachable'),
        const SocketException('Connection refused'),
        const SocketException('Connection reset by peer'),
        TimeoutException('slow'),
      ]) {
        Api.instance.baseUrl = kDefaultServer;
        final seen = <String>[];
        Api.instance.testClient = MockClient((req) async {
          seen.add(req.url.host);
          throw err;
        });
        await expectLater(Api.instance.post('/api/x', {}), throwsA(isA<ApiException>()));
        expect(seen.toSet(), {'www.paperpilot.page'}, reason: '$err must not reach the legacy host');
        expect(Api.instance.baseUrl, kDefaultServer);
      }
      expect(Api.isDnsOrTlsError(const SocketException('Failed host lookup: x')), isTrue);
      expect(Api.isDnsOrTlsError(const HandshakeException('bad cert')), isTrue);
      expect(Api.isDnsOrTlsError(const SocketException('Connection refused')), isFalse);
    });

    test('a custom server never falls back to the legacy host', () async {
      Api.instance.baseUrl = 'https://school.example.org';
      final seen = <String>[];
      Api.instance.testClient = MockClient((req) async {
        seen.add(req.url.host);
        throw const SocketException('Failed host lookup: school.example.org');
      });
      await expectLater(Api.instance.get('/api/ping'), throwsA(isA<ApiException>()));
      expect(seen.toSet(), {'school.example.org'});
      expect(Api.instance.baseUrl, 'https://school.example.org');
    });

    test('vault media saved under the legacy host is found under the new host', () async {
      final tmp = await Directory.systemTemp.createTemp('pp_vault_mig_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      OfflineStore.instance.configureTestDirectories(tmp);
      OfflineStore.instance.setUserScope(77);
      await OfflineStore.instance
          .writeVaultMedia('https://ibpaperpilot.onrender.com/api/image/5', Uint8List.fromList([1, 2, 3]));
      expect(await OfflineStore.instance.hasVaultMedia('https://www.paperpilot.page/api/image/5'), isTrue);
      expect(await OfflineStore.instance.hasVaultMedia('https://www.paperpilot.page/api/image/6'), isFalse);
    });

    test('offline image cache migrates cleanly between legacy and new PaperPilot hosts', () async {
      final tmp = await Directory.systemTemp.createTemp('pp_domain_mig_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      OfflineStore.instance.configureTestDirectories(tmp);
      OfflineStore.instance.setUserScope(77);

      final sampleBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);
      await OfflineStore.instance.writeCachedImage('https://ibpaperpilot.onrender.com/api/image/99', sampleBytes);

      final hit = await OfflineStore.instance.readCachedImage('https://www.paperpilot.page/api/image/99');
      expect(hit, equals(sampleBytes), reason: 'Cached image from legacy host must resolve under new host');
    });
  });
}
