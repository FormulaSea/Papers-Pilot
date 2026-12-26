import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/class_room.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/screens/class_screen.dart';
import 'package:paperpilot/screens/homework_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const cid = 'abcdefabcdef';
String at(int days) => DateTime.now().toUtc().add(Duration(days: days)).toIso8601String();

Map<String, dynamic> q(int id, {bool mcq = false}) => {
      'db_id': id,
      'subject_name': 'IB Physics',
      'topic': 'Topic $id',
      'title': 'Q$id',
      'question_text': mcq ? 'Which is a vector?' : 'State the law.',
      'is_mcq': mcq,
      'marks': mcq ? 1 : 3,
    };

/// A small server for one class with one homework: question 1 is multiple choice (B), question 2 is written.
class Server {
  String role;
  Server(this.role);
  bool offline = false;
  bool joined = true;
  String due = at(3);
  String handed = '';
  int version = 0;
  Answers answers = {};
  final marks = <int?>[1, null];
  final log = <String>[];
  Map<String, dynamic>? sent;

  Map<String, dynamic> get room => {
        'id': cid, 'name': 'DP1 Physics', 'subject': 'IB Physics', 'role': role, 'owner': role == 'teacher', 'teacher': 'Ms Kaya', 'students': 2,
        'files': [{'id': 'f1', 'title': 'Forces', 'size': 2097152, 'at': at(-1)}],
        'homework': [
          {'id': 'w1', 'title': 'Forces 1', 'due': due, 'count': 2, 'total': 4, if (role == 'teacher') ...{'handed': 1, 'of': 2, 'to_mark': marks[1] == null ? 1 : 0} else ...{'done': answers.length, 'handed': handed, 'late': false}}
        ],
        if (role == 'teacher') ...{'code': 'ABC2345', 'open': true, 'again': []},
      };

  Map<String, dynamic> get homework {
    final seen = role == 'teacher' || (handed.isNotEmpty && due.compareTo(at(0)) < 0);
    return {
      'id': 'w1', 'title': 'Forces 1', 'due': due, 'role': role, 'name': 'DP1 Physics',
      'questions': [
        {'marks': 1, 'mcq': true, 'q': q(1, mcq: true), if (seen) 'key': 'B'},
        {'marks': 3, 'mcq': false, 'q': {...q(2), if (seen) 'answer_text': 'Force is mass times acceleration'}},
      ],
      if (role == 'teacher')
        'people': [
          {'id': 'p1', 'name': 'Ada', 'done': 2, 'handed': at(-1), 'late': false, 'marks': marks, 'score': 1, 'left': marks[1] == null ? 1 : 0, 'answers': {'0': {'pick': 'B'}, '1': {'text': 'F = ma'}}},
          {'id': 'p2', 'name': 'Bora', 'done': 1, 'handed': '', 'late': false},
        ]
      else ...{'answers': answers, 'handed': handed, 'version': version, 'seen': seen, if (seen) ...{'marks': marks, 'score': 1, 'left': 1}},
    };
  }

