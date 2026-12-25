import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/app_tour.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/icons.dart';
import '../widgets/subject_art.dart';
import '../widgets/topic_map.dart';
import '../widgets/web_ui.dart';
import 'practice_session.dart';
import 'question_card.dart';

class BankFilters {
  String subject = '';
  Set<String> topics = {};
  String level = '';
  String paper = '';
  String difficulty = '';
  String status = '';
  String tz = '';
  int? yearMin;
  int? yearMax;
  int? marksMin;
  int? marksMax;
  bool bookmarked = false;
  String search = '';
  String sort = 'year_desc';
  bool myOnly = true;

  int get count =>
      (subject.isNotEmpty ? 1 : 0) +
      (topics.isNotEmpty ? 1 : 0) +
      (level.isNotEmpty ? 1 : 0) +
      filterValues(paper).length +
      filterValues(difficulty).length +
      statusValues.length +
      (tz.isNotEmpty ? 1 : 0) +
      (yearMin != null || yearMax != null ? 1 : 0) +
      (marksMin != null || marksMax != null ? 1 : 0) +
      (saved ? 1 : 0);

  List<String> get statusValues => filterValues(status).where((v) => v != 'bookmarked').toList();
  bool get saved => bookmarked || filterValues(status).contains('bookmarked');

  /// One chip of the status row: '' is All; Saved is its own switch.
  void toggleStatus(String v) {
    if (v == 'bookmarked') {
      final on = !saved;
      status = statusValues.join(',');
      bookmarked = on;
    } else if (v.isEmpty) {
      status = '';
      bookmarked = false;
    } else {
      status = pickToggled('status', status, v);
    }
  }

  void reset() {
    subject = '';
    topics = {};
    level = '';
    paper = '';
    difficulty = '';
    status = '';
    tz = '';
    yearMin = null;
    yearMax = null;
    marksMin = null;
    marksMax = null;
    bookmarked = false;
    search = '';
    sort = 'year_desc';
    myOnly = true;
  }

  Map<String, String> query(int page, int pageSize, bool hasMySubjects, {String myLevel = ''}) {
    final q = <String, String>{};
    if (subject.isNotEmpty) q['subject'] = subject;
    if (myOnly && hasMySubjects && subject.isEmpty) q['my_subjects_only'] = 'true';
    if (topics.length > 1) q['topics'] = topics.join('||');
    if (topics.length == 1) q['topic'] = topics.first;
    final lvl = level.isEmpty && myOnly && subject.isNotEmpty ? myLevel : level;
    if (lvl.isNotEmpty) q['level'] = lvl;
    if (paper.isNotEmpty) q['paper'] = paper;
    if (difficulty.isNotEmpty) q['difficulty'] = difficulty;
    if (statusValues.isNotEmpty) q['status'] = statusValues.join(',');
    if (tz.isNotEmpty) q['tz'] = tz;
    if (yearMin != null) q['year_min'] = '$yearMin';
    if (yearMax != null) q['year_max'] = '$yearMax';
    if (marksMin != null) q['marks_min'] = '$marksMin';
    if (marksMax != null) q['marks_max'] = '$marksMax';
    if (saved) q['bookmarked'] = 'true';
    if (search.isNotEmpty) q['search'] = search;
    q['sort'] = sort;
    q['page'] = '$page';
    q['page_size'] = '$pageSize';
    q['include_facets'] = '1';
    return q;
  }
}

/// The bank's filter lists in one shape. The server keeps the topics of a subject under `subject_groups` and sends papers as
/// [name, count]; lists kept on the phone by an older version have a map of subjects and topics under another name.
Map<String, dynamic> readFacets(dynamic raw) {
  final f = Map<String, dynamic>.from(asMap(raw));
  Map<String, dynamic> named(dynamic e) => switch (e) {
        Map() => {...asMap(e), 'name': asStr(e['name'] ?? e['topic'])},
        List() => {'name': e.isEmpty ? '' : asStr(e.first), 'count': e.length > 1 ? asInt(e[1]) : 0},
        _ => {'name': asStr(e)},
      };
  final topicsOf = {
    for (final g in asList(f['subject_groups']))
      for (final sj in asList(asMap(g)['subjects']).map(asMap)) asStr(sj['name']): asList(sj['topics']),
  };
  final subjects = f['subjects'] is Map
      ? [for (final e in (f['subjects'] as Map).entries) {'name': '${e.key}', 'count': asInt(e.value)}]
      : asList(f['subjects']).map(named).toList();
  f['subjects'] = [
    for (final sj in subjects) {...sj, if (asList(sj['topics']).isEmpty) 'topics': topicsOf[sj['name']] ?? const []},
  ];
  f['topics'] = asList(f['topics']).map(named).toList();
  f['papers'] = asList(f['papers']).map(named).toList();
  return f;
}

class QuestionsScreen extends StatefulWidget {
  const QuestionsScreen({super.key});
  @override
  State<QuestionsScreen> createState() => _QuestionsScreenState();
}

class _QuestionsScreenState extends State<QuestionsScreen> {
  final f = BankFilters();
  final Map<int, PassState> _passes = {}; // answers given in this list, so scrolling away and back does not forget them
  int page = 1;
  int totalPages = 1;
  int total = 0;
  final int pageSize = 15;
  List<Question> questions = [];
  Map<String, dynamic> facets = {};
  bool loading = false;
  bool loadingMore = false;
  bool servingOfflineVault = false;
  String? error;
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _searchTimer;
  Timer? _warmTimer;
  int _warmRetries = 0;
  int _loadGen = 0;
  bool _started = false;
  bool _showBottomBar = true;
  final _searchFocus = FocusNode();
  int _seenSearch = -1;

  /// The website's subject directory is the landing view; "Browse all" shows the plain list.
  bool _browseAll = false;
  Map<String, double> _topicMastery = {};
  Map<String, double> _subjectMastery = {};
  final Map<String, int> _topicTried = {};
  int _mistakes = 0;

