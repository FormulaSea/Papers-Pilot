// What the website got in December: notifications behind a bell, all classes on one page, a password reset by e-mail,
// and in the note reader bookmarks, Book view with a turning leaf, and the lantern.
// PP_READER_SHOTS=<folder with p-1.png, p-2.png …> also writes pictures of the reader to test/shots.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/note_book.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/screens/class_screen.dart';
import 'package:paperpilot/screens/login_screen.dart';
import 'package:paperpilot/screens/note_reader.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/book_pages.dart';
import 'package:paperpilot/widgets/lanterns.dart';
import 'package:paperpilot/widgets/notices.dart';
import 'package:pdfx/pdfx.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _shotsFrom = Platform.environment['PP_READER_SHOTS'];

class _Doc extends PdfDocument {
  final List<Uint8List> pics;
  _Doc(this.pics) : super(sourceName: 'test', id: 't', pagesCount: pics.length);
  @override
  Future<void> close() async {}
  @override
  Future<PdfPage> getPage(int pageNumber, {bool autoCloseAndroid = false}) async => _Page(this, pageNumber);
  @override
  bool operator ==(Object other) => identical(this, other);
  @override
  int get hashCode => identityHashCode(this);
}

class _Page extends PdfPage {
  final _Doc doc;
  _Page(this.doc, int n) : super(document: doc, id: '$n', pageNumber: n, width: 595, height: 842, autoCloseAndroid: false);
  @override
  Future<PdfPageImage?> render({required double width, required double height, PdfPageImageFormat format = PdfPageImageFormat.jpeg, String? backgroundColor, ui.Rect? cropRect, int quality = 100, bool forPrint = false, bool removeTempFile = true}) async =>
      _Pic(doc.pics[pageNumber - 1]);
  @override
  Future<PdfPageTexture> createTexture() => throw UnimplementedError();
  @override
  Future<void> close() async {}
  @override
  bool operator ==(Object other) => identical(this, other);
  @override
  int get hashCode => identityHashCode(this);
}

class _Pic extends PdfPageImage {
  const _Pic(Uint8List bytes) : super(id: 'i', pageNumber: 1, width: 1, height: 1, bytes: bytes, format: PdfPageImageFormat.png, quality: 100);
  @override
  bool operator ==(Object other) => identical(this, other);
  @override
  int get hashCode => identityHashCode(this);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppState app;
  late NavController nav;
  late List<({String line, Map<String, dynamic> body})> sent;
  var offline = false;
  Object? Function(String line, Map<String, dynamic> body) answer = (_, __) => {};

