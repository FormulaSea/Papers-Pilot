import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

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
import 'package:paperpilot/screens/packs_screen.dart';
import 'package:paperpilot/screens/practice_session.dart';
import 'package:paperpilot/screens/questions_screen.dart';
import 'package:paperpilot/screens/today_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/common.dart';

http.Response _json(Object body) =>
    http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});

/// Plain-Dart reference filter matching the server/offline contract for fuzz verification.
List<Map<String, dynamic>> _plainFilter(
  List<Map<String, dynamic>> all, {
  String subject = '',
  List<String> topics = const [],
  String level = '',
  String paper = '',
  String difficulty = '',
  String status = '',
  String season = '',
  List<int> years = const [],
  int? yearMin,
  int? yearMax,
  int? marksMin,
  int? marksMax,
  String tz = '',
  bool bookmarked = false,
  List<SubjectPref> mySubjects = const [],
}) {
  String canonSubj(String raw) {
    var s = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    s = s.replaceFirst(RegExp(r'\s*\(First Assessment (?:20[01]\d|202[0-5])\)\s*$', caseSensitive: false), '').trim();
    s = s.replaceFirst(RegExp(r'\s+(?:HL|SL|SL/HL)\s*$', caseSensitive: false), '').trim();
    final l = s.toLowerCase();
    if (l == 'ib mathematics' || l == 'mathematics' || l == 'ib mathematics aa' || l == 'ib math aa') {
      return 'ib mathematics: analysis & approaches';
    }
    if (l == 'ib mathematics ai' || l == 'ib math ai') {
      return 'ib mathematics: applications & interpretation';
    }
    return l;
  }

  final statusPicks = filterValues(status.toLowerCase());
  var needBm = bookmarked;
  if (statusPicks.remove('bookmarked')) needBm = true;
  final statuses = <String>{
    for (final v in statusPicks)
      ...switch (v) { 'mistakes' => const ['wrong', 'partial'], 'unseen' => const ['unseen', ''], _ => [v] },
  };
  final papers = filterValues(paper.toLowerCase());
  final diffs = filterValues(difficulty.toLowerCase()).toSet();
  final seasons = {
    for (final s in filterValues(season.toLowerCase()))
      if (s == 'may' || s == 'summer')
        'may'
      else if (s == 'november' || s == 'nov' || s == 'winter')
        'november',
  };
  final zones = filterValues(tz.toUpperCase()).toSet();
  final wantedYears = years.where((y) => y > 0).take(40).toSet();
  final topicSet = topics.map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toSet();

  final subjLow = subject.trim().toLowerCase();
  final picked = level.trim().toUpperCase();
  var lvlUp = picked == 'ALL' ? '' : picked;
  if (picked.isEmpty && subjLow.isNotEmpty) {
    for (final p in mySubjects) {
      if (canonSubj(p.subject) == canonSubj(subjLow)) lvlUp = p.level.trim().toUpperCase();
    }
  }

  String plainSeason(String raw) {
    final s = raw.trim().toLowerCase();
    if (s.contains('may') || s.contains('summer')) return 'may';
    if (s.contains('nov') || s.contains('winter')) return 'november';
    return '';
  }

  final out = <Map<String, dynamic>>[];
  for (final m in all) {
    final mSubj = '${m['subject_name'] ?? ''}'.trim();
    final mTopic = '${m['topic'] ?? m['primary_topic'] ?? ''}'.trim();
    final mLevel = '${m['level'] ?? ''}'.trim().toUpperCase();
    final mPaper = '${m['paper'] ?? ''}'.trim();
    final mDiff = '${m['rating'] ?? ''}'.trim().toLowerCase();
    final mStatus = '${m['mastery_status'] ?? 'unseen'}'.trim().toLowerCase();
    final mYear = (m['year'] as num?)?.toInt() ?? 0;
    final mMarks = (m['marks'] as num?)?.toInt() ?? 0;
    final mSession = '${m['session'] ?? ''}'.trim();
    final mTz = '${m['tz'] ?? ''}'.trim().toUpperCase();
    final mBm = m['is_bookmarked'] == true || m['is_bookmarked'] == 1;
    final mTopics = <String>{
      if (mTopic.isNotEmpty) mTopic,
      if (m['topics'] is List)
        for (final t in m['topics'] as List)
          if ('$t'.trim().isNotEmpty) '$t'.trim(),
    };

    if (subjLow.isNotEmpty && canonSubj(mSubj) != canonSubj(subjLow)) continue;
    if (subjLow.isEmpty && mySubjects.isNotEmpty) {
      final cs = canonSubj(mSubj);
      final ok = mySubjects.any((p) =>
          canonSubj(p.subject) == cs &&
          (picked.isNotEmpty || p.level.isEmpty || mLevel.isEmpty || mLevel.contains(p.level.toUpperCase())));
      if (!ok) continue;
    }
    if (lvlUp.isNotEmpty && mLevel.isNotEmpty && mLevel != lvlUp && !mLevel.contains(lvlUp)) continue;
    if (topicSet.isNotEmpty && !mTopics.any((t) => topicSet.contains(t.toLowerCase()))) continue;
    if (papers.isNotEmpty && !papers.any(mPaper.toLowerCase().contains)) continue;
    if (diffs.isNotEmpty && !diffs.contains(mDiff.isEmpty ? 'unrated' : mDiff)) continue;
    if (statuses.isNotEmpty && !statuses.contains(mStatus)) continue;
    if (seasons.isNotEmpty) {
      final ms = plainSeason(mSession);
      if (ms.isEmpty || !seasons.contains(ms)) continue;
    }
    if (wantedYears.isNotEmpty) {
      if (mYear <= 0 || !wantedYears.contains(mYear)) continue;
    } else {
      if (yearMin != null && mYear > 0 && mYear < yearMin) continue;
      if (yearMax != null && mYear > yearMax) continue;
    }
    final marksKnown = m['marks_verified'] != false && mMarks > 0;
    if (marksKnown && marksMin != null && mMarks < marksMin) continue;
    if (marksKnown && marksMax != null && mMarks > marksMax) continue;
    if (zones.isNotEmpty) {
      final ok = zones.any((z) => z == 'TZ0' ? (mTz.isEmpty || mTz == 'TZ0') : mTz == z);
      if (!ok) continue;
    }
    if (needBm && !mBm) continue;
    out.add(m);
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Directory? tmp;
  var scope = 900;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('pp_same_filters_');
    OfflineStore.instance
      ..configureTestDirectories(tmp!)
      ..setUserScope(scope++);
  });

  tearDown(() {
    Api.instance.testClient = http.Client();
    if (tmp?.existsSync() ?? false) tmp!.deleteSync(recursive: true);
  });

  AppState signedIn(Future<http.Response> Function(http.Request) answer, {int userId = 7, List<Map<String, String>>? subjects}) {
    Api.instance
      ..baseUrl = 'http://pp.test'
      ..testClient = MockClient(answer);
    return AppState()
      ..auth = AuthStatus.signedIn
      ..user = User.fromJson({
        'id': userId,
        'username': 'u$userId',
        'display_name': 'Student $userId',
        'my_subjects': subjects ??
            [
              {'subject': 'IB Physics', 'level': 'HL'},
              {'subject': 'IB Chemistry', 'level': 'SL'},
            ],
      });
  }

  Widget wrap(AppState s, Widget child, {NavController? nav, double scale = 1}) => MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: s),
          ChangeNotifierProvider.value(value: nav ?? (NavController()..goPractice(0))),
          ChangeNotifierProvider(create: (_) => Updater()),
        ],
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          builder: (context, app) =>
              MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
          home: Scaffold(body: child),
        ),
      );

  Future<void> settle(WidgetTester t, [int rounds = 12]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> tapOn(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settle(t, 6);
  }

  void phone(WidgetTester t, {double width = 412, double height = 900}) {
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  // -------------------------------------------------------------------------
  // 1. Query and pack body carry every choice; single years vs range; chips
  // -------------------------------------------------------------------------
  test('BankFilters query() and packBody() carry every choice and obey the contract', () {
    final mine = [SubjectPref('IB Physics', 'HL')];
    final f = BankFilters()
      ..subject = 'IB Physics'
      ..topics = {'A.1 Kinematics', 'A.2 Forces'}
      ..level = 'SL'
      ..paper = 'Paper 1,Paper 2'
      ..difficulty = 'easy,hard'
      ..toggleStatus('unseen')
      ..toggleStatus('mistakes')
      ..toggleStatus('bookmarked')
      ..toggleSeason('november')
      ..toggleSeason('may')
      ..toggleZone('TZ0')
      ..toggleZone('TZ2')
      ..toggleZone('TZ3')
      ..setYearRange(2018, 2022)
      ..toggleYear(2024)
      ..toggleYear(2021)
      ..marksMin = 3
      ..marksMax = 12
      ..search = 'momentum'
      ..setSort('random', rng: math.Random(123));

    // Single years cleared the range
    expect(f.yearMin, isNull);
    expect(f.yearMax, isNull);
    expect(f.seed, isNotNull);
    expect(f.seed!, inInclusiveRange(0, BankFilters.maxSeed));

    final q = f.query(2, 15, true, myLevel: 'HL');
    expect(q['subject'], 'IB Physics');
    expect(q['topics']?.split('||').toSet(), {'A.1 Kinematics', 'A.2 Forces'});
    expect(q['level'], 'SL');
    expect(q['paper'], 'Paper 1,Paper 2');
    expect(q['difficulty'], 'easy,hard');
    expect(q['status'], 'unseen,mistakes');
    expect(q['bookmarked'], 'true');
    expect(q['season'], 'may,november');
    expect(q['tz'], 'TZ2,TZ3,TZ0');
    expect(q['years'], '2021,2024');
    expect(q.containsKey('year_min'), isFalse);
    expect(q.containsKey('year_max'), isFalse);
    expect(q['marks_min'], '3');
    expect(q['marks_max'], '12');
    expect(q['search'], 'momentum');
    expect(q['sort'], 'random');
    expect(q['seed'], '${f.seed}');
    expect(q['page'], '2');
    expect(q['page_size'], '15');

    final body = f.packBody(mySubjects: mine, maxQuestions: 12, excludeIds: const [1, 2]);
    expect(body['subject'], 'IB Physics');
    expect((body['topics'] as List).toSet(), {'A.1 Kinematics', 'A.2 Forces'});
    expect(body['level'], 'SL');
    expect(body['paper'], 'Paper 1,Paper 2');
    expect(body['difficulty'], 'easy,hard');
    expect(body['status'], 'unseen,mistakes,bookmarked');
    expect(body['season'], 'may,november');
    expect(body['tz'], 'TZ2,TZ3,TZ0');
    expect(body['years'], '2021,2024');
    expect(body['year_min'], isNull);
    expect(body['year_max'], isNull);
    expect(body['marks_min'], 3);
    expect(body['marks_max'], 12);
    expect(body.containsKey('sort') || body.containsKey('seed'), isFalse); // drawn anew each time
    expect(body['randomize'], isTrue);
    expect(body['max_questions'], 12);
    expect(body['exclude_ids'], [1, 2]);

    // If both years and yearMin/yearMax are somehow set, years wins
    f
      ..yearMin = 2015
      ..yearMax = 2019;
    final qYearsWin = f.query(1, 15, true);
    expect(qYearsWin['years'], '2021,2024');
    expect(qYearsWin.containsKey('year_min'), isFalse);
    expect(qYearsWin.containsKey('year_max'), isFalse);
    final bYearsWin = f.packBody(mySubjects: mine);
    expect(bYearsWin['years'], '2021,2024');
    expect(bYearsWin['year_min'], isNull);
    expect(bYearsWin['year_max'], isNull);

    // Setting year range clears single years
    f.setYearRange(2019, 2023);
    expect(f.years, isEmpty);
    expect(f.query(1, 15, true)['year_min'], '2019');
    expect(f.query(1, 15, true)['year_max'], '2023');
    expect(f.query(1, 15, true).containsKey('years'), isFalse);

    // sort=random without seed omits seed
    f
      ..sort = 'random'
      ..seed = null;
    expect(f.query(1, 15, false)['sort'], 'random');
    expect(f.query(1, 15, false).containsKey('seed'), isFalse);
    expect(f.packBody(mySubjects: mine).containsKey('seed'), isFalse);

    // Max 40 years cap
    for (var y = 1980; y < 2030; y++) {
      f.toggleYear(y);
    }
    expect(f.orderedYears.length, 40);

    // Chips include Season, Zone (No zone), years, Shuffled, and tapping removes them
    final f2 = BankFilters()
      ..toggleSeason('may')
      ..toggleZone('TZ0')
      ..toggleYear(2023)
      ..setSort('random', rng: math.Random(7));
    expect(f2.count, 3);
    var changed = 0;
    final chips = f2.chips(() => changed++);
    expect(chips.map((e) => e.$1).toList(), ['May', 'No zone', '2023', 'Shuffled']);
    for (final c in chips) {
      c.$2();
    }
    expect(changed, 4);
    expect(f2.isDefault, isTrue);

    // Reset clears every field
    f.reset();
    expect(f.isDefault, isTrue);
    expect(f.count, 0);
    expect(f.seasons, isEmpty);
    expect(f.zones, isEmpty);
    expect(f.years, isEmpty);
    expect(f.seed, isNull);
    expect(f.sort, 'year_desc');
  });

  testWidgets('PacksScreen More options sends identical body to preview and fill', (t) async {
    phone(t, height: 3200);
    final previews = <Map<String, dynamic>>[];
    final fills = <Map<String, dynamic>>[];
    final s = (await t.runAsync(() async => signedIn((r) async {
          if (r.url.path == '/api/packs/autofill-preview') {
            previews.add(jsonDecode(r.body) as Map<String, dynamic>);
            return _json({'matched_count': 4});
          }
          if (r.url.path == '/api/packs/autofill') {
            fills.add(jsonDecode(r.body) as Map<String, dynamic>);
            return _json({'questions': []});
          }
          return _json({});
        })))!;
    await t.pumpWidget(wrap(s, const PacksScreen(), nav: NavController()..goPractice(2)));
    await settle(t);
    await tapOn(t, find.text('More options'));
    await tapOn(t, find.widgetWithText(PPChip, 'May'));
    await tapOn(t, find.widgetWithText(PPChip, 'TZ3'));
    await tapOn(t, find.widgetWithText(PPChip, 'No zone'));
    await tapOn(t, find.widgetWithText(PPChip, '${DateTime.now().year - 1}'));
    await tapOn(t, find.widgetWithText(PPChip, 'Shuffled'));
    await settle(t, 12);
    await tapOn(t, find.textContaining('Fill with').first);
    await settle(t, 10);

    expect(previews, isNotEmpty);
    expect(fills, isNotEmpty);
    expect(fills.last, equals(previews.last));
    expect(fills.last['season'], 'may');
    expect(fills.last['tz'], 'TZ3,TZ0');
    expect(fills.last['years'], '${DateTime.now().year - 1}');
    expect(fills.last['year_min'], isNull);
    expect(fills.last['year_max'], isNull);
    expect(previews.first['randomize'], isTrue); // mixed from the start, as always
    expect(fills.last['randomize'], isTrue);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });

  // -------------------------------------------------------------------------
  // 2. 200 random combinations of queryOfflineBank against a plain filter
  // -------------------------------------------------------------------------
  test('200 random combinations of queryOfflineBank match plain contract filter', () async {
    final store = OfflineStore.instance;
    final rng = math.Random(20261225);

    const allSubjects = ['IB Physics', 'IB Chemistry', 'IB Mathematics: Analysis & Approaches'];
    const allTopics = ['A.1 Motion', 'A.2 Forces', 'B.1 Thermal', 'C.1 Waves'];
    const allLevels = ['HL', 'SL', 'HL, SL', ''];
    const allPapers = ['Paper 1A', 'Paper 1B', 'Paper 2', 'Paper 3'];
    const allRatings = ['easy', 'medium', 'hard', ''];
    const allStatuses = ['', 'unseen', 'wrong', 'partial', 'correct'];
    const allSessions = ['May 2023', 'November 2021', 'Summer 2020', 'Winter 2019', 'Nov 2022', 'Specimen 2025', ''];
    const allTzs = ['TZ0', 'TZ1', 'TZ2', 'TZ3', ''];
    const allYears = [2018, 2019, 2020, 2021, 2022, 2023, 2024, 2025, 0, null];

    final vault = <Map<String, dynamic>>[];
    for (var i = 1; i <= 60; i++) {
      final t1 = allTopics[rng.nextInt(allTopics.length)];
      final t2 = allTopics[rng.nextInt(allTopics.length)];
      final yr = allYears[rng.nextInt(allYears.length)];
      vault.add({
        'id': i,
        'db_id': i,
        'subject_name': allSubjects[rng.nextInt(allSubjects.length)],
        'topic': t1,
        'topics': t1 == t2 ? [t1] : [t1, t2],
        'level': allLevels[rng.nextInt(allLevels.length)],
        'paper': allPapers[rng.nextInt(allPapers.length)],
        'rating': allRatings[rng.nextInt(allRatings.length)],
        'mastery_status': allStatuses[rng.nextInt(allStatuses.length)],
        'session': allSessions[rng.nextInt(allSessions.length)],
        'tz': allTzs[rng.nextInt(allTzs.length)],
        if (yr != null) 'year': yr,
        'marks': 1 + rng.nextInt(15),
        'marks_verified': rng.nextInt(5) != 0,
        'is_bookmarked': rng.nextInt(3) == 0,
      });
    }
    await store.writeVaultQuestions(vault);

    // Explicit contract edge checks first
    final noSeason = {for (final m in vault) if ('${m['session'] ?? ''}'.isEmpty || '${m['session']}' == 'Specimen 2025') m['id']};
    final mayNov = await store.queryOfflineBank(season: 'may,november', pageSize: 100);
    final mayNovIds = {for (final m in mayNov['questions'] as List) (m as Map)['id']};
    expect(mayNovIds.intersection(noSeason), isEmpty);

    final noYear = {for (final m in vault) if (((m['year'] as num?)?.toInt() ?? 0) <= 0) m['id']};
    final allYearsRes = await store.queryOfflineBank(years: const [2018, 2019, 2020, 2021, 2022, 2023, 2024, 2025], pageSize: 100);
    final allYearsIds = {for (final m in allYearsRes['questions'] as List) (m as Map)['id']};
    expect(allYearsIds.intersection(noYear), isEmpty);

    // sort=random without seed keeps year_desc
    final unseeded = (await store.queryOfflineBank(sort: 'random', pageSize: 100))['questions'] as List;
    final yearDesc = (await store.queryOfflineBank(sort: 'year_desc', pageSize: 100))['questions'] as List;
    expect(
      [for (final m in unseeded) ((m as Map)['year'] as num?)?.toInt() ?? 0],
      [for (final m in yearDesc) ((m as Map)['year'] as num?)?.toInt() ?? 0],
    );

    List<T> pickSubset<T>(List<T> pool) => [for (final x in pool) if (rng.nextBool()) x];

    for (var iter = 0; iter < 200; iter++) {
      final subj = rng.nextInt(3) == 0 ? allSubjects[rng.nextInt(allSubjects.length)] : '';
      final topics = rng.nextInt(3) == 0 ? pickSubset(allTopics) : const <String>[];
      final level = const ['', '', 'HL', 'SL', 'ALL'][rng.nextInt(5)];
      final paper = rng.nextInt(3) == 0 ? pickSubset(const ['Paper 1', 'Paper 2', 'Paper 3']).join(',') : '';
      final difficulty = rng.nextInt(3) == 0 ? pickSubset(const ['easy', 'medium', 'hard', 'unrated']).join(',') : '';
      final status = rng.nextInt(3) == 0 ? pickSubset(const ['unseen', 'mistakes', 'correct', 'bookmarked']).join(',') : '';
      final season = rng.nextInt(2) == 0 ? pickSubset(const ['may', 'november']).join(',') : '';
      final tz = rng.nextInt(2) == 0 ? pickSubset(const ['TZ0', 'TZ1', 'TZ2', 'TZ3']).join(',') : '';
      final years = rng.nextInt(2) == 0 ? pickSubset(const [2018, 2019, 2020, 2021, 2022, 2023, 2024, 2025]) : const <int>[];
      final yearMin = rng.nextInt(3) == 0 ? 2019 + rng.nextInt(4) : null;
      final yearMax = rng.nextInt(3) == 0 ? 2021 + rng.nextInt(5) : null;
      final marksMin = rng.nextInt(4) == 0 ? 1 + rng.nextInt(6) : null;
      final marksMax = rng.nextInt(4) == 0 ? 6 + rng.nextInt(10) : null;
      final bookmarked = rng.nextInt(5) == 0;
      final mySubjects = rng.nextBool()
          ? [SubjectPref('IB Physics', 'HL'), SubjectPref('IB Chemistry', 'SL')]
          : const <SubjectPref>[];
      final useRandom = rng.nextBool();
      final seed = useRandom ? rng.nextInt(1 << 31) : null;

      final got = await store.queryOfflineBank(
        subject: subj,
        topics: topics,
        level: level,
        paper: paper,
        difficulty: difficulty,
        status: status,
        season: season,
        years: years,
        yearMin: yearMin,
        yearMax: yearMax,
        marksMin: marksMin,
        marksMax: marksMax,
        tz: tz,
        bookmarked: bookmarked,
        sort: useRandom ? 'random' : 'year_desc',
        seed: seed,
        page: 1,
        pageSize: 200,
        mySubjects: mySubjects,
      );
      final expected = _plainFilter(
        vault,
        subject: subj,
        topics: topics,
        level: level,
        paper: paper,
        difficulty: difficulty,
        status: status,
        season: season,
        years: years,
        yearMin: yearMin,
        yearMax: yearMax,
        marksMin: marksMin,
        marksMax: marksMax,
        tz: tz,
        bookmarked: bookmarked,
        mySubjects: mySubjects,
      );

      final gotIds = {for (final m in got['questions'] as List) (m as Map)['id'] as int};
      final expIds = {for (final m in expected) m['id'] as int};
      expect(gotIds, expIds, reason: 'Mismatch on combo #$iter');
      expect(got['total_matching'], expIds.length, reason: 'Total mismatch on combo #$iter');
    }
  });

  // -------------------------------------------------------------------------
  // 3. Shuffle paging without repeats or gaps
  // -------------------------------------------------------------------------
  test('seeded shuffle pages have no repeats or gaps, even when unseen items leave mid-session', () async {
    final store = OfflineStore.instance;
    const total = 37;
    const pageSize = 7;
    await store.writeVaultQuestions([
      for (var i = 1; i <= total; i++)
        {'id': i, 'db_id': i, 'subject_name': 'IB Physics', 'year': 2020 + (i % 6), 'mastery_status': 'unseen'},
    ]);

    Future<List<int>> allPages(int seed) async {
      final out = <int>[];
      for (var p = 1; p <= 6; p++) {
        final r = await store.queryOfflineBank(sort: 'random', seed: seed, page: p, pageSize: pageSize);
        out.addAll([for (final m in r['questions'] as List) (m as Map)['id'] as int]);
      }
      return out;
    }

    final run1 = await allPages(42);
    final run2 = await allPages(42);
    final runOther = await allPages(99);
    final runZero = await allPages(0);
    final runMax = await allPages(BankFilters.maxSeed);

    expect(run1.length, total);
    expect(run1.toSet(), {for (var i = 1; i <= total; i++) i});
    expect(run2, run1);
    expect(runOther, isNot(equals(run1)));
    expect(runOther.toSet(), {for (var i = 1; i <= total; i++) i});
    expect(runZero.toSet(), {for (var i = 1; i <= total; i++) i});
    expect(runMax.toSet(), {for (var i = 1; i <= total; i++) i});

    // Mark page 1 items as mastered mid-session while filtering status='unseen' with seen
    final p1 = await store.queryOfflineBank(status: 'unseen', sort: 'random', seed: 42, page: 1, pageSize: pageSize);
    final collected = <int>[for (final m in p1['questions'] as List) (m as Map)['id'] as int];
    final marked = collected.toSet();
    await store.writeVaultQuestions([
      for (var i = 1; i <= total; i++)
        {
          'id': i,
          'db_id': i,
          'subject_name': 'IB Physics',
          'year': 2020 + (i % 6),
          'mastery_status': marked.contains(i) ? 'correct' : 'unseen',
        },
    ]);
    for (var p = 2; p <= 6; p++) {
      final r = await store.queryOfflineBank(
        status: 'unseen',
        sort: 'random',
        seed: 42,
        page: p,
        pageSize: pageSize,
        seen: collected.toSet(),
      );
      collected.addAll([for (final m in r['questions'] as List) (m as Map)['id'] as int]);
    }
    expect(collected.length, total);
    expect(collected.toSet(), {for (var i = 1; i <= total; i++) i});
  });

  // -------------------------------------------------------------------------
  // 4. Choices remembered per student and gone after reset / sign-out
  // -------------------------------------------------------------------------
  test('choices are remembered per student, omit search text, and clear on reset and sign-out', () async {
    final f1 = BankFilters()
      ..subject = 'IB Physics'
      ..toggleSeason('may')
      ..toggleZone('TZ1')
      ..toggleZone('TZ0')
      ..toggleYear(2023)
      ..setSort('random', rng: math.Random(55))
      ..search = 'do not remember this';
    final f2 = BankFilters()
      ..subject = 'IB Chemistry'
      ..toggleSeason('november')
      ..setYearRange(2019, 2021);

    await f1.saveForUser(101);
    await f2.saveForUser(202);

    final loaded1 = await BankFilters.loadForUser(101);
    final loaded2 = await BankFilters.loadForUser(202);
    expect(loaded1, isNotNull);
    expect(loaded1!.subject, 'IB Physics');
    expect(loaded1.seasons, {'may'});
    expect(loaded1.zones, {'TZ1', 'TZ0'});
    expect(loaded1.years, {2023});
    expect(loaded1.sort, 'random');
    expect(loaded1.seed, f1.seed);
    expect(loaded1.search, ''); // search text is never remembered

    expect(loaded2, isNotNull);
    expect(loaded2!.subject, 'IB Chemistry');
    expect(loaded2.seasons, {'november'});
    expect(loaded2.yearMin, 2019);
    expect(loaded2.yearMax, 2021);

    // Reset clears student 101 without affecting 202
    await BankFilters.clearForUser(101);
    expect(await BankFilters.loadForUser(101), isNull);
    expect(await BankFilters.loadForUser(202), isNotNull);

    // Sign-out wipes saved filter keys
    final s = signedIn((_) async => _json({'ok': true}), userId: 202);
    await s.signOut();
    expect(await BankFilters.loadForUser(202), isNull);

    // Account switch wipes previous student's saved filters via _wipeLocalUserData
    await f1.saveForUser(101);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('pp_last_user_id', 101);
    final s2 = signedIn((r) async {
      if (r.url.path == '/api/auth/login') {
        return _json({'user': {'id': 303, 'username': 'u303', 'display_name': 'U303'}});
      }
      return _json({});
    }, userId: 101);
    await s2.signIn('login', {'username': 'u303', 'password': 'pw'});
    expect(await BankFilters.loadForUser(101), isNull);
  });

  // -------------------------------------------------------------------------
  // 5. Filter sheet at 320 px and large text without exceptions + same seed across pages
  // -------------------------------------------------------------------------
  testWidgets('filter sheet fits 320 px at 1.0x and 1.8x text without exceptions and keeps shuffle seed on load more', (t) async {
    for (final scale in [1.0, 1.8]) {
      phone(t, width: 320, height: 700);
      final bankQueries = <Map<String, String>>[];
      final s = (await t.runAsync(() async => signedIn((r) async {
            if (r.url.path == '/api/bank') {
              bankQueries.add(r.url.queryParameters);
              final p = int.tryParse(r.url.queryParameters['page'] ?? '1') ?? 1;
              return _json({
                'questions': [
                  for (var i = 1; i <= 15; i++)
                    {
                      'db_id': (p - 1) * 15 + i,
                      'id': (p - 1) * 15 + i,
                      'subject_name': 'IB Physics',
                      'topic': 'A.1 Kinematics',
                      'paper': 'Paper 1',
                      'year': 2024,
                      'marks': 2,
                      'question_text': 'Q ${(p - 1) * 15 + i}',
                    },
                ],
                'total_matching': 30,
                'total_pages': 2,
                'page': p,
                'facets': {
                  'total_questions': 30,
                  'rated_questions': 5,
                  'subjects': [
                    {
                      'name': 'IB Physics',
                      'count': 30,
                      'topics': [{'name': 'A.1 Kinematics', 'count': 30}],
                    },
                  ],
                  'papers': [['Paper 1', 15], ['Paper 2', 15]],
                },
              });
            }
            return _json({});
          })))!;

      await t.pumpWidget(wrap(s, QuestionsScreen(key: ValueKey('qs_$scale')), scale: scale));
      await settle(t);
      await tapOn(t, find.text('Filters').first);
      final sheetList = find.byType(ListView).last;
      final sheetScroll = find.descendant(of: sheetList, matching: find.byType(Scrollable)).first;

      Future<void> scrollAndTap(Finder target) async {
        await t.scrollUntilVisible(target, 200, scrollable: sheetScroll);
        await t.pump();
        await t.tap(target);
        await settle(t, 4);
      }

      if (scale == 1.0) {
        await scrollAndTap(find.widgetWithText(PPChip, 'May'));
        await scrollAndTap(find.widgetWithText(PPChip, 'No zone'));
        await scrollAndTap(find.widgetWithText(PPChip, 'Shuffled'));
        await tapOn(t, find.text('Show questions'));
        await settle(t, 10);

        final p1Query = bankQueries.last;
        expect(p1Query['season'], 'may');
        expect(p1Query['tz'], 'TZ0');
        expect(p1Query['sort'], 'random');
        expect(p1Query['seed'], isNotNull);

        // Scroll to trigger load more (page 2) and verify the exact same seed is sent
        final feedScroll = find.byType(CustomScrollView).first;
        for (var i = 0; i < 8; i++) {
          await t.drag(feedScroll, const Offset(0, -600));
          await settle(t, 3);
        }
        final p2Queries = bankQueries.where((q) => q['page'] == '2').toList();
        expect(p2Queries, isNotEmpty);
        expect(p2Queries.last['sort'], 'random');
        expect(p2Queries.last['seed'], p1Query['seed']);

        // Scroll back to top to reveal the filter bar, then hit Reset: saved preferences are cleared
        t.widget<CustomScrollView>(feedScroll).controller!.jumpTo(0);
        await settle(t, 4);
        await tapOn(t, find.byTooltip('Filters, 2 on'));
        await tapOn(t, find.text('Reset filters'));
        await tapOn(t, find.text('Show questions'));
        await settle(t, 6);
        expect(await t.runAsync(() => BankFilters.loadForUser(7)), isNull);
      } else {
        for (var i = 0; i < 10; i++) {
          await t.drag(sheetList, const Offset(0, -280));
          await t.pump();
        }
        await tapOn(t, find.text('Show questions'));
      }
      expect(t.takeException(), isNull, reason: 'Overflow or exception at scale $scale');
      await t.pumpWidget(const SizedBox());
      await settle(t, 3);
      SharedPreferences.setMockInitialValues({});
    }
  });

  // -------------------------------------------------------------------------
  // 6. "Choose your own" on Today opens the same filter sheet and starts that set
  // -------------------------------------------------------------------------
  testWidgets('Choose your own on Today opens the filter sheet and starts the chosen set without navigation change', (t) async {
    phone(t, width: 390, height: 844);
    final bankQueries = <Map<String, String>>[];
    final nav = NavController();
    final s = (await t.runAsync(() async => signedIn((r) async {
          if (r.url.path == '/api/home') {
            return _json({
              'streak': {'current': 2, 'best': 4, 'daily_goal_questions': 5, 'today_distinct_questions': 1},
              'subject_cards': [
                {'subject': 'IB Physics', 'level': 'HL', 'attempted': 3, 'total_questions': 20},
              ],
              'totals': {'exam_cards_due': 2, 'mistakes': 1, 'attempted': 3},
            });
          }
          if (r.url.path == '/api/bank') {
            bankQueries.add(r.url.queryParameters);
            return _json({
              'questions': [
                {
                  'db_id': 77,
                  'id': 77,
                  'title': 'May 2024 TZ0 — Q77',
                  'subject_name': 'IB Physics',
                  'topic': 'A.1 Kinematics',
                  'paper': 'Paper 1',
                  'session': 'May 2024',
                  'tz': 'TZ0',
                  'year': 2024,
                  'marks': 4,
                  'question_text': 'Find the acceleration of the block.',
                },
              ],
              'total_matching': 1,
              'total_pages': 1,
              'facets': {
                'subjects': [
                  {
                    'name': 'IB Physics',
                    'count': 20,
                    'topics': [{'name': 'A.1 Kinematics', 'count': 20}],
                  },
                ],
                'papers': [['Paper 1', 10], ['Paper 2', 10]],
              },
            });
          }
          return _json({});
        })))!;

    await t.pumpWidget(wrap(s, const TodayScreen(), nav: nav));
    await settle(t, 14);

    expect(find.text('Choose your own'), findsOneWidget);
    await tapOn(t, find.text('Choose your own'));
    expect(find.text('Start set'), findsOneWidget);

    // in the sheet's order, which is the website's; the list is built as it is scrolled
    for (final chip in ['${DateTime.now().year - 1}', 'May', 'No zone', 'Shuffled']) {
      await t.scrollUntilVisible(find.widgetWithText(PPChip, chip), 200, scrollable: find.byType(Scrollable).last);
      await tapOn(t, find.widgetWithText(PPChip, chip));
    }
    await tapOn(t, find.text('Start set'));
    await settle(t, 12);

    // PracticeSession started with the chosen set, and Today tab did NOT navigate away
    expect(find.byType(PracticeSession), findsOneWidget);
    expect(nav.index, 0);

    final setQuery = bankQueries.lastWhere((q) => q['page_size'] == '15');
    expect(setQuery['season'], 'may');
    expect(setQuery['tz'], 'TZ0');
    expect(setQuery['years'], '${DateTime.now().year - 1}');
    expect(setQuery['sort'], 'random');
    expect(int.tryParse(setQuery['seed'] ?? ''), inInclusiveRange(0, BankFilters.maxSeed));

    // Choices were remembered for the student
    final saved = await t.runAsync(() => BankFilters.loadForUser(7));
    expect(saved?.seasons, {'may'});
    expect(saved?.zones, {'TZ0'});
    expect(saved?.years, {DateTime.now().year - 1});
    expect(saved?.sort, 'random');

    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
  });
}
