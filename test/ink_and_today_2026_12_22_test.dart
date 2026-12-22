import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/local_analytics.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/notification_service.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/screens/today_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/ink.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

/// Strokes survive a second finger or a palm, and the Today numbers belong to the right day.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Map<String, dynamic> stroke(String id) => {
        'id': id,
        'type': 'pen',
        'points': [
          [0.5, 0.5],
          [0.51, 0.51]
        ]
      };

  Future<InkDoc> pumpInk(WidgetTester tester, InkTool tool, {List<Map<String, dynamic>>? objects}) async {
    final doc = InkDoc(objects: objects);
    final tools = InkTools()..setTool(tool);
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          width: 400,
          height: 400,
          child: InkLayer(doc: doc, tools: tools, child: const ColoredBox(color: Colors.white)),
        ),
      ),
    ));
    return doc;
  }

  // The layer measures the 280 ms with the real clock.
  Future<void> wait(WidgetTester tester, int ms) => tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));

  testWidgets('an erase undone by a second finger does not delete the stroke on the server', (tester) async {
    final doc = await pumpInk(tester, InkTool.eraser, objects: [stroke('a')]);
    final centre = tester.getCenter(find.byType(InkLayer));
    final one = await tester.startGesture(centre, pointer: 1);
    expect(doc.objects, isEmpty);
    final two = await tester.startGesture(centre + const Offset(60, 0), pointer: 2);
    expect(doc.objects.map((o) => o['id']), ['a']);
    expect(doc.deletedIds, isEmpty);
    await one.up();
    await two.up();
  });

  for (final tool in [InkTool.pen, InkTool.rect, InkTool.eraser]) {
    testWidgets('a long ${tool.name} change is saved when a second finger arrives', (tester) async {
      final doc = await pumpInk(tester, tool, objects: [stroke('a')]);
      final centre = tester.getCenter(find.byType(InkLayer));
      final one = await tester.startGesture(centre, pointer: 1);
      await one.moveBy(const Offset(40, 20));
      await wait(tester, 320);
      final two = await tester.startGesture(centre + const Offset(60, 0), pointer: 2);
      expect(doc.objects.length, tool == InkTool.eraser ? 0 : 2);
      expect(doc.dirty, isTrue);
      await one.up();
      await two.up();
    });
  }

  testWidgets('two fingers right away leave no ink and nothing to save', (tester) async {
    final doc = await pumpInk(tester, InkTool.pen);
    final centre = tester.getCenter(find.byType(InkLayer));
    final one = await tester.startGesture(centre, pointer: 1);
    final two = await tester.startGesture(centre + const Offset(60, 0), pointer: 2);
    await one.up();
    await two.up();
    expect(doc.objects, isEmpty);
    expect(doc.dirty, isFalse);
  });

  for (final palmFirst in [false, true]) {
    testWidgets('a palm ${palmFirst ? 'already resting' : 'landing'} does not stop the stylus', (tester) async {
      final doc = await pumpInk(tester, InkTool.pen);
      final centre = tester.getCenter(find.byType(InkLayer));
      final palm = await tester.createGesture(pointer: 2, kind: PointerDeviceKind.touch);
      if (palmFirst) {
        // A stylus stroke just before makes the layer refuse the resting palm.
        final before = await tester.startGesture(centre, pointer: 9, kind: PointerDeviceKind.stylus);
        await before.up();
        await palm.down(centre + const Offset(80, 80));
      }
      final pen = await tester.startGesture(centre, pointer: 1, kind: PointerDeviceKind.stylus);
      if (!palmFirst) await palm.down(centre + const Offset(80, 80));
      await palm.moveBy(const Offset(4, 4));
      await pen.moveBy(const Offset(30, 0));
      await pen.moveBy(const Offset(30, 0));
      await pen.up();
      await palm.up();
      expect(doc.objects.length, palmFirst ? 2 : 1);
      expect((doc.objects.last['points'] as List).length, greaterThan(3));
      expect(doc.dirty, isTrue);
    });
  }

  test('a second offline refresh keeps the answers the server counted today', () {
    final now = DateTime.now();
    final today = '${now.year}-${'${now.month}'.padLeft(2, '0')}-${'${now.day}'.padLeft(2, '0')}';
    final cached = {
      'calendar': [
        {'date': today, 'count': 4, 'is_today': true}
      ],
      'streak': {'today_distinct_questions': 4, 'daily_goal_questions': 10, 'current': 2},
    };
    final first = LocalAnalytics.buildOfflineHome(const [], const [], cachedHome: cached);
    final second = LocalAnalytics.buildOfflineHome(const [], const [], cachedHome: first);
    expect((first['streak'] as Map)['today_distinct_questions'], 4);
    expect((second['streak'] as Map)['today_distinct_questions'], 4);
  });

  group('strokes the server already has', () {
    test('are added before its timestamp is taken over, except erased ones', () {
      final doc = InkDoc()
        ..restoreQueued({
          'objects': [stroke('mine')],
          'base_updated_at': '',
          'deleted_ids': ['erased'],
        });
      doc.adoptServerBase([stroke('old'), stroke('erased'), stroke('mine')], '2026-12-22T10:00:00Z');
      expect(doc.objects.map((o) => o['id']), ['old', 'mine']);
      expect(doc.baseUpdatedAt, '2026-12-22T10:00:00Z');
    });

    test('are not erased by undoing a stroke drawn before they arrived', () {
      final doc = InkDoc()..checkpoint();
      doc.objects.add(stroke('mine'));
      doc.changed();
      doc.adoptServerBase([stroke('old')], '2026-12-22T10:00:00Z');
      doc.undo();
      expect(doc.objects.map((o) => o['id']), ['old']);
      expect(doc.deletedIds, {'mine'});
    });
  });

  group('Today', () {
    late Directory dir;
    late AppState app;
    var homeCalls = 0;
    var offline = false;

    String key(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
    Map<String, dynamic> homeOf(DateTime d) => {
          'calendar': [
            {'date': key(d), 'count': 4, 'is_today': true}
          ],
          'streak': {'today_done': true, 'today_distinct_questions': 4, 'daily_goal_questions': 5, 'current': 2},
          'totals': {'cards_due': 0, 'mistakes': 0},
        };

    Future<void> open(WidgetTester tester, {Map<String, dynamic>? cached}) async {
      homeCalls = 0;
      await tester.runAsync(() async {
        dir = Directory.systemTemp.createTempSync('pp_today_');
        OfflineStore.instance
          ..configureTestDirectories(dir)
          ..setUserScope(7);
        Api.instance
          ..baseUrl = 'http://pp.test'
          ..testClient = MockClient((req) async {
            if (req.url.path == '/api/home') homeCalls++;
            if (offline) throw const SocketException('offline');
            return http.Response(jsonEncode(req.url.path == '/api/home' ? homeOf(DateTime.now()) : {}), 200,
                headers: {'content-type': 'application/json'});
          });
        app = AppState()
          ..auth = AuthStatus.signedIn
          ..user = User.fromJson({'id': 7, 'username': 'u', 'display_name': 'U'});
        if (cached != null) await OfflineStore.instance.writeJson('home', cached);
      });
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider(create: (_) => NavController()),
          ChangeNotifierProvider(create: (_) => Updater()),
        ],
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: const Scaffold(body: TodayScreen()),
        ),
      ));
      await settle(tester);
    }

    tearDown(() {
      offline = false;
      TodayScreen.clock = DateTime.now;
      Api.instance.testClient = http.Client();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    Map<String, dynamic> shownStreak(WidgetTester tester) =>
        ((tester.state(find.byType(TodayScreen)) as dynamic).home as Map)['streak'] as Map<String, dynamic>;

    testWidgets('opened offline the next day does not show yesterday as done', (tester) async {
      offline = true;
      await open(tester, cached: homeOf(DateTime.now().subtract(const Duration(days: 1))));
      expect(shownStreak(tester)['today_done'], isFalse);
      expect(shownStreak(tester)['today_distinct_questions'], 0);
      expect(shownStreak(tester)['current'], 2);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6)); // the request's own retry timers
    });

    testWidgets('left open overnight is loaded again on return, and only then', (tester) async {
      await open(tester);
      expect(homeCalls, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(homeCalls, 1);
      TodayScreen.clock = () => DateTime.now().add(const Duration(days: 1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(homeCalls, 2);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6)); // the request's own retry timers
    });
  });

  test('signing out while reminders are being planned leaves none behind', () async {
    tzdata.initializeTimeZones();
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    SharedPreferences.setMockInitialValues({'pp_cookies': 'session=x'});
    final service = NotificationService.instance
      ..setUserScope(7)
      ..debugMarkInitialized(true);
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final waiting = <int>{};
    var added = 0;
    Future<void>? signOut;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments;
      if (call.method == 'canScheduleExactNotifications') return true;
      if (call.method == 'zonedSchedule') {
        // The student signs out while the second reminder is on its way to the system.
        if (++added == 2) await (signOut = service.cancelAll());
        waiting.add((args as Map)['id'] as int);
      }
      if (call.method == 'cancel') waiting.remove((args as Map)['id']);
      if (call.method == 'cancelAll') waiting.clear();
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      service.debugMarkInitialized(false);
      service.setUserScope(null);
    });
    await service.rescheduleAll();
    expect(signOut, isNotNull);
    await signOut;
    expect(waiting, isEmpty);
  });
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}
