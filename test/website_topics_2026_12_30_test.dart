// The topic list of the website in the app: tree, keys in requests, counts, saved names, offline, sizes.
// With PP_SHOTS=1 and --update-goldens, the pictures of the sheet are written to $PP_SHOT_DIR.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/bank_filters.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/topic_tree.dart';
import 'package:paperpilot/screens/packs_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/bank_filter_sheet.dart';
import 'package:paperpilot/widgets/common.dart';

Map<String, dynamic> _node(String key, String code, String name, int count, [List<Map<String, dynamic>> subs = const []]) =>
    {'key': key, 'code': code, 'name': name, 'count': count, 'subs': subs};

List<Map<String, dynamic>> _tree(int n) => [
      {
        'subject': 'Physics',
        'count': 40 + n,
        'syllabi': [
          {
            'key': 'u:phys-2025',
            'id': 'phys-2025',
            'current': true,
            'label': 'Current syllabus',
            'note': 'First exams 2025',
            'count': 30 + n,
            'topics': [
              _node('u:phys-2025:A.1', 'A.1', 'Kinematics', n, [
                {'key': 'u:phys-2025:A.1.1', 'code': 'A.1.1', 'name': 'Displacement, velocity and acceleration', 'count': 3, 'hl': false},
                {'key': 'u:phys-2025:A.1.2', 'code': 'A.1.2', 'name': 'Projectile motion with air resistance', 'count': 2, 'hl': true},
                {'key': 'u:phys-2025:A.1~', 'code': '', 'name': 'Mixed subtopics', 'count': 1, 'mixed': true},
              ]),
              _node('u:phys-2025:A.2', 'A.2', 'Forces and momentum', 9),
              _node('u:phys-2025:E.3', 'E.3', 'Radioactive decay', 4),
            ],
          },
          {
            'key': 'u:phys-2016',
            'id': 'phys-2016',
            'current': false,
            'label': 'Previous syllabus',
            'note': 'Exams up to 2024',
            'count': 10,
            'topics': [_node('u:phys-2016:2', '2', 'Mechanics', 10)],
          },
        ],
      },
    ];

Map<String, dynamic> _facets(int n) => {
      'topic_tree': _tree(n),
      'previous_syllabus_total': 10,
      'subjects': [
        {'name': 'Physics', 'count': 40, 'topics': []},
      ],
      'topics': [],
      'papers': [
        {'name': 'Paper 1'},
        {'name': 'Paper 2'},
      ],
    };

http.Response _json(Object body) => http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});

final bool _shots = Platform.environment['PP_SHOTS'] == '1';