  // Start a set, on the front page.
  String _setKind = 'unseen';
  int get _setMinutes => context.read<AppState>().timedMinutes;
  bool _startingSet = false;
  List<Question> _missed = [];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) _loadNextPage();
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    _searchTimer?.cancel();
    _warmTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadMastery() async {
    final s = context.read<AppState>();
    Map<String, dynamic> a = asMap(await s.store.readJson('analytics_my'));
    final h = asMap(await s.store.readJson('home'));
    if (a.isEmpty) {
      try {
        a = asMap(await s.api.get('/api/analytics', query: {'my_subjects_only': 'true'}));
      } catch (_) {}
    }
    final tm = <String, double>{};
    for (final r in asList(a['analytics']).map(asMap)) {
      final t = asStr(r['topic']);
      final m = asDoubleOrNull(r['mastery_pct']);
      if (t.isNotEmpty && m != null && asInt(r['attempted'], 1) > 0) tm[t] = m;
    }
    final sm = <String, double>{};
    // Fallback: the average of the subject's practised topics.
    final bySubj = <String, List<double>>{};
    for (final r in asList(a['analytics']).map(asMap)) {
      final subj = canonicalSubjectName(asStr(r['subject_name'], asStr(r['subject']))).toLowerCase();
      final m = asDoubleOrNull(r['mastery_pct']);
      if (subj.isNotEmpty && m != null && asInt(r['attempted'], 1) > 0) bySubj.putIfAbsent(subj, () => []).add(m);
    }
    bySubj.forEach((k, v) => sm[k] = v.reduce((x, y) => x + y) / v.length);
    for (final card in asList(h['subject_cards']).map(asMap)) {
      final subj = canonicalSubjectName(asStr(card['subject'], asStr(card['subject_name'])));
      final m = asDoubleOrNull(card['mastery_pct']);
      if (subj.isNotEmpty && m != null && asInt(card['attempted']) > 0) sm[subj.toLowerCase()] = m;
    }
    final tried = <String, int>{};
    for (final r in asList(a['analytics']).map(asMap)) {
      tried[asStr(r['topic'])] = asInt(r['attempted']);
    }
    final st = asMap(asMap(a['facets'])['statuses']);
    if (mounted) {
      setState(() {
        _topicMastery = tm;
        _subjectMastery = sm;
        _topicTried
          ..clear()
          ..addAll(tried);
        _mistakes = st.isNotEmpty ? asInt(st['wrong']) + asInt(st['partial']) : asInt(asMap(h['totals'])['mistakes']);
      });
    }
  }

  /// The last few questions marked Partly or Missed, for the bottom of the front page.
  Future<void> _loadMissed() async {
    final s = context.read<AppState>();
    final hasMine = (s.user?.subjects ?? []).isNotEmpty;
    try {
      final r = asMap(await s.api.get('/api/bank', query: {
        'status': 'mistakes',
        'sort': 'weakest',
        'page': '1',
        'page_size': '5',
        if (hasMine) 'my_subjects_only': 'true',
      }));
      final list = asList(r['questions']).map((e) => Question(asMap(e))).take(5).toList();
      if (mounted) setState(() => _missed = list);
    } catch (_) {
      // Extra on this page; it stays empty offline.
    }
  }

  /// Up to ten questions, straight into the viewer.
  Future<void> _startSet(String status, {String subject = ''}) async {
    if (_startingSet) return;
    final s = context.read<AppState>();
    final mine = s.user?.subjects ?? const <SubjectPref>[];
    final sort = status == 'mistakes' ? 'weakest' : 'year_desc';
    setState(() => _startingSet = true);
    var set = <Question>[];
    try {
      final r = asMap(await s.api.get('/api/bank', query: {
        'status': status,
        'sort': sort,
        'page': '1',
        'page_size': '10',
        if (subject.isNotEmpty) 'subject': subject else if (f.myOnly && mine.isNotEmpty) 'my_subjects_only': 'true',
        if (levelTaken(mine, subject).isNotEmpty) 'level': levelTaken(mine, subject),
      }));
      set = asList(r['questions']).map((e) => Question(asMap(e))).take(10).toList();
    } on ApiException catch (e) {
      final local = await s.store.queryOfflineBank(
        subject: subject,
        status: status,
        sort: sort,
        page: 1,
        pageSize: 10,
        mySubjects: subject.isNotEmpty || f.myOnly ? mine : const [],
      );
      set = asList(local['questions']).map((e) => Question(asMap(e))).toList();
      if (set.isEmpty && mounted) toast(context, e.message);
      if (set.isEmpty) {
        if (mounted) setState(() => _startingSet = false);
        return;
      }
    }
    if (!mounted) return;
    setState(() => _startingSet = false);
    if (set.isEmpty) {
      if (subject.isNotEmpty) {
        _show(subject: subject);
      } else {
        toast(context, status == 'unseen' ? 'You\'ve tried every question here' : 'Nothing to redo');
      }
      return;
    }
    final title = status == 'mistakes' ? 'Redo mistakes' : (subject.isEmpty ? 'Unseen set' : shortSubject(subject));
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PracticeSession(title: title, questions: set)));
    if (!mounted) return;
    _loadMastery();
    _loadMissed();
  }

  /// The list for a subject, or for some of its topics.
  Future<void> _show({String subject = '', List<String> topics = const [], String sort = ''}) {
    _search.clear();
    final mine = f.myOnly;
    f.reset();
    f
      ..myOnly = mine
      ..subject = subject
      ..topics = topics.toSet();
    if (sort.isNotEmpty) f.sort = sort;
    setState(() => _browseAll = subject.isEmpty);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    return _load();
  }

  /// Back to the front page: subjects, sets and what you missed.
  void _home() {
    _search.clear();
    final mine = f.myOnly;
    f.reset();
    f.myOnly = mine;
    setState(() => _browseAll = false);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _load();
  }

  /// The student's subjects as far as the level filter goes: "All IB" knows no own level.
  Iterable<SubjectPref> get _levelSubjects => f.myOnly ? context.read<AppState>().user?.subjects ?? const <SubjectPref>[] : const <SubjectPref>[];

  Future<void> _load() async {
    _passes.clear();
    f.level = levelIn(_levelSubjects, f.subject, f.level);
    final myGen = ++_loadGen;
    _warmTimer?.cancel();
    final s = context.read<AppState>();
    final hasMine = (s.user?.subjects ?? []).isNotEmpty;
    final query = f.query(1, pageSize, hasMine, myLevel: _levelFor(s, f.subject));
    final cacheKey = 'bank:${query.entries.map((e) => '${e.key}=${e.value}').join('&')}';

    // Seed from user-scoped SWR cache when empty so Question Bank works offline.
    if (questions.isEmpty) {
      final cached = await s.store.readJson(cacheKey);
      if (cached is Map && mounted) {
        final r = asMap(cached);
        final qs = asList(r['questions']).map((e) => Question(asMap(e))).toList();
        if (qs.isNotEmpty) {
          setState(() {
            questions = qs;
            total = asInt(r['total_matching'], asInt(r['total'], qs.length));
            totalPages = asInt(r['total_pages'], 1).clamp(1, 100000).toInt();
            if (r['facets'] != null) facets = readFacets(r['facets']);
          });
        }
      }
    }

    if (!mounted) return;
    setState(() {
      loading = true;
      loadingMore = false; // a next page of the previous list may still be on its way; its answer is not used
      error = null;
      page = 1;
    });
    try {
      final r = asMap(await s.api.get('/api/bank', query: query));
      if (!mounted || myGen != _loadGen) return;
      final loadedQs = asList(r['questions']).map((e) => Question(asMap(e))).toList();
      final totalMatch = asInt(r['total_matching'], asInt(r['total'], loadedQs.length));
      final rFacets = r['facets'] != null ? readFacets(r['facets']) : null;
      final totalGlobal = asInt(rFacets?['total_global_questions'], asInt(rFacets?['total_questions'], totalMatch));
      final warmingUp = asBool(r['warming_up']) || (totalGlobal == 0 && f.search.isEmpty && f.count == 0 && !f.myOnly);

      if (warmingUp && loadedQs.isEmpty && _warmRetries < 8) {
        _warmRetries++;
        _warmTimer?.cancel();
        _warmTimer = Timer(const Duration(milliseconds: 3200), () {
          if (mounted && myGen == _loadGen) _load();
        });
        setState(() {
          // Preserve previously cached questions if we have them; otherwise show gentle warming message
          if (questions.isEmpty) {
            error = 'Syncing question bank from cloud… retrying automatically';
          }
          loading = false;
        });
        return;
      }

      _warmRetries = 0;
      _warmTimer?.cancel();
      if (!asBool(r['warming_up']) && (totalGlobal > 0 || loadedQs.isNotEmpty)) {
        unawaited(s.store.writeJson(cacheKey, r));
      }
      final prevIds = questions.map((q) => q.id).join(',');
      final nextIds = loadedQs.map((q) => q.id).join(',');
      final sameList = prevIds.isNotEmpty && prevIds == nextIds;
      final keepScroll = sameList && ((_scroll.hasClients && _scroll.offset > 24) || _drawingCards.isNotEmpty);
      setState(() {
        if (!sameList) _drawingCards.clear();
        questions = loadedQs;
        total = totalMatch;
        totalPages = asInt(r['total_pages'], 1).clamp(1, 100000).toInt();
        if (rFacets != null) facets = rFacets;
        servingOfflineVault = false;
        error = null;
        loading = false;
      });
      if (_scroll.hasClients && !keepScroll) _scroll.jumpTo(0);
    } on ApiException catch (e) {
      if (!mounted || myGen != _loadGen) return;
      if (e.offline || e.status == 502 || e.status == 503 || e.status == 504) {
        final local = await s.store.queryOfflineBank(
          subject: f.subject,
          topics: f.topics.toList(),
          level: f.level,
          paper: f.paper,
          difficulty: f.difficulty,
          status: f.status,
          yearMin: f.yearMin,
          yearMax: f.yearMax,
          marksMin: f.marksMin,
          marksMax: f.marksMax,
          tz: f.tz,
          bookmarked: f.bookmarked,
          search: f.search,
          sort: f.sort,
          page: 1,
          pageSize: pageSize,
          mySubjects: f.myOnly ? (s.user?.subjects ?? const []) : const [],
        );
        final localQs = asList(local['questions']).map((x) => Question(asMap(x))).toList();
        final hasVault = (await s.store.readVaultMeta()).hasData;
        if (!mounted || myGen != _loadGen) return;
        setState(() {
          if (localQs.isNotEmpty || hasVault) {
            questions = localQs;
            total = asInt(local['total_matching'], localQs.length);
            totalPages = asInt(local['total_pages'], 1).clamp(1, 100000).toInt();
            if (local['facets'] != null) facets = readFacets(local['facets']);
            servingOfflineVault = true;
            error = null;
          } else if (questions.isEmpty) {
            error = '${e.message}. Use Offline downloads in Settings to browse offline.';
          }
          loading = false;
        });
        if (localQs.isEmpty && !hasVault && questions.isNotEmpty) toast(context, '${e.message}. The list is from before.');
        return;
      }
      setState(() {
        if (questions.isEmpty) error = e.message;
        loading = false;
      });
      if (questions.isNotEmpty) toast(context, '${e.message}. The list is from before.');
    }
  }

  Set<int> get _shownIds => {for (final q in questions) q.id};

  List<Question> _notShown(dynamic page) {
    final shown = _shownIds;
    return asList(page).map((e) => Question(asMap(e))).where((q) => shown.add(q.id)).toList();
  }

  Future<Map<String, dynamic>> _offlinePage(AppState s, int page, int pageSize, {Set<int> seen = const {}}) => s.store.queryOfflineBank(
        subject: f.subject,
        topics: f.topics.toList(),
        level: f.level,
        paper: f.paper,
        difficulty: f.difficulty,
        status: f.status,
        yearMin: f.yearMin,
        yearMax: f.yearMax,
        marksMin: f.marksMin,
        marksMax: f.marksMax,
        tz: f.tz,
        bookmarked: f.bookmarked,
        search: f.search,
        sort: f.sort,
        page: page,
        pageSize: pageSize,
        mySubjects: f.myOnly ? (s.user?.subjects ?? const []) : const [],
        seen: seen,
      );

  /// Appends the next page; also used by the one-at-a-time view.
  Future<List<Question>> _loadNextPage() async {
    if (loadingMore || loading || page >= totalPages) return const [];
    final myGen = _loadGen;
    final s = context.read<AppState>();
    setState(() => loadingMore = true);
    try {
      if (servingOfflineVault) {
        final local = await _offlinePage(s, page + 1, pageSize, seen: _shownIds);
        final more = _notShown(local['questions']);
        if (mounted && myGen == _loadGen) {
          setState(() {
            page++;
            questions.addAll(more);
            loadingMore = false;
          });
        }
        return more;
      }
      final hasMine = (s.user?.subjects ?? []).isNotEmpty;
      final r = asMap(await s.api.get('/api/bank', query: {
        ...f.query(page + 1, pageSize, hasMine, myLevel: _levelFor(s, f.subject)),
        // A question marked or unsaved meanwhile has left the list, and the next page would start too far on
        if (f.statusValues.isNotEmpty || f.saved) 'seen': _shownIds.join(','),
      }));
      final more = _notShown(r['questions']);
      if (mounted && myGen == _loadGen) {
        setState(() {
          page++;
          questions.addAll(more);
          loadingMore = false;
        });
      }
      return more;
    } catch (_) {
      if (mounted && myGen == _loadGen) setState(() => loadingMore = false);
      return const [];
    }
  }

  Future<void> _applyRequest(BankRequest r) {
    _search.clear();
    _browseAll = false;
    f
      ..subject = r.subject
      ..topics = r.topic.isNotEmpty ? {r.topic} : {}
      ..status = r.status
      ..level = ''
      ..paper = r.paper
      ..difficulty = ''
      ..tz = ''
      ..yearMin = null
      ..yearMax = null
      ..marksMin = null
      ..marksMax = null
      ..search = ''
      ..bookmarked = false;
    if (r.sort.isNotEmpty) f.sort = r.sort;
    return _load();
  }

  /// Up to 100 questions of the current list, for a timed paper: the page on the screen holds only 15.
  Future<List<Question>> _timedPool() async {
    if (questions.length >= total) return List.of(questions);
    final s = context.read<AppState>();
    final shown = List.of(questions);
    try {
      dynamic r;
      if (servingOfflineVault) {
        r = await _offlinePage(s, 1, 100);
      } else {
        r = asMap(await s.api.get('/api/bank', query: {
          ...f.query(1, 100, (s.user?.subjects ?? []).isNotEmpty, myLevel: _levelFor(s, f.subject)),
          'include_facets': '0',
        }));
      }
      final got = asList(asMap(r)['questions']).map((e) => Question(asMap(e))).toList();
      return got.length > shown.length ? got : shown;
    } catch (_) {
      return shown; // no connection: what is here
    }
  }

  List<Question> _pickTimedQuestions(int minutes, List<Question> from) {
    final budget = (minutes / 1.2).floor();
    final pick = <Question>[];
    var marks = 0;
    for (final q in from) {
      final m = q.marks < 1 ? 1 : q.marks;
      if (marks + m > budget && pick.isNotEmpty) continue;
      pick.add(q);
      marks += m;
      if (marks >= budget) break;
    }
    return pick;
  }

  /// Timed practice like the website: questions from the current list that fit
  /// the time at exam pace (about 1.2 minutes a mark).
  void _startTimed(int minutes, List<Question> from) {
    final pick = _pickTimedQuestions(minutes, from);
    if (pick.isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PracticeSession(title: '$minutes-minute paper', questions: pick, timedMinutes: minutes),
    ));
  }

  void _openTimedSheet() {
    if (questions.isEmpty) return;
    final c = PPColors.of(context);
    final scope = f.subject.isNotEmpty ? shortSubject(f.subject) : (f.myOnly ? 'My subjects' : 'All IB');
    final pool = _timedPool();
    showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: PPMotion.sheetStyle(context),
      backgroundColor: c.paper,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) {
        final cc = PPColors.of(ctx);
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(child: Container(width: 36, height: 4, decoration: BoxDecoration(color: cc.line2, borderRadius: BorderRadius.circular(2)))),
              const SizedBox(height: 14),
              Row(children: [
                PPIcon('timer', size: 18, color: cc.accent),
                const SizedBox(width: 8),
                Expanded(child: Text('Timed paper', style: PPType.display(ctx, size: 20, weight: FontWeight.w600))),
              ]),
              const SizedBox(height: 4),
              Text('$scope · exam pace (~1.2 min / mark)', style: PPType.body(ctx, size: 13, color: cc.muted)),
              const SizedBox(height: 14),
              FutureBuilder<List<Question>>(future: pool, builder: (_, got) => StatefulBuilder(builder: (_, setSt) {
                final m = _setMinutes;
                final from = got.data;
                final pick = _pickTimedQuestions(m, from ?? questions);
                final totalM = pick.fold<int>(0, (sum, q) => sum + (q.marks < 1 ? 1 : q.marks));
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  MinutesSlider(value: m, onChanged: (v) => setSt(() => context.read<AppState>().setTimedMinutes(v))),
                  Text(
                      from == null
                          ? 'Choosing questions…'
                          : '${pick.length} question${pick.length == 1 ? '' : 's'} · ${pick.every((q) => q.marksVerified) ? '' : 'about '}$totalM mark${totalM == 1 ? '' : 's'}',
                      style: PPType.body(ctx, size: 13, color: cc.muted)),
                  const SizedBox(height: 12),
                  PPButton('Start', kind: BtnKind.primary, expand: true, height: 52, onPressed: from == null ? null : () {
                    Navigator.pop(ctx);
                    _startTimed(m, from);
                  }),
                ]);
              })),
            ]),
          ),
        );
      },
    ).then((_) {
      if (mounted) setState(() {}); // the card on the front page shows the same minutes
    });
  }

  void _openPager(int index) {
    if (questions.isEmpty) return;
    final title = f.topics.length == 1
        ? f.topics.first
        : (f.subject.isNotEmpty ? shortSubject(f.subject) : 'Questions');
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PracticeSession(
        title: title,
        questions: List.of(questions),
        initialIndex: index,
        total: total,
        loadMore: _loadNextPage,
      ),
    ));
  }

  List<(String, VoidCallback)> _activeChips() {
    final out = <(String, VoidCallback)>[];
    void reload() => _load();
    if (_browseAll && f.count == 0 && f.search.isEmpty) {
      out.add(('All questions', () => setState(() => _browseAll = false)));
    }
    if (!f.myOnly && f.subject.isEmpty && !_browseAll) {
      out.add(('All IB', () {
        f.myOnly = true;
        reload();
      }));
    }
    if (f.subject.isNotEmpty) {
      out.add((shortSubject(f.subject), () {
        f.subject = '';
        f.topics = {};
        reload();
      }));
    }
    for (final t in f.topics) {
      out.add((t, () {
        f.topics.remove(t);
        reload();
      }));
    }
    if (f.level.isNotEmpty) {
      out.add((f.level == 'ALL' ? 'HL and SL' : f.level, () {
        f.level = '';
        reload();
      }));
    }
    for (final v in filterValues(f.paper)) {
      out.add((v, () {
        f.paper = pickToggled('paper', f.paper, v);
        reload();
      }));
    }
    for (final v in filterValues(f.difficulty)) {
      out.add((capitalize(v), () {
        f.difficulty = pickToggled('difficulty', f.difficulty, v);
        reload();
      }));
    }
    const names = {'unseen': 'Unseen', 'mistakes': 'Mistakes', 'correct': 'Mastered'};
    for (final v in f.statusValues) {
      out.add((names[v] ?? v, () {
        f.toggleStatus(v);
        reload();
      }));
    }
    if (f.saved) {
      out.add(('Saved', () {
        f.toggleStatus('bookmarked');
        reload();
      }));
    }
    if (f.tz.isNotEmpty) {
      out.add((f.tz, () {
        f.tz = '';
        reload();
      }));
    }
    if (f.yearMin != null || f.yearMax != null) {
      out.add((rangeWords(f.yearMin, f.yearMax), () {
        f.yearMax = null;
        f.yearMin = null;
        reload();
      }));
    }
    if (f.marksMin != null || f.marksMax != null) {
      final lbl = rangeWords(f.marksMin, f.marksMax, unit: 'mark');
      out.add((lbl, () {
        f.marksMin = null;
        f.marksMax = null;
        reload();
      }));
    }
    return out;
  }

  final Set<int> _drawingCards = {};

  void _onFeedDrawToggle(int qid, bool active) {
    final changed = active ? _drawingCards.add(qid) : _drawingCards.remove(qid);
    if (!changed || !mounted) return;
    if (WidgetsBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  void _scrollFeedBy(double dy) {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    _scroll.jumpTo((pos.pixels - dy).clamp(pos.minScrollExtent, pos.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final s = context.watch<AppState>();
    final nav = context.watch<NavController>();
    if (nav.index == 1 && nav.practiceTab == 0) {
      final req = nav.takeBank();
      if (req != null) {
        _started = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _applyRequest(req);
        });
      } else if (!_started) {
        _started = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _load();
          _loadMastery();
          _loadMissed();
        });
      }
    }
    // The search button in the tab bar: show the list and put the cursor in the box.
    if (_seenSearch == -1) {
      _seenSearch = nav.searchRequest;
    } else if (nav.searchRequest != _seenSearch && nav.index == 1 && nav.practiceTab == 0) {
      _seenSearch = nav.searchRequest;
      _browseAll = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_scroll.hasClients) _scroll.jumpTo(0);
        _searchFocus.requestFocus();
      });
    }
    final screenW = MediaQuery.of(context).size.width;
    final wide = screenW >= 700;
    final hp = wide ? 40.0 : 16.0;
    // Tablets: two columns of question cards, as on the website.
    final twoCol = screenW >= 1100 && s.bankView != 'feed';
    final listMax = twoCol ? 1120.0 : 840.0;
    final chips = _activeChips();
    final feed = s.bankView == 'feed';
    final dirSubjects = _dirSubjects(s);
    final atRoot = !_browseAll && f.count == 0 && f.search.isEmpty;
    final showDir = atRoot && (dirSubjects.isNotEmpty || (loading && questions.isEmpty));
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5);
    final barH = 56.0 + (textScale - 1.0) * 16.0;

    final searchSliver = SliverAppBar(
      floating: true,
      snap: true,
      pinned: false,
      automaticallyImplyLeading: false,
      backgroundColor: c.bg,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      toolbarHeight: barH,
      titleSpacing: 0,
      title: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: listMax),
          child: Padding(
            key: AppTourTargets.questionsFilter,
            padding: EdgeInsets.fromLTRB(hp, 8, hp, 4),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  focusNode: _searchFocus,
                  textInputAction: TextInputAction.search,
                  decoration: ppInput(context,
                      hint: 'Search questions',
                      prefix: Padding(
                        padding: const EdgeInsets.all(10),
                        child: PPIcon('search', size: 17, color: c.muted),
                      )).copyWith(
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: c.line)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: c.line)),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: c.ink, width: 1.4)),
                  ),
                  onChanged: (v) {
                    _searchTimer?.cancel();
                    _searchTimer = Timer(const Duration(milliseconds: 450), () {
                      f.search = v.trim();
                      _load();
                    });
                  },
                ),
              ),
              const SizedBox(width: 8),
              PPIconButton(
                'timer',
                tooltip: 'Practice: timed paper, mistake drill, unseen set',
                size: 44,
                onPressed: _openPracticeMenu,
              ),
              const SizedBox(width: 6),
              PPIconButton('filter',
                  tooltip: f.count > 0 ? 'Filters, ${f.count} on' : 'Filters',
                  size: 44,
                  onPressed: _openFilters,
                  badge: f.count > 0 ? CountBadge('${f.count}') : null),
              const SizedBox(width: 6),
              // The pack builder lives behind this button (it is no longer a tab), as on the website.
              PPIconButton('pack',
                  tooltip: s.packItems.isEmpty ? 'Pack builder' : 'Your pack, ${s.packItems.length} questions',
                  size: 44,
                  onPressed: () => context.read<NavController>().openPacks(step: s.packItems.isEmpty ? 1 : 2),
                  badge: s.packItems.isNotEmpty ? CountBadge('${s.packItems.length}') : (s.readyPdfs > 0 ? CountBadge('PDF') : null)),
            ]),
          ),
        ),
      ),
    );

    final statusSliver = SliverToBoxAdapter(
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: listMax),
          child: Padding(
            padding: EdgeInsets.fromLTRB(hp, 2, hp, 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                height: (chips.isEmpty ? 32.0 : 36.0) + (textScale - 1.0) * 18.0,
                child: Row(children: [
                  Expanded(
                    child: chips.isEmpty
                        ? Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '${f.myOnly ? 'My subjects' : 'All IB'} · ${loading ? 'Loading…' : '$total found'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: PPType.body(context, size: 12.5, color: c.muted),
                            ),
                          )
                        : ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: chips.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 6),
                            itemBuilder: (context, i) => Semantics(
                              button: true,
                              label: 'Remove filter ${chips[i].$1}',
                              excludeSemantics: true,
                              child: Material(
                                color: c.surface2,
                                shape: const StadiumBorder(),
                                child: InkWell(
                                  customBorder: const StadiumBorder(),
                                  onTap: chips[i].$2,
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(10, 0, 7, 0),
                                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                                      Text(chips[i].$1, style: PPType.body(context, size: 12.5, weight: FontWeight.w500, height: 1)),
                                      const SizedBox(width: 4),
                                      PPIcon('close', size: 13, color: c.ink),
                                    ]),
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                  if (chips.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Text(loading ? '…' : '$total', style: PPType.mono(context, size: 11.5, color: c.muted)),
                  ],
                  const SizedBox(width: 8),
                  Semantics(
                    button: true,
                    label: feed ? 'Switch to compact list' : 'Switch to scroll feed',
                    excludeSemantics: true,
                    child: Material(
                      color: c.surface2,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: c.line)),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => s.setBankView(feed ? 'list' : 'feed'),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            PPIcon(feed ? 'list' : 'bank', size: 13, color: c.ink),
                            const SizedBox(width: 4),
                            Text(feed ? 'Feed' : 'List', style: PPType.mono(context, size: 10.5, weight: FontWeight.w600, color: c.ink)),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ]),
              ),
              if (loading && questions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: LinearProgressIndicator(minHeight: 2, color: c.accent, backgroundColor: Colors.transparent),
                ),
            ]),
          ),
        ),
      ),
    );

    Widget contentSliver;
    if (loading && questions.isEmpty) {
      contentSliver = const SliverFillRemaining(hasScrollBody: false, child: LoadingView(label: 'Loading questions'));
    } else if (error != null && questions.isEmpty) {
      contentSliver = SliverFillRemaining(
        hasScrollBody: false,
        child: MessageView(title: 'Couldn\'t load questions', body: error, actionLabel: 'Try again', onAction: _load),
      );
    } else if (questions.isEmpty) {
      contentSliver = SliverFillRemaining(
        hasScrollBody: false,
        child: PPEmptyState(
          title: 'No questions match',
          body: 'Try removing a filter or switching to All IB.',
          actionLabel: (f.count > 0 || f.search.isNotEmpty) ? 'Clear filters' : null,
          onAction: () {
            _search.clear();
            f
              ..topics = {}
              ..level = ''
              ..paper = ''
              ..difficulty = ''
              ..status = ''
              ..tz = ''
              ..yearMin = null
              ..yearMax = null
              ..marksMin = null
              ..marksMax = null
              ..search = ''
              ..bookmarked = false
              ..subject = '';
            _load();
          },
        ),
      );
    } else if (twoCol) {
      final rows = (questions.length + 1) ~/ 2;
      contentSliver = SliverPadding(
        padding: const EdgeInsets.fromLTRB(0, 4, 0, 18),
        sliver: SliverList.separated(
          itemCount: rows + 1,
          separatorBuilder: (_, __) => const SizedBox(height: 12),
          itemBuilder: (context, r) {
            if (r == rows) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Center(
                  child: loadingMore
                      ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent))
                      : Text(page >= totalPages ? 'That\'s all $total' : '', style: PPType.body(context, size: 12.5, color: c.muted)),
                ),
              );
            }
            final a = r * 2;
            final b = a + 1;
            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: listMax),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: hp),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: _row(context, c, s, a)),
                    const SizedBox(width: 12),
                    Expanded(child: b < questions.length ? _row(context, c, s, b) : const SizedBox.shrink()),
                  ]),
                ),
              ),
            );
          },
        ),
      );
    } else {
      contentSliver = SliverPadding(
        padding: EdgeInsets.fromLTRB(hp, 4, hp, 18),
        sliver: SliverList.separated(
          itemCount: questions.length + 1,
          separatorBuilder: (_, __) => SizedBox(height: feed ? 24 : 10),
          itemBuilder: (context, i) {
            if (i == questions.length) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Center(
                  child: loadingMore
                      ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent))
                      : Text(page >= totalPages ? 'That\'s all $total' : '', style: PPType.body(context, size: 12.5, color: c.muted)),
                ),
              );
            }
            final qItem = questions[i];
            final child = feed
                ? QuestionCard(
                    key: ValueKey('feed${qItem.id}'),
                    q: qItem,
                    pass: _passes.putIfAbsent(qItem.id, PassState.new),
                    onDrawingActiveChanged: (active) => _onFeedDrawToggle(qItem.id, active),
                    onParentTwoFingerScroll: _scrollFeedBy,
                  )
                : _row(context, c, s, i);
            return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: child));
          },
        ),
      );
    }

    // The front page has its own Start buttons.
    final barVisible = !showDir && (_showBottomBar || questions.isEmpty);

    final body = Column(children: [
      Expanded(
        child: NotificationListener<UserScrollNotification>(
          onNotification: (n) {
            if (n.metrics.axis != Axis.vertical) return false;
            if (n.direction == ScrollDirection.reverse && n.metrics.pixels > 48 && _showBottomBar) {
              setState(() => _showBottomBar = false);
            } else if ((n.direction == ScrollDirection.forward || n.metrics.pixels <= 32) && !_showBottomBar) {
              setState(() => _showBottomBar = true);
            }
            return false;
          },
          child: RefreshIndicator(
            color: c.accent,
            onRefresh: _load,
            child: CustomScrollView(
              controller: _scroll,
              physics: _drawingCards.isNotEmpty ? const NeverScrollableScrollPhysics() : const AlwaysScrollableScrollPhysics(),
              // Keep nearby cards built so scrolling back up doesn't rebuild (and resize) them.
              scrollCacheExtent: ScrollCacheExtent.pixels(feed ? 2400 : 800),
              slivers: [
                if (showDir)
                  SliverToBoxAdapter(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: screenW >= 900 ? 1120 : 760),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(hp, 12, hp, 24),
                          child: _frontPage(context, c, s, nav, dirSubjects, screenW >= 900),
                        ),
                      ),
                    ),
                  )
                else ...[
                  SliverToBoxAdapter(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: listMax),
                        child: Padding(padding: EdgeInsets.fromLTRB(hp, 12, hp, 2), child: _bankHeader(context, c, s)),
                      ),
                    ),
                  ),
                  searchSliver,
                  statusSliver,
                  contentSliver,
                ],
                // Room to scroll the last item clear of the floating tab bar when the start bar is hidden.
                SliverToBoxAdapter(child: SizedBox(height: barVisible ? 0 : MediaQuery.paddingOf(context).bottom)),
              ],
            ),
          ),
        ),
      ),
      if (reduce)
        if (barVisible)
          ActionBar(children: [
            _packButton(context, c, s, nav),
            const SizedBox(width: 10),
            Expanded(
              child: PPButton('Start one at a time',
                  kind: BtnKind.primary, trailingIcon: 'arrow-right', expand: true, height: 38, onPressed: questions.isEmpty ? null : () => _openPager(0)),
            ),
          ])
        else
          const SizedBox.shrink()
      else
        AnimatedSize(
          duration: PPMotion.of(context, PPMotion.medium),
          curve: PPMotion.easeOut,
          alignment: Alignment.bottomCenter,
          child: barVisible
              ? ActionBar(children: [
                  _packButton(context, c, s, nav),
                  const SizedBox(width: 10),
                  Expanded(
                    child: PPButton('Start one at a time',
                        kind: BtnKind.primary, trailingIcon: 'arrow-right', expand: true, height: 38, onPressed: questions.isEmpty ? null : () => _openPager(0)),
                  ),
                ])
              : const SizedBox.shrink(),
        ),
    ]);
    // Back from a list goes to the front page before it leaves the app.
    return PopScope(
      canPop: atRoot || nav.index != 1 || nav.practiceTab != 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _home();
      },
      child: body,
    );
  }

  /// My subjects for the directory, from the bank's facets: name, count and topics.
  List<({String name, int count, List<(String, int)> topics})> _dirSubjects(AppState s) {
    final mine = (s.user?.subjects ?? []).map((e) => canonicalSubjectName(e.subject).toLowerCase()).toSet();
    final byName = <String, ({String name, int count, List<(String, int)> topics})>{};
    final looseTopics = asList(facets['topics']).map(asMap).toList();
    for (final sj in asList(facets['subjects']).map(asMap)) {
      final raw = asStr(sj['name']);
      final canon = canonicalSubjectName(raw);
      if (canon.isEmpty) continue;
      if (f.myOnly && mine.isNotEmpty && !mine.contains(canon.toLowerCase())) continue;
      final topics = <(String, int)>[];
      for (final t in asList(sj['topics']).map(asMap)) {
        if (asStr(t['name']).isNotEmpty) topics.add((asStr(t['name']), asInt(t['count'])));
      }
      if (topics.isEmpty) {
        for (final t in looseTopics) {
          final ts = asStr(t['subject']);
          if (ts.isNotEmpty && canonicalSubjectName(ts).toLowerCase() == canon.toLowerCase() && asStr(t['name']).isNotEmpty) {
            topics.add((asStr(t['name']), asInt(t['count'])));
          }
        }
      }
      final prev = byName[canon.toLowerCase()];
      byName[canon.toLowerCase()] = (
        name: prev?.name ?? raw,
        count: (prev?.count ?? 0) + asInt(sj['count']),
        topics: [...?prev?.topics, ...topics],
      );
    }
    for (final e in byName.values) {
      e.topics.sort((a, b) => a.$1.toLowerCase().compareTo(b.$1.toLowerCase()));
    }
    return byName.values.where((e) => e.count > 0).toList();
  }

  String _levelFor(AppState s, String subject) => levelTaken(s.user?.subjects ?? const <SubjectPref>[], subject);

  /// Back to the front page, then what this list is; on one subject its banner goes behind it.
  Widget _bankHeader(BuildContext context, PPColors c, AppState s) {
    final code = f.topics.length == 1 ? syllabusCode(f.topics.first) : '';
    final title = f.topics.length == 1
        ? [code, topicTitle(f.topics.first, code: code)].where((x) => x.isNotEmpty).join(' ')
        : (f.topics.length > 1
            ? '${f.topics.length} topics'
            : (f.subject.isNotEmpty
                ? shortSubject(f.subject)
                : (f.status == 'mistakes' ? 'Redo mistakes' : (f.status == 'unseen' ? 'Unseen questions' : (f.myOnly ? 'My subjects' : 'All IB questions')))));
    final level = f.subject.isEmpty ? '' : _levelFor(s, f.subject);
    final sub = [
      if (f.topics.isNotEmpty && f.subject.isNotEmpty) shortSubject(f.subject),
      loading && questions.isEmpty ? 'Loading…' : '$total question${total == 1 ? '' : 's'}',
    ].join(' · ');
    final text = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        if (f.subject.isNotEmpty) ...[SubjectIcon(f.subject, size: 22, color: c.ink), const SizedBox(width: 9)],
        Flexible(
          child: Semantics(
            header: true,
            child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.display(context, size: f.subject.isEmpty ? 28 : 22, weight: FontWeight.w600)),
          ),
        ),
        if (level.isNotEmpty) ...[const SizedBox(width: 8), LevelBadge(level)],
      ]),
      const SizedBox(height: 3),
      Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13.5, color: c.muted, height: 1.3)),
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      BackBar('Questions', onBack: _home),
      const SizedBox(height: 12),
      if (f.subject.isEmpty)
        text
      else
        Material(
          color: c.paper,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: c.line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SubjectBanner(subject: f.subject, height: 76),
            Padding(padding: const EdgeInsets.fromLTRB(18, 4, 18, 14), child: text),
          ]),
        ),
      const SizedBox(height: 4),
    ]);
  }

  static const _orders = [
    ('year_desc', 'Newest'),
    ('year_asc', 'Oldest'),
    ('weakest', 'Weakest first'),
    ('marks_desc', 'Most marks'),
    ('marks_asc', 'Fewest marks'),
    ('topic', 'Topic'),
    ('newest', 'Recently added'),
  ];

  /// The website's Questions page: search, filters and pack, a set to start, then a card for each subject.
  Widget _frontPage(BuildContext context, PPColors c, AppState s, NavController nav, List<({String name, int count, List<(String, int)> topics})> subs, bool grid) {
    final count = subs.fold<int>(0, (a, e) => a + e.count);
    final tried = subs.fold<int>(0, (a, e) => a + e.topics.fold<int>(0, (x, t) => x + (_topicTried[t.$1] ?? 0)));
    final marks = asInt(facets['total_marks']);
    final facts = ['$count questions', if (marks > 0) '$marks marks', tried > 0 ? '$tried tried' : 'No attempts yet'].join(' · ');
    final cards = [for (final e in subs) _subjectCard(context, c, s, e)];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const LargeTitle('Questions'),
      const SizedBox(height: 3),
      Text(facts, style: PPType.body(context, size: 13.5, color: c.muted, height: 1.35)),
      Align(alignment: Alignment.centerLeft, child: LinkText('Browse all questions →', onTap: () => _show())),
      const SizedBox(height: 6),
      if ((s.user?.subjects ?? []).isNotEmpty) ...[
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: WideSegmented<bool>(
              options: const [(true, 'My subjects'), (false, 'All IB')],
              value: f.myOnly,
              onChanged: (v) {
                if (v == f.myOnly) return;
                setState(() => f.myOnly = v);
                _load();
              },
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
      KeyedSubtree(
        key: AppTourTargets.questionsFilter,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SearchBox(
            controller: _search,
            hint: 'Search questions',
            onChanged: (v) {
              _searchTimer?.cancel();
              _searchTimer = Timer(const Duration(milliseconds: 600), () {
                f.search = v.trim();
                if (f.search.isEmpty) return;
                setState(() => _browseAll = true);
                _load();
                // The list has its own box: carry on typing there.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _searchFocus.requestFocus();
                });
              });
            },
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            PPButton('Filters', icon: 'filter', onPressed: _openFilters),
            Tooltip(
              message: 'Pack builder',
              child: PPButton(s.packItems.isEmpty ? 'Pack' : 'Pack · ${s.packItems.length}',
                  kind: BtnKind.primary, icon: 'pack', onPressed: () => nav.openPacks(step: s.packItems.isEmpty ? 1 : 2)),
            ),
            PopupMenuButton<String>(
              tooltip: 'Order',
              color: c.paper,
              surfaceTintColor: Colors.transparent,
              onSelected: (v) => _show(sort: v),
              itemBuilder: (_) => [
                for (final o in _orders) PopupMenuItem(value: o.$1, child: Text(o.$2, style: PPType.body(context, size: 15))),
              ],
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.line2)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(_orders.where((o) => o.$1 == f.sort).firstOrNull?.$2 ?? 'Newest', style: PPType.body(context, size: 15, weight: FontWeight.w500, height: 1.15)),
                  const SizedBox(width: 6),
                  PPIcon('chev-down', size: 15, color: c.ink),
                ]),
              ),
            ),
          ]),
        ]),
      ),
      const SizedBox(height: 16),
      _setCard(context, c, math.max(0, count - tried)),
      const SizedBox(height: 18),
      const MapLegend(),
      const SizedBox(height: 14),
      if (subs.isEmpty)
        const SizedBox(height: 160, child: LoadingView(label: 'Loading questions'))
      else if (grid)
        LayoutBuilder(builder: (context, bc) {
          final w = (bc.maxWidth - 16) / 2;
          return Wrap(spacing: 16, runSpacing: 16, children: [for (final card in cards) SizedBox(width: w, child: card)]);
        })
      else
        for (final card in cards) Padding(padding: const EdgeInsets.only(bottom: 16), child: card),
      SizedBox(height: grid ? 16 : 2),
      _missedCard(context, c),
    ]);
  }

  Widget _setCard(BuildContext context, PPColors c, int unseen) {
    final hint = _setKind == 'timed'
        ? 'Questions that fit $_setMinutes minutes'
        : (_setKind == 'mistakes'
            ? (_mistakes > 0 ? 'Up to 10 you missed or got partly, $_mistakes in all' : 'Nothing to redo. Questions you miss come back here')
            : (unseen > 0 ? 'Up to 10 you haven\'t tried, $unseen left' : 'Up to 10 you haven\'t tried'));
    final can = !(_setKind == 'mistakes' && _mistakes == 0);
    return PPCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text('Start a set', style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3))),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(12)),
          child: LayoutBuilder(builder: (context, box) {
            // All three without a picture when one of them has no room for it, so the words keep one size
            final pictures = box.maxWidth / 3 >= 40 + MediaQuery.textScalerOf(context).scale(14) * 4.6;
            return Row(children: [
            for (final (id, label) in const [('unseen', 'Unseen'), ('mistakes', 'Mistakes'), ('timed', 'Timed')])
              Expanded(
                child: Semantics(
                  button: true,
                  selected: _setKind == id,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _setKind = id),
                    child: AnimatedContainer(
                      duration: PPMotion.of(context, PPMotion.short),
                      curve: PPMotion.easeOut,
                      constraints: const BoxConstraints(minHeight: 44),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: _setKind == id ? c.paper : Colors.transparent, borderRadius: BorderRadius.circular(9)),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          if (pictures) ...[WebPicture('set_$id', width: 24, height: 22), const SizedBox(width: 6)],
                          Text(label,
                              style: PPType.body(context,
                                  size: 14, weight: _setKind == id ? FontWeight.w600 : FontWeight.w500, color: _setKind == id ? c.ink : c.muted, height: 1.2)),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ]);
          }),
        ),
        if (_setKind == 'timed') ...[
          const SizedBox(height: 10),
          MinutesSlider(value: _setMinutes, onChanged: (v) => setState(() => context.read<AppState>().setTimedMinutes(v))),
        ],
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: Text(hint, style: PPType.body(context, size: 14, color: c.muted, height: 1.4))),
          const SizedBox(width: 12),
          PPButton('Start',
              kind: BtnKind.primary,
              busy: _startingSet,
              onPressed: !can
                  ? null
                  : () async {
                      if (_setKind != 'timed') {
                        _startSet(_setKind);
                      } else if (questions.isEmpty) {
                        toast(context, 'Load some questions first.');
                      } else {
                        setState(() => _startingSet = true);
                        final from = await _timedPool();
                        if (!mounted) return;
                        setState(() => _startingSet = false);
                        _startTimed(_setMinutes, from);
                      }
                    }),
        ]),
      ]),
    );
  }

  Widget _missedCard(BuildContext context, PPColors c) {
    return PPCard(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text('Recently missed', style: PPType.display(context, size: 22, weight: FontWeight.w500))),
        if (_missed.isEmpty) ...[
          const SizedBox(height: 8),
          Text('Nothing to redo. Questions you mark Partly or Missed show up here.', style: PPType.body(context, size: 14, color: c.muted, height: 1.4)),
        ] else
          const SizedBox(height: 4),
        for (var i = 0; i < _missed.length; i++)
          InkWell(
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => PracticeSession(title: 'Recently missed', questions: List.of(_missed), initialIndex: i),
            )),
            child: Container(
              constraints: const BoxConstraints(minHeight: 58),
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(border: i == _missed.length - 1 ? null : Border(bottom: BorderSide(color: c.line))),
              child: Row(children: [
                SubjectThumb(_missed[i].subject, size: 38),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(_missed[i].topic, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, weight: FontWeight.w500, height: 1.3)),
                    Text([shortSubject(_missed[i].subject), _missed[i].paper, if (_missed[i].marks > 0) '${_missed[i].marks} marks'].where((x) => x.isNotEmpty).join(' · '),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13, color: c.muted, height: 1.3)),
                  ]),
                ),
                const SizedBox(width: 8),
                PPIcon('arrow-right', size: 17, color: c.ink2),
              ]),
            ),
          ),
      ]),
    );
  }

  /// The website's subject card: banner, name, one row per unit with a ten-part mastery bar, then Start and Browse.
  Widget _subjectCard(BuildContext context, PPColors c, AppState s, ({String name, int count, List<(String, int)> topics}) e) {
    final level = _levelFor(s, e.name);
    final ring = _subjectMastery[canonicalSubjectName(e.name).toLowerCase()];
    final name = shortSubject(e.name);
    final tried = e.topics.fold<int>(0, (a, t) => a + (_topicTried[t.$1] ?? 0));
    final units = <String, ({String label, int order, List<(String, int)> topics})>{};
    for (final t in e.topics) {
      final u = resolveTopicUnitByName(e.name, t.$1);
      units.putIfAbsent(u.key, () => (label: u.label, order: u.order, topics: [])).topics.add(t);
    }
    final rows = units.values.toList()..sort((a, b) => a.order != b.order ? a.order.compareTo(b.order) : a.label.compareTo(b.label));

    Widget unitRow(({String label, int order, List<(String, int)> topics}) u) {
      final (code, title) = splitUnit(u.label);
      var sum = 0.0, weight = 0;
      for (final t in u.topics) {
        final m = _topicMastery[t.$1];
        if (m == null) continue;
        final n = math.max(1, _topicTried[t.$1] ?? 1);
        sum += m * n;
        weight += n;
      }
      final pct = weight == 0 ? null : sum / weight;
      final n = u.topics.fold<int>(0, (a, t) => a + t.$2);
      return Semantics(
        button: true,
        label: '$code $title: ${masteryBandLabel(pct)}, $n questions',
        excludeSemantics: true,
        child: InkWell(
          onTap: () => _show(subject: e.name, topics: [for (final t in u.topics) t.$1]),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(vertical: 4),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
            child: Row(children: [
              SizedBox(width: 38, child: TopicCover(subject: e.name, title: title, code: code)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(code.isEmpty ? title : '$code · $title',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 14.5, weight: FontWeight.w500, height: 1.3)),
              ),
              const SizedBox(width: 10),
              ScaleTicks(pct, width: 70),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 26),
                child: Text('$n', textAlign: TextAlign.right, style: PPType.body(context, size: 13, weight: FontWeight.w500, color: c.muted, height: 1.2)),
              ),
            ]),
          ),
        ),
      );
    }

    return Material(
      color: c.paper,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: c.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SubjectBanner(subject: e.name, height: 98),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            InkWell(
              onTap: () => _show(subject: e.name),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(11)),
                    alignment: Alignment.center,
                    child: SubjectIcon(e.name, size: 21, color: c.ink),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Flexible(
                          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 17, weight: FontWeight.w600, height: 1.25)),
                        ),
                        if (level.isNotEmpty) ...[const SizedBox(width: 8), LevelBadge(level)],
                      ]),
                      const SizedBox(height: 2),
                      Text('${e.count} question${e.count == 1 ? '' : 's'}${tried > 0 ? ' · $tried tried' : ''}',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13.5, color: c.muted, height: 1.3)),
                    ]),
                  ),
                  if (ring != null) ...[const SizedBox(width: 8), PctRing(ring)],
                ]),
              ),
            ),
            for (final u in rows) unitRow(u),
            const SizedBox(height: 14),
            Wrap(spacing: 18, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              PPButton('Start $name', kind: BtnKind.primary, trailingIcon: 'arrow-right', onPressed: () => _startSet('unseen', subject: e.name)),
              LinkText('Browse all ${e.count}', onTap: () => _show(subject: e.name)),
            ]),
          ]),
        ),
      ]),
    );
  }

  /// Practice menu, like the website's: a timed paper, a mistake drill or an unseen set.
  void _openPracticeMenu() {
    final c = PPColors.of(context);
    void setStatus(String st) {
      setState(() => _browseAll = true);
      f
        ..status = st
        ..sort = st == 'mistakes' ? 'weakest' : f.sort;
      _load();
    }

    showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: PPMotion.sheetStyle(context),
      backgroundColor: Colors.transparent,
      elevation: 0,
      isScrollControlled: true,
      builder: (ctx) {
        final cc = PPColors.of(ctx);
        Widget row(String icon, Color ic, String title, String sub, VoidCallback onTap) => Material(
              color: cc.paper,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () {
                  Navigator.pop(ctx);
                  onTap();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(children: [
                    PPIcon(icon, size: 18, color: ic),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(title, style: PPType.body(ctx, size: 15, weight: FontWeight.w600)),
                        Text(sub, style: PPType.body(ctx, size: 12.5, color: cc.muted)),
                      ]),
                    ),
                    PPIcon('chev-right', size: 16, color: cc.muted),
                  ]),
                ),
              ),
            );
        return SafeArea(
          minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: PPGlass(
            solid: true,
            borderRadius: BorderRadius.circular(26),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(child: Container(width: 36, height: 4, decoration: BoxDecoration(color: cc.line2, borderRadius: BorderRadius.circular(2)))),
              const SizedBox(height: 10),
              Text('Practice', style: PPType.display(ctx, size: 20, weight: FontWeight.w700)),
              const SizedBox(height: 10),
              row('timer', cc.ink, 'Timed paper', '5 to 120 minutes at exam pace', () {
                if (questions.isEmpty) {
                  toast(context, 'Load some questions first.');
                } else {
                  _openTimedSheet();
                }
              }),
              const SizedBox(height: 8),
              row('close', c.bad, 'Mistake drill', 'Questions you got wrong or partly right', () => setStatus('mistakes')),
              const SizedBox(height: 8),
              row('star', c.accent, 'Unseen set', 'Questions you have not tried yet', () => setStatus('unseen')),
            ])),
          ),
        );
      },
    );
  }

  Widget _packButton(BuildContext context, PPColors c, AppState s, NavController nav) {
    final ready = s.readyPdfs > 0;
    return Semantics(
      button: true,
      label: 'Pack: ${s.packItems.length} questions${ready ? ', PDF ready' : ''}',
      excludeSemantics: true,
      child: Material(
        color: c.paper,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: c.line)),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => nav.openPacks(step: s.packItems.isEmpty ? 1 : 2),
          child: SizedBox(
            height: 38,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Stack(clipBehavior: Clip.none, children: [
                  PPIcon('pack', size: 22, color: c.ink),
                  if (ready)
                    Positioned(
                      top: -3,
                      right: -4,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle, border: Border.all(color: c.paper, width: 2)),
                      ),
                    ),
                ]),
                const SizedBox(width: 8),
                Text('${s.packItems.length}', style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, PPColors c, AppState s, int i) {
    final q = questions[i];
    final attempted = q.status.isNotEmpty || q.attempts > 0;
    final label = attempted ? 'Attempted' : 'New';
    final fg = attempted ? c.muted : c.sl;
    final bg = c.surface2;
    final snippet = _cleanLatexPreview(q.text);
    final inPack = s.inPack(q.id);
    return PPCard(
      radius: 16,
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 12),
      onTap: () => _openPager(i),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: MonoLabel([q.sourceLine, q.level].where((x) => x.isNotEmpty).join(' · '))),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
            child: Text(label, style: PPType.body(context, size: 12, weight: FontWeight.w600, color: fg, height: 1.2)),
          ),
          const SizedBox(width: 8),
        ]),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Text(snippet.isNotEmpty ? snippet : (q.shortTitle.isNotEmpty ? q.shortTitle : q.topic),
              maxLines: 3, overflow: TextOverflow.ellipsis, style: PPType.serif(context, size: 16).copyWith(height: 1.4)),
        ),
        const SizedBox(height: 4),
        Row(children: [
          if (q.difficulty.isNotEmpty) ...[
            Container(width: 6, height: 6, decoration: BoxDecoration(color: difficultyColor(context, q.difficulty), shape: BoxShape.circle)),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text([q.topic, capitalize(q.difficulty), if (q.marks > 0) '${q.marks} marks'].where((x) => x.isNotEmpty).join(' · '),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 12, color: c.muted)),
          ),
          IconButton(
            tooltip: inPack ? 'Remove from pack' : 'Add to pack',
            visualDensity: VisualDensity.compact,
            onPressed: () => s.togglePack(q),
            icon: PPIcon(inPack ? 'check' : 'plus', size: 18, color: inPack ? c.accent : c.muted),
          ),
        ]),
      ]),
    );
  }

  Future<void> _openFilters() async {
    final rawSubjects = asList(facets['subjects']).map(asMap).toList();
    final rawTopics = asList(facets['topics']).map(asMap).toList();
    final papers = asList(facets['papers']).map((e) => asStr(asMap(e)['name'])).where((e) => e.isNotEmpty).toList();
    final s = context.read<AppState>();
    final myCanon = (s.user?.subjects ?? []).map((e) => canonicalSubjectName(e.subject)).where((e) => e.isNotEmpty).toList();

    // Collapse duplicate subject variants (e.g. "IB Physics" + "IB Physics (First Assessment 2025)")
    // into one clean canonical subject, merging their topic counts so selecting a subject immediately
    // narrows the searchable topic sheet with zero extra network call!
    final subjTopicsByCanon = <String, Map<String, int>>{};
    final subjCountByCanon = <String, int>{};
    final allSubjNames = <String>[];
    for (final sj in rawSubjects) {
      final rawName = asStr(sj['name']);
      final canon = canonicalSubjectName(rawName);
      if (canon.isEmpty) continue;
      allSubjNames.add(canon);
      subjCountByCanon[canon] = (subjCountByCanon[canon] ?? 0) + asInt(sj['count']);
      final tMap = subjTopicsByCanon.putIfAbsent(canon, () => <String, int>{});
      for (final t in asList(sj['topics']).map(asMap)) {
        final tn = asStr(t['name']);
        if (tn.isNotEmpty) tMap[tn] = (tMap[tn] ?? 0) + asInt(t['count']);
      }
    }
    final dedupedSubjects = dedupeCanonicalSubjects(allSubjNames, preferred: myCanon);

    List<PPPickerOption> topicOptionsFor(String selectedSubj) {
      final canonSel = canonicalSubjectName(selectedSubj);
      if (canonSel.isNotEmpty && (subjTopicsByCanon[canonSel]?.isNotEmpty ?? false)) {
        final entries = subjTopicsByCanon[canonSel]!.entries.toList()
          ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
        return [
          for (final e in entries) PPPickerOption(id: e.key, label: e.key, count: e.value > 0 ? e.value : null),
        ];
      }
      final merged = <String, int>{};
      for (final t in rawTopics) {
        final tn = asStr(t['name']);
        if (tn.isNotEmpty) merged[tn] = (merged[tn] ?? 0) + asInt(t['count']);
      }
      final entries = merged.entries.toList()..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
      return [
        for (final e in entries) PPPickerOption(id: e.key, label: e.key, count: e.value > 0 ? e.value : null),
      ];
    }

    await PPSheet.show<bool>(
      context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        final c = PPColors.of(ctx);
        final view = ctx.watch<AppState>().bankView;
        Widget label(String t) => Padding(padding: const EdgeInsets.only(top: 18, bottom: 8), child: MonoLabel(t));
        final activeSubjCanon = canonicalSubjectName(f.subject);
        final inlineSubjs = dedupedSubjects.take(6).toList();
        if (activeSubjCanon.isNotEmpty && !inlineSubjs.contains(activeSubjCanon) && dedupedSubjects.contains(activeSubjCanon)) {
          inlineSubjs.add(activeSubjCanon);
        }
        final hasMoreSubjs = dedupedSubjects.length > inlineSubjs.length;
        final availTopicOpts = topicOptionsFor(activeSubjCanon);
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.85,
          maxChildSize: 0.95,
          builder: (ctx, scroll) => Column(children: [
            const SheetHandle(),
            Expanded(
              child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
                Row(children: [
                  Expanded(child: Text('Filters', style: PPType.display(ctx, size: 22, weight: FontWeight.w600))),
                  PPButton('Reset', kind: BtnKind.ghost, onPressed: () => setSt(() {
                        f
                          ..subject = ''
                          ..topics = {}
                          ..level = ''
                          ..paper = ''
                          ..difficulty = ''
                          ..status = ''
                          ..tz = ''
                          ..yearMin = null
                          ..yearMax = null
                          ..marksMin = null
                          ..marksMax = null
                          ..bookmarked = false
                          ..myOnly = true
                          ..sort = 'year_desc';
                      })),
                ]),
                label('Show'),
                WideSegmented<bool>(
                  options: const [(true, 'My subjects'), (false, 'All IB')],
                  value: f.myOnly,
                  onChanged: (v) => setSt(() {
                    f.myOnly = v;
                    f.subject = '';
                    f.topics = {};
                  }),
                ),
                label('View'),
                WideSegmented<String>(
                  options: const [('list', 'List'), ('feed', 'Scroll')],
                  value: view,
                  onChanged: (v) => s.setBankView(v),
                ),
                label('Status'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final st in const [('', 'All'), ('unseen', 'Unseen'), ('mistakes', 'Mistakes'), ('correct', 'Mastered'), ('bookmarked', 'Saved')])
                    PPChip(st.$2,
                        selected: switch (st.$1) { '' => f.statusValues.isEmpty && !f.saved, 'bookmarked' => f.saved, _ => f.statusValues.contains(st.$1) },
                        onTap: () => setSt(() => f.toggleStatus(st.$1))),
                ]),
                label('Subject'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  PPChip('Any', selected: activeSubjCanon.isEmpty, onTap: () => setSt(() {
                        f.subject = '';
                        f.topics = {};
                      })),
                  for (final sj in inlineSubjs)
                    PPChip(
                      shortSubject(sj),
                      icon: subjectIconKey(sj),
                      selected: activeSubjCanon == sj,
                      onTap: () => setSt(() {
                        f.subject = sj;
                        f.topics = {};
                      }),
                    ),
                  if (hasMoreSubjs)
                    PPChip('More…', onTap: () async {
                      final picked = await showSearchablePickerSheet(
                        context: ctx,
                        title: 'Subject',
                        searchHint: 'Search subjects…',
                        multiSelect: false,
                        allOptionLabel: 'Any subject',
                        initialSelected: activeSubjCanon.isEmpty ? {} : {activeSubjCanon},
                        options: [
                          for (final sj in dedupedSubjects)
                            PPPickerOption(
                              id: sj,
                              label: shortSubject(sj),
                              icon: subjectIconKey(sj),
                              count: (subjCountByCanon[sj] ?? 0) > 0 ? subjCountByCanon[sj] : null,
                            ),
                        ],
                      );
                      if (picked != null && ctx.mounted) {
                        setSt(() {
                          f.subject = picked.isEmpty ? '' : picked.first;
                          f.topics = {};
                        });
                      }
                    }),
                ]),
                if (availTopicOpts.isNotEmpty) ...[
                  label('Syllabus topics'),
                  PPPickerField(
                    label: f.topics.length == 1 ? f.topics.first : '${f.topics.length} topics selected',
                    placeholder: activeSubjCanon.isEmpty
                        ? 'All topics (${availTopicOpts.length}) · tap to search'
                        : 'All ${shortSubject(activeSubjCanon)} topics (${availTopicOpts.length})',
                    selectedCount: f.topics.length,
                    onClear: f.topics.isEmpty ? null : () => setSt(() => f.topics = {}),
                    onTap: () async {
                      final picked = await showSearchablePickerSheet(
                        context: ctx,
                        title: activeSubjCanon.isEmpty ? 'Syllabus topics' : '${shortSubject(activeSubjCanon)} topics',
                        searchHint: 'Search topics…',
                        multiSelect: true,
                        initialSelected: f.topics,
                        options: availTopicOpts,
                      );
                      if (picked != null && ctx.mounted) {
                        setSt(() => f.topics = picked);
                      }
                    },
                  ),
                  if (f.topics.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final tn in f.topics)
                        PPChip(
                          '$tn ×',
                          selected: true,
                          onTap: () => setSt(() => f.topics.remove(tn)),
                        ),
                    ]),
                  ],
                ],
                label('Level'),
                WideSegmented<String>(
                    options: levelChoices(_levelSubjects, f.subject),
                    value: levelIn(_levelSubjects, f.subject, f.level), onChanged: (v) => setSt(() => f.level = v)),
                label('Paper'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  PPChip('All', selected: f.paper.isEmpty, onTap: () => setSt(() => f.paper = '')),
                  for (final p in (papers.isEmpty ? const ['Paper 1', 'Paper 2', 'Paper 3'] : papers))
                    PPChip(p, selected: filterValues(f.paper).contains(p), onTap: () => setSt(() => f.paper = pickToggled('paper', f.paper, p))),
                ]),
                // Offered once something here is rated, or to undo a choice already made.
                if (asInt(facets['rated_questions']) > 0 || f.difficulty.isNotEmpty) ...[
                  label('Difficulty'),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final d in difficultyChoices)
                      PPChip(d.$2,
                          selected: d.$1.isEmpty ? f.difficulty.isEmpty : filterValues(f.difficulty).contains(d.$1),
                          onTap: () => setSt(() => f.difficulty = d.$1.isEmpty ? '' : pickToggled('difficulty', f.difficulty, d.$1))),
                  ]),
                ],
                const SizedBox(height: 18),
                SpanSlider(
                  title: 'Exam years',
                  min: 1999,
                  max: DateTime.now().year,
                  from: f.yearMin,
                  to: f.yearMax,
                  onChanged: (a, b) => setSt(() => f
                    ..yearMin = a
                    ..yearMax = b),
                ),
                SpanSlider(
                  title: 'Marks per question',
                  unit: 'mark',
                  min: 1,
                  max: 25,
                  from: f.marksMin,
                  to: f.marksMax,
                  onChanged: (a, b) => setSt(() => f
                    ..marksMin = a
                    ..marksMax = b),
                ),
                label('Time zone'),
                WideSegmented<String>(
                  options: const [('', 'Any'), ('TZ0', 'TZ0'), ('TZ1', 'TZ1'), ('TZ2', 'TZ2')],
                  value: f.tz,
                  onChanged: (v) => setSt(() => f.tz = v),
                ),
                label('Sort'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final so in const [
                    ('year_desc', 'Newest paper'),
                    ('year_asc', 'Oldest paper'),
                    ('difficulty_desc', 'Hardest → Easiest'),
                    ('difficulty_asc', 'Easiest → Hardest'),
                    ('weakest', 'Weakest first'),
                    ('marks_desc', 'Most marks'),
                    ('marks_asc', 'Fewest marks'),
                    ('topic', 'Topic'),
                    ('newest', 'Recently added'),
                  ])
                    PPChip(so.$2, selected: f.sort == so.$1, onTap: () => setSt(() => f.sort = so.$1)),
                ]),
              ]),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
              child: SafeArea(
                top: false,
                child: PPButton('Show questions', kind: BtnKind.primary, expand: true, height: 52, onPressed: () => Navigator.pop(ctx, true)),
              ),
            ),
          ]),
        );
      }),
    );
    // Filters apply whether the sheet was confirmed or swiped away.
    if (mounted) _load();
  }

  /// Strips raw LaTeX commands into clean readable Unicode for compact question list previews.
  static const Map<String, String> _kLatexSymbols = {
    'rightleftharpoons': '⇌', 'leftrightarrow': '↔', 'rightarrow': '→', 'Rightarrow': '⇒', 'implies': '⇒', 'to': '→',
    'Delta': 'Δ', 'delta': 'δ', 'theta': 'θ', 'lambda': 'λ', 'omega': 'ω', 'Omega': 'Ω', 'alpha': 'α', 'beta': 'β',
    'gamma': 'γ', 'mu': 'μ', 'sigma': 'σ', 'Sigma': 'Σ', 'pi': 'π', 'rho': 'ρ', 'phi': 'φ', 'epsilon': 'ε', 'varepsilon': 'ε',
    'infty': '∞', 'int': '∫', 'sum': 'Σ', 'pm': '±', 'times': '×', 'cdot': '·', 'le': '≤', 'leq': '≤', 'ge': '≥',
    'geq': '≥', 'neq': '≠', 'ne': '≠', 'approx': '≈', 'degree': '°', 'circ': '°',
  };

  static String _cleanLatexPreview(String raw) {
    if (raw.isEmpty) return '';
    return raw
        .replaceAll(RegExp(r'\[\[IMG:[^\]]+\]\]'), '')
        .replaceAll(RegExp(r'\$\$|\$|\\\(|\\\)|\\\[|\\\]'), '')
        .replaceAllMapped(RegExp(r'\\frac\{([^}]*)\}\{([^}]*)\}'), (m) => '(${m[1]})/(${m[2]})')
        .replaceAllMapped(RegExp(r'\\(?:text|mathrm|mathbf|mathit|operatorname|ce)\{([^}]*)\}'), (m) => m[1] ?? '')
        .replaceAllMapped(RegExp(r'\\sqrt\{([^}]*)\}'), (m) => '√(${m[1]})')
        .replaceAll(RegExp(r'\\(?:quad|qquad|left|right)(?![a-zA-Z])|\\[,;!]'), ' ')
        .replaceAllMapped(RegExp(r'\\([a-zA-Z]+)'), (m) => _kLatexSymbols[m[1]] ?? m[0]!)
        .replaceAll(RegExp(r'\\[a-zA-Z]+'), '')
        .replaceAll(RegExp(r'[{}]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