  setUp(() {
    offline = false;
    sent = [];
    dir = Directory.systemTemp.createTempSync('pp_catchup_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (call) async => dir.path);
    SharedPreferences.setMockInitialValues({});
    OfflineStore.instance
      ..configureTestDirectories(dir)
      ..setUserScope(7);
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient((r) async {
        if (offline) throw const SocketException('no network');
        final body = r.body.isEmpty ? const <String, dynamic>{} : asMap(jsonDecode(r.body));
        final line = '${r.method} ${r.url.path}${r.url.queryParameters['v'] == null ? '' : '?v=${r.url.queryParameters['v']}'}';
        sent.add((line: line, body: body));
        final a = answer(line, body);
        if (a is http.Response) return a;
        return http.Response(jsonEncode(a), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      });
    nav = NavController();
    app = AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({'id': 7, 'username': 'u', 'display_name': 'U'});
  });
  tearDown(() {
    NoteReader.openForTest = null;
    Api.instance.testClient = http.Client();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> rounds(WidgetTester t, [int n = 10]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(WidgetTester t, Widget page, {Size size = const Size(390, 844), double dpr = 1}) async {
    t.view.physicalSize = size * dpr;
    t.view.devicePixelRatio = dpr;
    addTearDown(t.view.reset);
    await t.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider.value(value: app), ChangeNotifierProvider.value(value: nav)],
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')), home: page),
    ));
    await rounds(t);
  }

  Future<void> done(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await rounds(t, 3);
    await t.pump(const Duration(seconds: 20));
  }

  group('notifications', () {
    test('pinned first, then the newest; hidden ones stay away', () {
      final l = Notice.list([
        {'id': 1, 'title': 'old', 'created_at': '2026-12-01T10:00:00Z'},
        {'id': 2, 'title': 'new', 'created_at': '2026-12-20T10:00:00Z'},
        {'id': 3, 'title': 'pinned', 'created_at': '2026-11-01T10:00:00Z', 'pinned': true},
        {'id': 4, 'title': 'off', 'active': false},
      ]);
      expect([for (final n in l) n.title], ['pinned', 'new', 'old']);
      expect(l.last.meta(DateTime(2026, 12, 28)), 'Info · 1 Dec');
    });

    testWidgets('a lantern is lit until its row is opened; Mark all read puts out the rest', (t) async {
      final read = <String>{};
      final list = Notice.list([
        {'id': 1, 'title': 'First', 'body': 'Long text', 'created_at': '2026-12-20T10:00:00Z'},
        {'id': 2, 'title': 'Second', 'created_at': '2026-12-10T10:00:00Z'},
      ]);
      await show(t, Builder(builder: (context) => Scaffold(body: Center(child: NoticeBell(unread: 2, onPressed: () => showNotices(context, list, read: const {}, onRead: read.addAll))))));
      await t.tap(find.byType(NoticeBell));
      await rounds(t, 5);
      expect(find.text('Long text'), findsNothing);
      await t.tap(find.text('First'));
      await rounds(t, 5);
      expect(find.text('Long text'), findsOneWidget);
      expect(read, {'1'});
      await t.tap(find.text('Mark all read'));
      await rounds(t, 5);
      expect(read, {'1', '2'});
      expect(find.text('Mark all read'), findsNothing);
      await done(t);
    });
  });

  group('classes', () {
    const a = 'aaaaaaaaaaaa', b = 'bbbbbbbbbbbb';
    Map<String, dynamic> room(String id, String name) => {'id': id, 'name': name, 'subject': 'IB Physics', 'role': 'student', 'teacher': 'Ms Kaya', 'students': 4, 'files': [], 'homework': []};

    testWidgets('someone in two classes sees both, and Back leaves a class for that page', (t) async {
      answer = (line, _) => switch (line) {
            'GET /api/classes' => {'classes': [{'id': a, 'name': 'Physics', 'role': 'student'}, {'id': b, 'name': 'Economics', 'role': 'student'}], 'may_make': false},
            'GET /api/classes/home' => {
                'classes': [
                  {'id': a, 'name': 'Physics', 'subject': 'IB Physics', 'role': 'student', 'teacher': 'Ms Kaya', 'homework': 1, 'waiting': 1},
                  {'id': b, 'name': 'Economics', 'subject': 'Economics', 'role': 'student', 'teacher': 'Mr Demir', 'homework': 0, 'waiting': 0},
                ],
                'todo': [{'cid': b, 'class': 'Economics', 'id': 'w1', 'title': 'Forces 1', 'due': '2099-01-01T10:00:00Z', 'count': 5, 'done': 2}],
                'marked': [], 'to_mark': [], 'closing': [],
              },
            'GET /api/classes/$a/room' => room(a, 'Physics'),
            'GET /api/classes/$b/room' => room(b, 'Economics'),
            _ => {},
          };
      nav.openClass();
      await show(t, const Scaffold(body: ClassScreen()), size: const Size(390, 1800));
      expect(find.text('Classes'), findsOneWidget);
      expect(find.text('2 of 5 answered'), findsOneWidget);
      expect(find.text('Continue'), findsOneWidget);
      await t.tap(find.text('Economics').first);
      await rounds(t);
      expect(find.text('Mr Demir'), findsNothing);
      expect(find.text('No homework at the moment.'), findsOneWidget);
      await t.binding.handlePopRoute();
      await rounds(t, 4);
      expect(find.text('1 to do'), findsOneWidget);
      await done(t);
    });
  });

  testWidgets('a forgotten password: the code from the mail sets a new one and signs in', (t) async {
    app
      ..auth = AuthStatus.signedOut
      ..user = null;
    answer = (line, body) => switch (line) {
          'POST /api/auth/email/code' => {'ticket': 'T1', 'minutes': 15},
          'POST /api/auth/email/reset' =>
            body['code'] == '123456' ? {'user': {'id': 7, 'username': 'u'}} : http.Response('{"detail":"That code isn\'t right."}', 400, headers: {'content-type': 'application/json'}),
          _ => {},
        };
    await show(t, const LoginScreen(), size: const Size(390, 1100));
    await t.enterText(find.byType(TextField).first, 'a@b.co');
    await t.tap(find.text('Forgot password?'));
    await rounds(t, 5);
    await t.tap(find.text('Send me a code'));
    await rounds(t, 5);
    expect(sent.last.body, {'purpose': 'reset', 'email': 'a@b.co'});
    Finder field(String label) => find.ancestor(of: find.text(label), matching: find.byType(TextField));
    await t.enterText(field('Code from the mail'), '000000');
    await t.enterText(field('New password'), 'long enough');
    await t.tap(find.text('Set the new password'));
    await rounds(t, 5);
    expect(find.text("That code isn't right."), findsOneWidget);
    expect(app.auth, AuthStatus.signedOut);
    await t.enterText(field('Code from the mail'), '123456');
    await t.tap(find.text('Set the new password'));
    await rounds(t, 5);
    expect(sent.firstWhere((x) => x.line.endsWith('/reset') && x.body['code'] == '123456').body, {'ticket': 'T1', 'code': '123456', 'new_password': 'long enough'});
    expect(app.auth, AuthStatus.signedIn);
    await done(t);
  });

  group('the notes of a subject as one book', () {
    test('a place in one print is the same place in the other', () {
      expect(mapPage(1, 8, 12), 1);
      expect(mapPage(8, 8, 12), 12);
      expect(mapPage(7, 8, 12), 10);
      expect(mapPage(11, 12, 8), 7, reason: 'only the last page is the last page');
      expect(mapPage(3, 1, 12), 3);
      expect(mapPage(1, 3, 1), 1);
    });
    test('the note beside this one, in the edition that is read', () {
      Note n(int id, String code, String level, [String subject = 'IB Physics']) => Note({'id': id, 'syllabus_code': code, 'level': level, 'subject_name': subject, 'has_pdf': true});
      final all = [n(1, 'A.1', 'SL'), n(2, 'A.1', 'HL'), n(9, 'S1.1', 'HL', 'IB Chemistry'), n(3, 'A.2', 'SL'), n(4, 'A.2', 'HL'), n(5, 'A.3', '')];
      expect(noteBeside(all, all[0], 1)?.id, 3);
      expect(noteBeside(all, all[1], 1)?.id, 4);
      expect(noteBeside(all, all[4], -1)?.id, 2);
      expect(noteBeside(all, all[1], -1), isNull);
      expect(noteBeside(all, all[5], 1), isNull);
    });
  });

  group('the note reader', () {
    late List<Uint8List> pics;
    Map<String, dynamic> note(int id, {bool book = false}) =>
        {'id': id, 'title': 'A.$id Kinematics', 'syllabus_code': 'A.$id', 'subject_name': 'IB Physics', 'has_pdf': true, 'page_count': 4, if (book) 'book': {'v': 'bkabc', 'pages': 7}};

    Future<void> ready(WidgetTester t, {bool book = false, String view = '', Map<String, Object> flags = const {}}) async {
      await t.runAsync(() async {
        if (_shotsFrom != null) {
          final files = Directory(_shotsFrom!).listSync().whereType<File>().where((f) => f.path.endsWith('.png')).toList()..sort((a, b) => a.path.compareTo(b.path));
          pics = [for (final f in files) f.readAsBytesSync()];
        } else {
          pics = [];
          for (var i = 0; i < 7; i++) {
            final rec = ui.PictureRecorder();
            Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 60, 85), Paint()..color = Color.fromARGB(255, 40 * i, 200, 255 - 30 * i));
            pics.add((await (await rec.endRecording().toImage(60, 85)).toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
          }
        }
        SharedPreferences.setMockInitialValues({if (view.isNotEmpty) 'pp_note_view': view});
        await OfflineStore.instance.writeJson('notes_library', {'notes': [{...note(1, book: book), ...flags}, note(2)]});
      });
      NoteReader.openForTest = (bytes) async => _Doc(pics.take(String.fromCharCodes(bytes).contains('book') ? 7 : 4).toList());
      answer = (line, _) {
        if (line.contains('/pdf')) {
          return http.Response.bytes(utf8.encode('%PDF-1.4 ${line.contains('v=bk') ? 'book' : 'first'}\n${' ' * 2000}%%EOF'), 200, headers: {'content-type': 'application/pdf'});
        }
        if (line.endsWith('/content')) {
          return {'note': note(line.contains('/2/') ? 2 : 1, book: book && !line.contains('/2/')), 'annotations': [], if (book) 'book_annotations': [{'annotation_id': 'x', 'body': 'on the book print', 'page_num': 1}]};
        }
        return {'ok': true};
      };
    }

    Future<List<String>> waiting(WidgetTester t) async => (await t.runAsync(() async => [for (final e in await OfflineStore.instance.readOutbox()) '${e.dedupeKey} ${e.body?['on']}']))!;

    testWidgets('a bookmark goes to the server, or waits on the phone and is still there when the note opens again', (t) async {
      await ready(t);
      await show(t, NoteReader(note: Note(note(1))));
      await t.tap(find.byTooltip('Bookmark this page'));
      await rounds(t, 15);
      expect(sent.lastWhere((x) => x.line.endsWith('/bookmark')).body, {'page': 1, 'on': true});
      offline = true;
      await t.tap(find.byTooltip('Remove the bookmark'));
      await rounds(t, 40);
      expect(await waiting(t), contains('note_flag:1:1 false'));
      await t.tap(find.byTooltip('Bookmark this page'));
      await rounds(t, 40);
      expect((await waiting(t)).where((k) => k.startsWith('note_flag')), ['note_flag:1:1 true'], reason: 'only the last change waits');
      await t.pumpWidget(const SizedBox());
      await rounds(t, 4);
      offline = false;
      await show(t, NoteReader(note: Note(note(1))));
      await rounds(t, 20);
      expect(find.byTooltip('Remove the bookmark'), findsOneWidget);
      await done(t);
    });

    testWidgets('Book view: a swipe, an arrow and a short pull; the last page goes on to the next note', (t) async {
      await ready(t, view: 'book');
      await show(t, NoteReader(note: Note(note(1)), startPage: 1));
      expect(find.text('1 of 4'), findsOneWidget);
      final book = find.byType(BookPages);
      final g = await t.startGesture(t.getCenter(book) + const Offset(120, 0));
      for (var i = 0; i < 8; i++) {
        await g.moveBy(const Offset(-30, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is LeafPainter), findsOneWidget);
      await g.up();
      await rounds(t, 8);
      expect(find.text('2 of 4'), findsOneWidget);
      // a short pull lets the leaf fall back
      final g2 = await t.startGesture(t.getCenter(book));
      for (var i = 0; i < 6; i++) {
        await g2.moveBy(const Offset(-10, 0));
        await t.pump(const Duration(milliseconds: 60));
      }
      await t.pump(const Duration(milliseconds: 400));
      await g2.up();
      await rounds(t, 8);
      expect(find.text('2 of 4'), findsOneWidget);
      await t.tap(find.byTooltip('Previous page'));
      await rounds(t, 10);
      expect(find.text('1 of 4'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await t.tap(find.byTooltip('Next page'));
        await rounds(t, 10);
      }
      expect(find.text('4 of 4'), findsOneWidget);
      expect(app.noteReads[1]?['max_page'], 4);
      await t.tap(find.byTooltip('Next note'));
      await rounds(t, 20);
      expect(find.text('A.2 Kinematics'), findsWidgets);
      expect(find.text('1 of 4'), findsOneWidget);
      await done(t);
    });

    testWidgets('the book print: its own pages and marks, read as pages of the first print', (t) async {
      await ready(t, view: 'book', book: true, flags: {'bookmarks': [2], 'book_bookmarks': [1]});
      await show(t, NoteReader(note: Note(note(1, book: true)), startPage: 1), size: const Size(1280, 800));
      expect(sent.map((x) => x.line), contains('GET /api/notes/1/pdf?v=bkabc'));
      expect(find.text('1–2 of 7'), findsOneWidget);
      expect(find.text('1 note'), findsOneWidget);
      expect(find.byTooltip('Remove the bookmark'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await t.tap(find.byTooltip('Next page'));
        await rounds(t, 10);
      }
      expect(find.text('7 of 7'), findsOneWidget);
      expect(app.noteReads[1], containsPair('max_page', 4));
      expect(app.noteReads[1], containsPair('page_count', 4));
      await t.tap(find.byTooltip('Bookmark this page'));
      await rounds(t, 15);
      expect(sent.lastWhere((x) => x.line.contains('bookmark')).line, 'POST /api/notes/1000000001/bookmark');
      await done(t);
    });

    testWidgets('the view is chosen in the options and is kept; the lantern lights the room', (t) async {
      await ready(t);
      await show(t, NoteReader(note: Note(note(1)), startPage: 1));
      expect(find.byType(BookPages), findsNothing);
      await t.tap(find.byTooltip('Reading options'));
      await rounds(t, 5);
      await t.tap(find.text('Book'));
      await rounds(t, 8);
      expect(find.byType(BookPages), findsOneWidget);
      expect((await SharedPreferences.getInstance()).getString('pp_note_view'), 'book');
      await t.tap(find.byTooltip('Reading options'));
      await rounds(t, 5);
      await t.tap(find.byType(RouteLantern));
      await rounds(t, 4);
      expect((await SharedPreferences.getInstance()).getBool('pp_lantern'), isTrue);
      expect(find.text('Put it out'), findsOneWidget);
      await done(t);
    });

    for (final (name, size) in const [('phone', Size(412, 892)), ('tablet', Size(1280, 800))]) {
      testWidgets('pictures · $name', (t) async {
        await t.runAsync(() async {
          for (final (f, files) in const [
            ('Inter', ['Inter-Regular.ttf', 'Inter-Medium.ttf', 'Inter-SemiBold.ttf', 'Inter-Bold.ttf']),
            ('InterTight', ['InterTight-Medium.ttf', 'InterTight-SemiBold.ttf', 'InterTight-Bold.ttf']),
            ('JetBrainsMono', ['JetBrainsMono-Regular.ttf', 'JetBrainsMono-Medium.ttf']),
          ]) {
            final l = FontLoader(f);
            for (final x in files) {
              l.addFont(rootBundle.load('assets/fonts/$x'));
            }
            await l.load();
          }
        });
        debugDisableShadows = false;
        Future<void> shot(String what) => expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/reader_${name}_$what.png'));
        await ready(t, flags: {'bookmarks': [2, 3]}, view: 'book');
        await show(t, NoteReader(note: Note(note(1)), startPage: 2), size: size, dpr: 2);
        await rounds(t, 25);
        await shot('book');
        final g = await t.startGesture(t.getCenter(find.byType(BookPages)) + Offset(size.width * .3, 0));
        final step = size.width < 600 ? 28.0 : 60.0;
        for (var i = 1; i <= 14; i++) {
          await g.moveBy(Offset(-step, 0));
          await t.pump(const Duration(milliseconds: 60));
          if (i == 5 || i == 10) await shot('turn$i');
        }
        await g.up();
        await rounds(t, 8);
        await t.tap(find.byTooltip('Reading options'));
        await rounds(t, 5);
        await shot('options');
        await t.tap(find.byType(RouteLantern));
        await rounds(t, 3);
        await t.tapAt(const Offset(20, 20));
        await rounds(t, 5);
        await shot('lantern');
        await done(t);
        await show(t, Builder(builder: (context) {
          return Scaffold(
            body: Center(
              child: NoticeBell(
                unread: 2,
                onPressed: () => showNotices(
                  context,
                  Notice.list([
                    {'id': 1, 'title': 'All notes have new covers', 'body': 'Every note now has its own drawing on the cover.', 'severity': 'update', 'created_at': '2026-12-28T09:00:00Z'},
                    {'id': 2, 'title': 'Languages opens as books', 'severity': 'update', 'created_at': '2026-12-26T09:00:00Z'},
                    {'id': 3, 'title': 'Short maintenance on Sunday', 'severity': 'warning', 'created_at': '2026-12-20T09:00:00Z'},
                  ]),
                  read: const {'3'},
                  onRead: (_) {},
                ),
              ),
            ),
          );
        }), size: size, dpr: 2);
        await t.tap(find.byType(NoticeBell));
        await rounds(t, 5);
        await t.tap(find.text('All notes have new covers'));
        await rounds(t, 5);
        await shot('notices');
        await done(t);
        debugDisableShadows = true;
      }, skip: _shotsFrom == null);
    }
  });
}