Future<void> _fonts() async {
  Future<void> fam(String name, List<String> files) async {
    final l = FontLoader(name);
    for (final f in files) {
      l.addFont(rootBundle.load('assets/fonts/$f'));
    }
    await l.load();
  }

  await fam('Inter', ['Inter-Regular.ttf', 'Inter-Medium.ttf', 'Inter-SemiBold.ttf', 'Inter-Bold.ttf']);
  await fam('InterTight', ['InterTight-Medium.ttf', 'InterTight-SemiBold.ttf', 'InterTight-Bold.ttf']);
  await fam('JetBrainsMono', ['JetBrainsMono-Regular.ttf', 'JetBrainsMono-Medium.ttf', 'JetBrainsMono-SemiBold.ttf']);
  await fam('Roboto', ['Inter-Regular.ttf', 'Inter-Medium.ttf', 'Inter-SemiBold.ttf', 'Inter-Bold.ttf']);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Directory? tmp;
  var scope = 900;

  setUpAll(_fonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('pp_topics_');
    OfflineStore.instance
      ..configureTestDirectories(tmp!)
      ..setUserScope(scope++);
  });

  tearDown(() {
    Api.instance.testClient = http.Client();
    if (tmp?.existsSync() ?? false) tmp!.deleteSync(recursive: true);
  });

  AppState signedIn(Future<http.Response> Function(http.Request) answer) {
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient(answer);
    return AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({'id': 7, 'username': 'u', 'display_name': 'U'});
  }

  Widget wrap(AppState s, Widget child, {double scale = 1, PPTheme theme = PPTheme.light}) => MultiProvider(
        providers: [ChangeNotifierProvider.value(value: s), ChangeNotifierProvider(create: (_) => NavController()..goPractice(2))],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(theme, accentFor(theme, 'clay')),
          builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
          home: Scaffold(body: child),
        ),
      );

  Future<void> settle(WidgetTester t, [int rounds = 10]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> tapOn(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settle(t, 6);
  }

  void size(WidgetTester t, double width, [double height = 900]) {
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  Widget opener(BankFilters f, Map<String, dynamic> facets) => Builder(
        builder: (ctx) => TextButton(onPressed: () => showBankFiltersSheet(context: ctx, filters: f, facets: facets), child: const Text('open')),
      );

  /// The list inside the sheet on top is built lazily: scroll until the row is there.
  Future<void> reach(WidgetTester t, Finder f) async {
    await t.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).last);
    await t.pump();
  }

  Finder row(String key) => find.byKey(ValueKey(key));

  test('a topic covers its subtopics and a syllabus its topics', () {
    final tree = readTopicTree(_tree(12));
    var sel = toggleTopic({}, 'u:phys-2025:A.1.1', tree);
    sel = toggleTopic(sel, 'u:phys-2025:A.2', tree);
    expect(sel, {'u:phys-2025:A.1.1', 'u:phys-2025:A.2'});
    sel = toggleTopic(sel, 'u:phys-2025:A.1', tree);
    expect(sel, {'u:phys-2025:A.2', 'u:phys-2025:A.1'});
    expect(toggleTopic(sel, 'u:phys-2025:A.1.2', tree), {'u:phys-2025:A.2', 'u:phys-2025:A.1.2'});
    expect(toggleTopic(sel, 'u:phys-2025', tree), {'u:phys-2025'});
  });

  test('saved names become keys when they name one current topic; the others stay', () {
    final tree = readTopicTree(_tree(12));
    expect(savedTopicKeys(['kinematics [HL]', 'A.2 Forces and momentum', 'Mechanics', 'Old name', 'u:phys-2025:E.3'], tree),
        {'kinematics [HL]': 'u:phys-2025:A.1', 'A.2 Forces and momentum': 'u:phys-2025:A.2'});
    expect(topicTreeLabels(tree)['u:phys-2016:2'], 'Mechanics (previous syllabus)');
    expect(readTopicTree(null), isEmpty);
  });

  test('offline: keys match downloaded questions, stored names still do', () async {
    Map<String, dynamic> q(int id, String topic, [Map<String, dynamic>? unit]) =>
        {'id': id, 'db_id': id, 'subject_name': 'Physics', 'topic': topic, 'year': 2020 + id, if (unit != null) 'unit': unit};
    final store = OfflineStore.instance;
    await store.writeVaultQuestions([
      q(1, 'x', {'key': 'u:phys-2025:A.1', 'sub_key': 'u:phys-2025:A.1.1', 'topic': 'A.1 Kinematics', 'sub': 'A.1.1 Displacement'}),
      q(2, 'x', {'key': 'u:phys-2025:A.1', 'sub_key': '', 'topic': 'A.1 Kinematics', 'sub': ''}),
      q(3, 'x', {'key': 'u:phys-2025:A.2', 'sub_key': '', 'topic': 'A.2 Forces and momentum', 'sub': '', 'more': ['A.1 Kinematics']}),
      q(4, 'Kinematics'), // downloaded by an older version
      q(5, 'Old name'),
    ]);
    Future<Set<int>> ids(List<String> topics, [Map<String, String> names = const {}]) async {
      final r = await store.queryOfflineBank(topics: topics, topicNames: names, pageSize: 50);
      return {for (final m in r['questions'] as List) (m as Map)['id'] as int};
    }

    expect(await ids(['u:phys-2025:A.1'], {'u:phys-2025:A.1': 'A.1 Kinematics'}), {1, 2, 3, 4});
    expect(await ids(['u:phys-2025:A.1.1']), {1});
    expect(await ids(['u:phys-2025:A.1~']), {2});
    expect(await ids(['u:phys-2025']), {1, 2, 3});
    expect(await ids(['Old name']), {5});
    expect(await ids(['Old name', 'u:phys-2025:A.2'], {'u:phys-2025:A.2': 'A.2 Forces and momentum'}), {3, 5});
    expect(Question(q(1, 'x', {'topic': 'A.1 Kinematics', 'sub': 'A.1.1 Displacement'})).topicName, 'A.1.1 Displacement');
    expect(Question(q(9, 'raw')).topicName, 'raw');
  });

  testWidgets('tree in order, old syllabus closed, keys in the request, saved names converted or kept', (t) async {
    size(t, 412);
    final asked = <Map<String, String>>[];
    final s = (await t.runAsync(() async => signedIn((r) async {
          if (r.url.path != '/api/bank') return _json({});
          asked.add(r.url.queryParameters);
          return _json({'facets': _facets(r.url.queryParameters['level'] == 'HL' ? 5 : 12)});
        })))!;
    final f = BankFilters()..topics = {'Forces and momentum', 'Old name'};
    await t.pumpWidget(wrap(s, opener(f, _facets(12))));
    await tapOn(t, find.text('open'));
    expect(f.topics, {'u:phys-2025:A.2', 'Old name'});
    expect(f.topicLabel('u:phys-2025:A.2'), 'A.2 Forces and momentum');
    expect(find.widgetWithText(PPChip, 'Old name ×'), findsOneWidget);
    expect(find.widgetWithText(PPChip, 'A.2 Forces and momentum ×'), findsOneWidget);
    expect(asked.last['topics'], 'u:phys-2025:A.2||Old name');

    await tapOn(t, find.byType(PPPickerField));
    expect(row('Old name'), findsOneWidget); // can be unticked here too
    double y(String key) => t.getTopLeft(row(key)).dy;
    expect(y('u:phys-2025:A.1') < y('u:phys-2025:A.2'), isTrue);
    expect(y('u:phys-2025:A.2') < y('u:phys-2025:E.3'), isTrue);
    expect(row('u:phys-2025:A.1.1'), findsNothing);
    expect(row('u:phys-2016:2'), findsNothing);
    await tapOn(t, row('open u:phys-2025:A.1'));
    await tapOn(t, row('u:phys-2025:A.1.1'));
    await reach(t, row('prev u:phys-2016'));
    await tapOn(t, row('prev u:phys-2016'));
    await reach(t, row('u:phys-2016:2'));
    await tapOn(t, row('u:phys-2016:2'));
    await tapOn(t, find.textContaining('Apply ('));
    expect(f.topics, {'u:phys-2025:A.2', 'Old name', 'u:phys-2025:A.1.1', 'u:phys-2016:2'});
    final q = f.query(1, 15, false);
    expect(q['topics'], f.topics.join('||'));
    expect(f.packBody(mySubjects: const [])['topics'], f.topics.toList());
    expect(BankFilters.fromJson(f.toJson()).topicLabel('u:phys-2016:2'), 'Mechanics (previous syllabus)');

    // another filter: new counts
    await tapOn(t, find.text('HL').first);
    expect(asked.last['level'], 'HL');
    await t.scrollUntilVisible(find.byType(PPPickerField), -200, scrollable: find.byType(Scrollable).last);
    await tapOn(t, find.byType(PPPickerField));
    expect(find.descendant(of: row('u:phys-2025:A.1'), matching: find.text('5')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a server without the list keeps the flat one', (t) async {
    size(t, 412);
    final s = (await t.runAsync(() async => signedIn((r) async => _json({}))))!;
    final f = BankFilters();
    await t.pumpWidget(wrap(s, opener(f, {'topics': [{'name': 'Kinematics', 'count': 3}]})));
    await tapOn(t, find.text('open'));
    await tapOn(t, find.byType(PPPickerField));
    await tapOn(t, find.text('Kinematics'));
    await tapOn(t, find.textContaining('Apply ('));
    expect(f.topics, {'Kinematics'});
  });

  testWidgets('searching for a topic and applying it closes the list without an error', (t) async {
    size(t, 412, 2400);
    final s = (await t.runAsync(() async => signedIn((r) async =>
        _json(r.url.path == '/api/packs/autofill-preview' ? {'matched_count': 4, 'topic_tree': _tree(12)} : <String, dynamic>{}))))!;
    await t.pumpWidget(wrap(s, const PacksScreen()));
    await settle(t);
    await tapOn(t, find.byType(PPPickerField));
    await t.enterText(find.byType(TextField).last, 'forces');
    await settle(t, 3);
    await tapOn(t, row('u:phys-2025:A.2'));
    await tapOn(t, find.textContaining('Apply ('));
    await settle(t);
    expect(t.takeException(), isNull);
    expect(find.widgetWithText(PPChip, 'A.2 Forces and momentum ×'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  testWidgets('Packs picks from the same tree and sends keys', (t) async {
    size(t, 412, 2400);
    final previews = <Map<String, dynamic>>[];
    final s = (await t.runAsync(() async => signedIn((r) async {
          if (r.url.path == '/api/packs/autofill-preview') {
            previews.add(jsonDecode(r.body) as Map<String, dynamic>);
            return _json({'matched_count': 4, 'topic_tree': _tree(12)});
          }
          return _json({});
        })))!;
    await t.pumpWidget(wrap(s, const PacksScreen()));
    await settle(t);
    await tapOn(t, find.byType(PPPickerField));
    await tapOn(t, row('u:phys-2025:A.2'));
    await tapOn(t, find.textContaining('Apply ('));
    await settle(t);
    expect(previews.last['topics'], ['u:phys-2025:A.2']);
    expect(find.widgetWithText(PPChip, 'A.2 Forces and momentum ×'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  for (final (w, h) in const [(320.0, 640.0), (360.0, 740.0), (430.0, 900.0), (800.0, 1280.0)]) {
    for (final scale in const [1.0, 1.5]) {
      for (final theme in const [PPTheme.light, PPTheme.midnight]) {
        testWidgets('no overflow at ${w.toInt()} × ${h.toInt()}, text $scale, ${theme.name}', (t) async {
          size(t, w, h);
          final s = (await t.runAsync(() async => signedIn((r) async => _json({'facets': _facets(12)}))))!;
          final f = BankFilters()..topics = {'A very long topic name that was saved by an earlier version of the app'};
          await t.pumpWidget(wrap(s, opener(f, _facets(12)), scale: scale, theme: theme));
          await tapOn(t, find.text('open'));
          await reach(t, find.byType(PPPickerField));
          await tapOn(t, find.byType(PPPickerField));
          await reach(t, row('open u:phys-2025:A.1'));
          await tapOn(t, row('open u:phys-2025:A.1'));
          expect(t.getSize(row('open u:phys-2025:A.1')).height, greaterThanOrEqualTo(44));
          expect(t.getSize(row('u:phys-2025:A.1')).height, greaterThanOrEqualTo(44));
          await reach(t, row('prev u:phys-2016'));
          await tapOn(t, row('prev u:phys-2016'));
          await reach(t, row('u:phys-2016:2'));
          expect(t.takeException(), isNull);
        });
      }
    }
  }

  for (final (name, w, h, theme) in const [('360-light', 360.0, 780.0, PPTheme.light), ('360-dark', 360.0, 780.0, PPTheme.midnight), ('800', 800.0, 1280.0, PPTheme.light)]) {
    testWidgets('pictures $name', (t) async {
      size(t, w, h);
      final dir = Platform.environment['PP_SHOT_DIR']!;
      final s = (await t.runAsync(() async => signedIn((r) async => _json({'facets': _facets(12)}))))!;
      final f = BankFilters()..topics = {'Forces and momentum', 'Old name'};
      await t.pumpWidget(wrap(s, opener(f, _facets(12)), theme: theme));
      await tapOn(t, find.text('open'));
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('$dir/app-filters-$name.png'));
      await tapOn(t, find.byType(PPPickerField));
      await tapOn(t, row('open u:phys-2025:A.1'));
      await tapOn(t, row('u:phys-2025:A.1.2'));
      await reach(t, row('prev u:phys-2016'));
      await tapOn(t, row('prev u:phys-2016'));
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('$dir/app-topics-$name.png'));
    }, skip: !_shots);
  }
}