  Future<http.Response> call(http.Request r) async {
    if (offline) throw const SocketException('no network');
    http.Response ok(Object o, [int code = 200]) => http.Response(jsonEncode(o), code, headers: {'content-type': 'application/json; charset=utf-8'});
    final p = r.url.path;
    log.add('${r.method} $p');
    final body = r.body.isEmpty ? const <String, dynamic>{} : asMap(jsonDecode(r.body));
    if (p == '/api/classes') return ok({'classes': joined ? [{'id': cid, 'name': 'DP1 Physics', 'role': role}] : [], 'may_make': role == 'teacher'});
    if (p == '/api/classes/join') {
      if (body['code'] != 'ABC2345') return ok({'detail': 'No class has this code. Check it with your teacher.'}, 404);
      joined = true;
      return ok({'id': cid, 'name': 'DP1 Physics'});
    }
    if (p.endsWith('/room')) return ok(room);
    if (p.endsWith('/homework') && r.method == 'POST') {
      sent = body;
      return ok({'id': 'w2'});
    }
    if (p.endsWith('/marks')) {
      marks[asInt(body['n'])] = body['marks'] as int?;
      return ok({'id': 'p1', 'marks': marks, 'score': 1 + asInt(body['marks']), 'left': body['marks'] == null ? 1 : 0});
    }
    if (p.endsWith('/answers')) {
      if (asInt(body['version']) != version) return ok({'detail': 'This homework was changed on another device.'}, 409);
      if (body['answers'] != null) answers = readAnswers(body['answers']);
      handed = body['hand_in'] == true ? at(0) : '';
      return ok({'version': ++version, 'handed': handed});
    }
    if (p.endsWith('/homework/w1')) return ok(homework);
    return ok({});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppState app;
  late NavController nav;
  Widget wrap(Widget page) => MultiProvider(
        providers: [ChangeNotifierProvider.value(value: app), ChangeNotifierProvider.value(value: nav)],
        child: MaterialApp(theme: buildTheme(PPTheme.light, kAccents[PPTheme.light]!.first), home: page is ClassScreen ? Scaffold(body: page) : page),
      );

  AppState signIn(Server server, {Map<String, Object> prefs = const {}}) {
    SharedPreferences.setMockInitialValues(prefs);
    dir = Directory.systemTemp.createTempSync('pp_class_');
    OfflineStore.instance
      ..configureTestDirectories(dir)
      ..setUserScope(7);
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient(server.call);
    return app = AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({'id': 7, 'username': 'u', 'display_name': 'U'});
  }

  Future<void> rounds(WidgetTester t, [int n = 12]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(WidgetTester t, Server server, Widget page, {Map<String, Object> prefs = const {}, Size size = const Size(390, 2400)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async => signIn(server, prefs: prefs));
    nav = NavController()..openClass();
    await t.pumpWidget(wrap(page));
    await rounds(t);
  }

  Future<void> done(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await rounds(t, 3);
    await t.pump(const Duration(seconds: 20));
  }

  const homework = HomeworkScreen(cid: cid, wid: 'w1', className: 'DP1 Physics');
  const draftKey = 'pp_homework_u7_w1';

  test('what waits is counted for a student and for a teacher', () {
    final now = DateTime.utc(2027, 1, 10);
    Map<String, dynamic> h(String due, [String handed = '']) => {'due': due, 'handed': handed};
    expect(ClassInfo.waitingIn({'role': 'student', 'homework': [h('2027-01-12T10:00:00Z'), h('2027-01-05T10:00:00Z'), h('2026-12-01T10:00:00Z'), h('2027-01-12T10:00:00Z', 'x')]}, now: now), 2);
    expect(ClassInfo.waitingIn({'role': 'teacher', 'homework': [{'to_mark': 3}, {'to_mark': 0}]}, now: now), 3);
    expect(ClassInfo.of(const [], const [], mayMake: false).show, isFalse);
    expect(ClassInfo.of(const [], const [], mayMake: true).show, isTrue);
  });

  test('marks are known only when the site is sure of them', () {
    expect(knownMarks(Question(q(1, mcq: true)..['marks'] = 0)), 1);
    expect(knownMarks(Question(q(2))), 3);
    expect(knownMarks(Question(q(2)..['marks_verified'] = false)), 0);
  });

  test('answers are the same whatever their order and spaces at the end', () {
    expect(sameAnswers({'0': {'pick': 'A'}, '1': {'text': 'x '}}, {'1': {'text': 'x'}, '0': {'pick': 'A'}}), isTrue);
    expect(sameAnswers({'0': {'pick': 'A'}}, {'0': {'pick': 'B'}}), isFalse);
    expect(sameAnswers({'0': {'pick': 'A'}}, {}), isFalse);
  });

  testWidgets('a student joins with a code; a wrong one is explained', (t) async {
    final server = Server('student')..joined = false;
    await show(t, server, const ClassScreen());
    expect(find.text('Make a class'), findsNothing);
    await t.enterText(find.byType(TextField), 'WRONG22');
    await t.tap(find.text('Join class'));
    await rounds(t, 5);
    expect(find.textContaining('No class has this code'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'ABC2345');
    await t.tap(find.text('Join class'));
    await rounds(t);
    expect(find.text('Forces 1'), findsOneWidget);
    expect(find.text('Forces'), findsOneWidget);
    expect(find.text('0 of 2 done'), findsOneWidget);
    expect(app.classInfo.todo, 1);
    await done(t);
  });

  testWidgets('answers are saved while writing, and handed in', (t) async {
    final server = Server('student');
    await show(t, server, homework);
    await t.tap(find.text('B'));
    await t.enterText(find.byType(TextField), 'F = ma');
    await t.pump(const Duration(seconds: 1));
    await rounds(t, 4);
    expect(server.answers, {'0': {'pick': 'B'}, '1': {'text': 'F = ma'}});
    expect(find.text('Saved'), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getString(draftKey), isNull);
    await t.tap(find.text('Hand in'));
    await rounds(t, 4);
    await t.tap(find.text('Hand in').last);
    await rounds(t);
    expect(server.handed, isNotEmpty);
    expect(find.textContaining('The answers open after'), findsOneWidget);
    await t.tap(find.text('Change my answers'));
    await rounds(t);
    expect(server.handed, isEmpty);
    expect(find.widgetWithText(TextField, 'F = ma'), findsOneWidget);
    await done(t);
  });

  testWidgets('without a connection the answers stay on the phone and come back', (t) async {
    final server = Server('student');
    await show(t, server, homework);
    server.offline = true;
    await t.enterText(find.byType(TextField), 'on the bus');
    await t.pump(const Duration(seconds: 1));
    await rounds(t, 4);
    expect(find.text('Offline. Kept on this phone.'), findsOneWidget);
    await done(t);
    final kept = (await SharedPreferences.getInstance()).getString(draftKey)!;
    expect(kept, contains('on the bus'));

    server.offline = false;
    await show(t, server, homework, prefs: {draftKey: kept});
    expect(find.widgetWithText(TextField, 'on the bus'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    await rounds(t, 4);
    expect(server.answers['1']!['text'], 'on the bus');
    await done(t);
  });

  testWidgets('answers from another device are never written over without asking', (t) async {
    final server = Server('student');
    await show(t, server, homework);
    server
      ..version = 4
      ..answers = {'1': {'text': 'from the laptop'}};
    await t.enterText(find.byType(TextField), 'from the phone');
    await t.pump(const Duration(seconds: 1));
    await rounds(t, 6);
    expect(find.text('This homework was changed on another device'), findsOneWidget);
    expect(server.answers['1']!['text'], 'from the laptop');
    await t.tap(find.text('Use what I wrote here'));
    await rounds(t, 4);
    await t.pump(const Duration(seconds: 1));
    await rounds(t, 4);
    expect(server.answers['1']!['text'], 'from the phone');

    server
      ..version = 9
      ..answers = {'1': {'text': 'laptop again'}};
    await t.enterText(find.byType(TextField), 'phone again');
    await t.pump(const Duration(seconds: 1));
    await rounds(t, 6);
    await t.tap(find.text('Use the other device'));
    await rounds(t, 6);
    expect(find.widgetWithText(TextField, 'laptop again'), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getString(draftKey), isNull);
    await done(t);
  });

  testWidgets('a save whose answer got lost asks nothing', (t) async {
    final server = Server('student');
    await show(t, server, homework);
    server
      ..version = 1
      ..answers = {'1': {'text': 'F = ma'}};
    await t.enterText(find.byType(TextField), 'F = ma');
    await t.pump(const Duration(seconds: 1));
    await rounds(t, 4);
    await t.pump(const Duration(seconds: 1));
    await rounds(t, 4);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Saved'), findsOneWidget);
    await done(t);
  });

  testWidgets('after the due time a student sees marks and the markscheme', (t) async {
    final server = Server('student')
      ..due = at(-1)
      ..handed = at(-2)
      ..answers = {'0': {'pick': 'A'}, '1': {'text': 'F = ma'}};
    await show(t, server, homework);
    expect(find.text('1 of 1'), findsOneWidget);
    expect(find.text('Not marked yet'), findsOneWidget);
    expect(find.text('Hand in'), findsNothing);
    await t.tap(find.text('Markscheme'));
    await rounds(t, 2);
    expect(find.textContaining('mass times acceleration'), findsOneWidget);
    await done(t);
  });

  testWidgets('a teacher marks a written answer, and takes the mark back', (t) async {
    final server = Server('teacher');
    await show(t, server, homework);
    expect(find.text('Not started'), findsNothing);
    expect(find.text('1 of 2 done'), findsOneWidget);
    await t.tap(find.text('Mark answers'));
    await rounds(t, 3);
    expect(find.text('Question 2 of 2'), findsOneWidget);
    expect(find.text('F = ma'), findsOneWidget);
    await t.tap(find.text('2').last);
    await rounds(t, 4);
    expect(server.marks[1], 2);
    await t.tap(find.text('2').last);
    await rounds(t, 4);
    expect(server.marks[1], isNull);
    await done(t);
  });

  testWidgets('a pack becomes homework once it has a name and a day', (t) async {
    final server = Server('teacher');
    await show(t, server, const SizedBox());
    app.packItems.addAll([Question(q(1, mcq: true)), Question(q(2)..['marks_verified'] = false)]);
    nav.openClass(setHomework: true);
    await t.pumpWidget(wrap(const ClassScreen()));
    await rounds(t);
    final send = find.text('Set for DP1 Physics');
    await t.tap(send);
    await rounds(t, 2);
    expect(find.text('Give the homework a name.'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'Vectors');
    await t.tap(send);
    await rounds(t, 2);
    expect(find.text('Choose the day it is due.'), findsOneWidget);
    await t.tap(find.text('Due day'));
    await rounds(t, 4);
    await t.tap(find.text('OK'));
    await rounds(t, 4);
    await t.tap(send);
    await rounds(t, 2);
    expect(find.text('Type the marks of every question, up to 60.'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, '4');
    await rounds(t, 2);
    expect(find.text('5 marks in total'), findsOneWidget);
    await t.tap(send);
    await rounds(t);
    expect(server.sent!['title'], 'Vectors');
    expect(server.sent!['questions'], [{'id': 1, 'marks': 1}, {'id': 2, 'marks': 4}]);
    expect(DateTime.parse(server.sent!['due'] as String).isUtc, isTrue);
    await done(t);
  });

  testWidgets('the class page fits a small phone with large text, for both', (t) async {
    for (final role in ['student', 'teacher']) {
      for (final page in <Widget>[const ClassScreen(), homework]) {
        t.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await show(t, Server(role), page, size: const Size(320, 2600));
        expect(t.takeException(), isNull, reason: '$role $page');
        await done(t);
      }
    }
  });

  testWidgets('the invitation link opens the class on the website', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String;
      return null;
    });
    await show(t, Server('teacher'), const ClassScreen());
    await t.tap(find.text('Copy invitation link'));
    await rounds(t, 2);
    expect(copied, 'http://pp.test/?tab=class&code=ABC2345');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
    await done(t);
  });
}
