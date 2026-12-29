import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/class_room.dart';
import '../core/api.dart';
import '../core/bank_filters.dart';
import '../core/day_query.dart';
import '../core/exam_cards.dart';
import '../core/local_analytics.dart';
import '../core/models.dart';
import '../core/zk_crypto.dart';
import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/app_tour.dart';
import '../widgets/bank_filter_sheet.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/atmosphere.dart';
import '../widgets/lanterns.dart';
import '../widgets/notices.dart';
import '../widgets/brand_details.dart';
import '../widgets/subject_art.dart';
import '../widgets/update_ui.dart';
import '../widgets/topic_map.dart' show syllabusCode, topicTitle;
import '../widgets/web_ui.dart';
import 'class_screen.dart';
import 'cloud_offline_settings.dart';
import 'note_reader.dart';
import 'plan_calendar_screen.dart';
import 'practice_session.dart';
import 'questions_screen.dart' show readFacets;
import 'settings_screen.dart';
import 'subjects_editor.dart';

/// Today, in the website's order: exam countdown, next up, first steps, streak, quick starts, today's plan, subjects.
class TodayScreen extends StatefulWidget {
  const TodayScreen({super.key});

  static String greetingForHour(int hour, String name) {
    final String part;
    if (hour < 5) {
      part = 'Late night';
    } else if (hour < 12) {
      part = 'Good morning';
    } else if (hour < 18) {
      part = 'Good afternoon';
    } else {
      part = 'Good evening';
    }
    final first = name.trim().split(' ').first;
    return first.isEmpty ? part : '$part, $first';
  }

  static String moodLabelForHour(int hour, bool offline) {
    if (offline) return 'Offline';
    if (hour < 5) return 'Late night · Online';
    if (hour < 12) return 'Morning · Online';
    if (hour < 18) return 'Afternoon · Online';
    return 'Evening · Online';
  }

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> with WidgetsBindingObserver {
  Map<String, dynamic>? home;
  Map<String, dynamic>? plan;
  Map<String, dynamic>? rec;
  int? mistakes;
  int? dueCards;
  List<Notice> notices = [];
  Set<String> _noticesRead = {}; // read on this device, in case the account did not get it
  String _told = ''; // the new notification that shows beside the bell for a moment
  Timer? _toldTimer;
  String? error;
  int _seenVisit = -1;
  int _seenSubjectsVer = -1;
  int _loadGen = 0;
  DateTime? _loadedAt;

  Future<void> _refreshToday() async {
    await _load();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _toldTimer?.cancel();
    super.dispose();
  }

  /// Left open overnight: the page still shows yesterday.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final at = _loadedAt;
    if (state != AppLifecycleState.resumed || at == null) return;
    if (!DateUtils.isSameDay(at, TodayScreen.clock())) _refreshToday();
  }

  Future<void> _load() async {
    if (!mounted) return;
    _loadedAt = TodayScreen.clock();
    if (home != null) home = LocalAnalytics.homeForToday(home!, _loadedAt!);
    final myGen = ++_loadGen;
    final app = context.read<AppState>();
    final api = app.api;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || myGen != _loadGen) return;
    _noticesRead = (prefs.getStringList('pp_dismissed_ann') ?? []).toSet();

    // Seed from per-user offline SWR cache immediately for instant first paint.
    if (home == null) {
      final ch = await app.store.readJson('home');
      final cp = await app.store.readJson('study_plan');
      if (mounted && myGen == _loadGen && (ch is Map || cp is Map)) {
        setState(() {
          if (ch is Map) home = LocalAnalytics.homeForToday(asMap(ch), TodayScreen.clock());
          if (cp is Map) plan = asMap(cp);
        });
      }
    }

    try {
      final h = asMap(await api.get('/api/home', query: await dayQuery()));
      app.store.writeJson('home', h);
      if (!mounted || myGen != _loadGen) return;
      final totals = asMap(h['totals']);
      // Same count as the Cards screen, web and iOS: exam cards first, old concept cards as fallback.
      // For my subjects, unless Cards shows all of them.
      final allCards = (await SharedPreferences.getInstance()).getString('pp_ex_all') == '1';
      if (!mounted || myGen != _loadGen) return;
      final dueKey = [if (!allCards) 'exam_cards_due_mine', 'exam_cards_due'].firstWhere(totals.containsKey, orElse: () => 'cards_due');
      final hasHomeDue = totals.containsKey(dueKey);
      setState(() {
        home = h;
        if (hasHomeDue) dueCards = asInt(totals[dueKey]);
        error = null;
      });
      final u = h['user'];
      if (u != null) app.setUser(User.fromJson(u));
    } on ApiException catch (e) {
      if (!mounted || myGen != _loadGen) return;
      if (e.offline || e.status == 502 || e.status == 503 || e.status == 504) {
        final vq = await app.store.readVaultQuestions();
        final la = await app.store.readLocalAttempts();
        if (!mounted || myGen != _loadGen) return;
        if (vq.isNotEmpty) {
          final offHome = LocalAnalytics.buildOfflineHome(vq, la, user: app.user, cachedHome: home);
          final offPlan = LocalAnalytics.buildOfflineStudyPlan(vq, la, user: app.user, cachedPlan: plan);
          final offAn = LocalAnalytics.buildOfflineAnalytics(vq, user: app.user);
          final allCards = (await SharedPreferences.getInstance()).getString('pp_ex_all') == '1';
          final offDue = await ExamCards.dueOnThisPhone(app.store, app.user?.subjects ?? const [], all: allCards);
          final recs = asList(offAn['recommendations']).map(asMap).toList();
          if (mounted && myGen == _loadGen) {
            setState(() {
              home = offHome;
              plan = offPlan;
              rec = recs.isNotEmpty ? recs.first : null;
              mistakes = asInt(asMap(offAn['kpis'])['mistakes']);
              dueCards = offDue;
              error = null;
            });
          }
          return;
        }
      }
      if (mounted && myGen == _loadGen && home == null) setState(() => error = e.message);
    }
    if (!mounted || myGen != _loadGen) return;
    // The rest is extra; each part fails quietly.
    _loadPlan(api, myGen);
    _loadAnnouncements(api, myGen);
    app.loadClassInfo();
    final dueTotals = asMap(home?['totals']);
    if (!dueTotals.containsKey('exam_cards_due') && !dueTotals.containsKey('cards_due')) {
      _loadDueCards(api, myGen);
    }
    final homeTotals = asMap(home?['totals']);
    if (mounted && myGen == _loadGen && mistakes == null && homeTotals.containsKey('mistakes')) {
      setState(() => mistakes = asInt(homeTotals['mistakes']));
    }
    try {
      final a = asMap(await api.get('/api/analytics', query: {'my_subjects_only': 'true'}));
      app.store.writeJson('analytics_my', a);
      final recs = asList(a['recommendations']).map(asMap).toList();
      final st = asMap(asMap(a['facets'])['statuses']);
      int? m;
      if (st.isNotEmpty) {
        m = asInt(st['wrong']) + asInt(st['partial']);
      } else if (a['kpis'] != null) {
        m = asInt(asMap(a['kpis'])['mistakes']);
      }
      if (mounted && myGen == _loadGen) {
        setState(() {
          rec = recs.isNotEmpty ? recs.first : null;
          mistakes = m;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadPlan(Api api, int gen) async {
    try {
      final tz = DateTime.now().timeZoneOffset.inMinutes;
      final p = asMap(await api.get('/api/study-plan', query: {'tz_offset': '$tz'}));
      if (mounted && gen == _loadGen) {
        context.read<AppState>().store.writeJson('study_plan', p);
        setState(() => plan = p);
      }
    } catch (_) {}
  }

  Future<void> _loadAnnouncements(Api api, int gen) async {
    try {
      final a = asMap(await api.get('/api/announcements'));
      if (mounted && gen == _loadGen) {
        setState(() => notices = Notice.list(a['announcements']));
        await _tellNews();
      }
    } catch (_) {}
  }

  Set<String> _readNotices(AppState s) => {..._noticesRead, ...s.noticesRead};

  /// A new one shows beside the bell for six seconds, once on each device.
  Future<void> _tellNews() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    final told = (p.getStringList('pp_told_ann') ?? const <String>[]).toSet(), read = _readNotices(context.read<AppState>());
    final fresh = notices.where((n) => !n.critical && !read.contains(n.id) && !told.contains(n.id)).toList()..sort((a, b) => b.at.compareTo(a.at));
    if (fresh.isEmpty) return;
    setState(() => _told = fresh.first.title);
    _toldTimer?.cancel();
    _toldTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _told = '');
    });
    final keep = [...told, for (final n in fresh) n.id];
    await p.setStringList('pp_told_ann', keep.length > 60 ? keep.sublist(keep.length - 60) : keep);
  }

  Future<void> _markRead(Set<String> ids) async {
    final s = context.read<AppState>();
    final here = {for (final n in notices) n.id};
    // every one read so far goes along, so a save that failed earlier is made up for
    final all = {..._readNotices(s), ...ids}.where(here.contains).toSet();
    setState(() => _noticesRead = all);
    s.saveNoticesRead(all);
    final p = await SharedPreferences.getInstance();
    await p.setStringList('pp_dismissed_ann', all.toList());
  }

  void _openNotices() {
    _toldTimer?.cancel();
    setState(() => _told = '');
    unawaited(showNotices(context, notices, read: _readNotices(context.read<AppState>()), onRead: _markRead));
  }

  Future<void> _loadDueCards(Api api, int gen) async {
    try {
      final m = asMap(await api.get('/api/concept-cards', query: {'due_only': 'true', 'my_subjects_only': 'true'}));
      if (mounted && gen == _loadGen) setState(() => dueCards = asInt(m['due_count'], asList(m['cards']).length));
    } catch (_) {}
  }

  Future<void> _startPack(String kind) async {
    final s = context.read<AppState>();
    if ((s.user?.subjects ?? []).isEmpty) {
      toast(context, 'Pick your IB subjects (SL/HL) first so packs match your syllabus.');
      return;
    }
    try {
      final r = asMap(await s.api.post('/api/packs/autofill',
          {'status': kind == 'mistakes' ? 'mistakes' : 'unseen', 'max_marks': 25, 'my_subjects_only': true, if (kind != 'mistakes') 'syllabus': 'current'}));
      final qs = asList(r['questions']).take(10).map((e) => Question(asMap(e))).toList();
      if (!mounted) return;
      if (qs.isEmpty) {
        toast(context, kind == 'mistakes' ? 'No mistakes left. Try unseen questions.' : 'No unseen questions left in your subjects.');
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PracticeSession(title: kind == 'mistakes' ? 'Mistake drill' : 'Unseen questions', questions: qs),
      ));
      _refreshToday();
    } on ApiException catch (e) {
      if (e.offline || e.status == 502 || e.status == 503 || e.status == 504) {
        final local = await s.store.queryOfflineBank(
          status: kind == 'mistakes' ? 'mistakes' : 'unseen',
          sort: kind == 'mistakes' ? 'weakest' : 'random',
          seed: kind == 'mistakes' ? null : BankFilters.newSeed(),
          page: 1,
          pageSize: 10,
        );
        final qs = asList(local['questions']).map((x) => Question(asMap(x))).toList();
        if (!mounted) return;
        if (qs.isEmpty) {
          toast(context, 'No downloaded questions match. Check Offline downloads.');
          return;
        }
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PracticeSession(
            title: kind == 'mistakes' ? 'Mistake drill (Offline)' : 'Unseen drill (Offline)',
            questions: qs,
          ),
        ));
        _refreshToday();
        return;
      }
      if (mounted) toast(context, e.message);
    }
  }

  Map<String, dynamic> _initialBankFacets(AppState s) {
    final subjMap = <String, int>{};
    for (final card in asList(home?['subject_cards']).map(asMap)) {
      final name = asStr(card['subject'], asStr(card['subject_name']));
      if (name.isNotEmpty) subjMap[name] = asInt(card['total_questions']);
    }
    for (final pref in s.user?.subjects ?? const <SubjectPref>[]) {
      if (pref.subject.isNotEmpty) subjMap.putIfAbsent(pref.subject, () => 0);
    }
    return readFacets({
      'subjects': [
        for (final e in subjMap.entries) {'name': e.key, 'count': e.value},
      ],
    });
  }

  Future<Map<String, dynamic>?> _loadBankFacets(AppState s) async {
    final hasMine = (s.user?.subjects ?? []).isNotEmpty;
    try {
      final r = asMap(await s.api.get('/api/bank', query: {
        'page': '1',
        'page_size': '1',
        'include_facets': '1',
        'syllabus': 'current',
        if (hasMine) 'my_subjects_only': 'true',
      }));
      if (r['facets'] != null) return readFacets(r['facets']);
    } catch (_) {
      final local = await s.store.queryOfflineBank(page: 1, pageSize: 1, mySubjects: s.user?.subjects ?? const []);
      if (local['facets'] != null) return readFacets(local['facets']);
    }
    return null;
  }

  Future<void> _chooseOwnSet() async {
    final s = context.read<AppState>();
    final uid = s.user?.id;
    final chosen = (await BankFilters.loadForUser(uid)) ?? BankFilters();
    chosen.search = '';
    if (!mounted) return;
    final confirmed = await showBankFiltersSheet(
      context: context,
      filters: chosen,
      facets: _initialBankFacets(s),
      loadFacets: _loadBankFacets(s),
      confirmLabel: 'Start set',
      showViewToggle: false,
      onReset: () => unawaited(BankFilters.clearForUser(uid)),
    );
    if (confirmed != true || !mounted) return;
    final mine = s.user?.subjects ?? const <SubjectPref>[];
    final levelSubjects = chosen.myOnly ? mine : const <SubjectPref>[];
    chosen.level = levelIn(levelSubjects, chosen.subject, chosen.level);
    unawaited(chosen.saveForUser(uid));

    const pageSize = 15;
    var qs = <Question>[];
    var total = 0;
    var totalPages = 1;
    var usedOffline = false;
    try {
      final r = asMap(await s.api.get(
        '/api/bank',
        query: chosen.query(1, pageSize, mine.isNotEmpty, myLevel: levelTaken(mine, chosen.subject)),
      ));
      qs = asList(r['questions']).map((e) => Question(asMap(e))).toList();
      total = asInt(r['total_matching'], asInt(r['total'], qs.length));
      totalPages = asInt(r['total_pages'], 1).clamp(1, 100000).toInt();
    } on ApiException catch (e) {
      if (e.offline || e.status == 502 || e.status == 503 || e.status == 504) {
        final local = await chosen.queryOffline(s.store, page: 1, pageSize: pageSize, mySubjects: mine);
        qs = asList(local['questions']).map((e) => Question(asMap(e))).toList();
        total = asInt(local['total_matching'], qs.length);
        totalPages = asInt(local['total_pages'], 1).clamp(1, 100000).toInt();
        usedOffline = true;
      } else {
        if (mounted) toast(context, e.message);
        return;
      }
    }
    if (!mounted) return;
    if (qs.isEmpty) {
      toast(context, 'No questions match those filters.');
      return;
    }

    var currentPage = 1;
    final shownIds = <int>{for (final q in qs) q.id};
    Future<List<Question>> loadMore() async {
      if (currentPage >= totalPages) return const [];
      try {
        final nextPage = currentPage + 1;
        final Map<String, dynamic> r;
        if (usedOffline) {
          r = await chosen.queryOffline(s.store, page: nextPage, pageSize: pageSize, mySubjects: mine, seen: {...shownIds});
        } else {
          r = asMap(await s.api.get('/api/bank', query: {
            ...chosen.query(nextPage, pageSize, mine.isNotEmpty, myLevel: levelTaken(mine, chosen.subject)),
            if (chosen.statusValues.isNotEmpty || chosen.saved) 'seen': shownIds.join(','),
          }));
        }
        currentPage = nextPage;
        return asList(r['questions']).map((e) => Question(asMap(e))).where((q) => shownIds.add(q.id)).toList();
      } catch (_) {
        return const [];
      }
    }

    final title = chosen.topics.length == 1
        ? chosen.topicLabel(chosen.topics.first)
        : (chosen.subject.isNotEmpty ? shortSubject(chosen.subject) : 'Custom set');
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PracticeSession(title: title, questions: qs, total: total, loadMore: loadMore),
    ));
    if (mounted) _refreshToday();
  }

  List<Map<String, dynamic>> get _blocks {
    final p = plan;
    if (p == null || !asBool(p['enabled'])) return [];
    final raw = asList(p['today_schedule']).map(asMap).where((b) => asStr(b['topic']).isNotEmpty).toList();
    // Finished blocks first, the rest in their own order.
    final completed = <Map<String, dynamic>>[];
    final remaining = <Map<String, dynamic>>[];
    for (final b in raw) {
      if (blockDone(b)) {
        completed.add(b);
      } else {
        remaining.add(b);
      }
    }
    return [...completed, ...remaining];
  }

  static bool blockDone(Map<String, dynamic> b) =>
      asBool(b['done']) || asBool(b['completed']) || asStr(b['status']) == 'done' || asStr(b['status']) == 'completed';

  /// The nearest exam in the plan: days left, subject and date.
  /// A day the website only worked out counts when no known one is ahead. [guessed] says how many of those there are.
  ({int days, String subject, DateTime date, bool estimate, int guessed, int ahead})? get _nextExam {
    final p = plan;
    if (p == null || !asBool(p['enabled'])) return null;
    final today = TodayScreen.clock();
    ({int days, String subject, DateTime date, bool estimate})? best;
    var guessed = 0, ahead = 0;
    for (final e in asList(p['exam_calendar']).map(asMap)) {
      final d = DateTime.tryParse(asStr(e['exam_date']));
      if (d == null) continue;
      final n = daysBetween(today, d);
      if (n < 0) continue;
      final guess = asBool(e['is_estimate']);
      ahead++;
      if (guess) guessed++;
      if (best == null || (best.estimate && !guess) || (best.estimate == guess && n < best.days)) {
        best = (days: n, subject: asStr(e['subject']), date: d, estimate: guess);
      }
    }
    return best == null ? null : (days: best.days, subject: best.subject, date: best.date, estimate: best.estimate, guessed: guessed, ahead: ahead);
  }

  /// Days to the known exam of each subject; a worked out day is left out.
  Map<String, int> get _examDays {
    final today = TodayScreen.clock();
    final out = <String, int>{};
    for (final e in asList(plan?['exam_calendar']).map(asMap)) {
      final d = DateTime.tryParse(asStr(e['exam_date']));
      if (d == null || asBool(e['is_estimate'])) continue;
      final n = daysBetween(today, d);
      if (n >= 0) out[canonicalSubjectName(asStr(e['subject'])).toLowerCase()] = n;
    }
    return out;
  }

  /// Every exam in the plan is behind us.
  bool get _examsOver => asList(plan?['exam_calendar']).any((e) => asStr(asMap(e)['exam_date']).isNotEmpty) && _nextExam == null;

  /// Opens what a block of today's plan asks for: a note, cards, or the right set of questions.
  void _launchBlock(NavController nav, Map<String, dynamic> b) {
    final subject = asStr(b['subject'], asStr(b['subject_name']));
    final topic = asStr(b['topic']);
    final act = asStr(b['action_type']).toLowerCase();
    final text = asStr(b['recommended_action']).toLowerCase();
    if (act == 'notes' || act == 'read_notes' || act == 'review_notes') {
      nav.openNote(subject: subject, topic: topic);
      return;
    }
    if (act == 'flashcards' || act == 'concept_cards') {
      nav.openFlashcards();
      return;
    }
    var status = '';
    var paper = '';
    if (act.contains('mistake') || text.contains('mistake') || text.contains('redo')) {
      status = 'mistakes';
    } else if (act.contains('unseen') || act.contains('new') || text.contains('unseen')) {
      status = 'unseen';
    }
    if (act.contains('paper_1') || act.contains('paper1') || act == 'p1' || text.contains('paper 1')) {
      paper = 'Paper 1';
    } else if (act.contains('paper_2') || act.contains('paper2') || act == 'p2' || text.contains('paper 2')) {
      paper = 'Paper 2';
    }
    nav.openBank(BankRequest(subject: subject, topic: topic, status: status, paper: paper, sort: 'weakest'));
  }

  Future<void> _openCalendar(NavController nav) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PlanCalendarScreen(
        plan: plan ?? const {},
        days: asList(home?['calendar']).map(asMap).toList(),
        onBlock: (b) => _launchBlock(nav, b),
        onSubject: (subject) => nav.openBank(BankRequest(subject: subject)),
      ),
    ));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    context.select<AppState, (int, SyncState, String?, (String?, Uint8List?), int, bool, bool, bool, int, Map<String, dynamic>, ClassInfo)>(
      (s) => (
        s.subjectsVersion,
        s.sync,
        s.user?.name,
        (s.avatar, s.photo),
        s.user?.subjects.length ?? 0,
        asBool(s.onboarding['hidden']),
        asBool(s.onboarding['note']),
        asBool(s.onboarding['pack']) || asBool(s.onboarding['key_later']),
        s.noteReadsVersion,
        // identity: rememberNote replaces the map, so any field the tile reads triggers a rebuild
        s.lastNote,
        s.classInfo,
      ),
    );
    final s = context.read<AppState>();
    final nav = context.watch<NavController>();
    if (nav.index == 0 && nav.visit != _seenVisit) {
      final first = _seenVisit == -1;
      _seenVisit = nav.visit;
      _seenSubjectsVer = s.subjectsVersion;
      if (!first) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _refreshToday();
        });
      }
    } else if (_seenSubjectsVer != -1 && s.subjectsVersion != _seenSubjectsVer) {
      _seenSubjectsVer = s.subjectsVersion;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refreshToday();
      });
    }
    final h = home;
    final streak = asMap(h?['streak']);
    final cards = asList(h?['subject_cards']).map(asMap).toList();
    final read = _readNotices(s);
    final critical = notices.where((n) => n.critical && !read.contains(n.id)).firstOrNull;
    final screenW = MediaQuery.sizeOf(context).width;
    final wide = screenW >= 700;
    final columns = screenW >= 960;

    List<Widget> spaced(List<Widget?> list, [double gap = 18]) {
      final shown = list.whereType<Widget>().toList();
      return [for (var i = 0; i < shown.length; i++) ...[if (i > 0) SizedBox(height: gap), shown[i]]];
    }

    final offlineNow = s.sync == SyncState.offline || asBool(h?['is_offline_deterministic']);
    final exam = _examCard(context, c, nav);
    final subjects = cards.isNotEmpty
        ? _subjects(context, c, nav, cards, columns: screenW >= 1100 ? 3 : 2)
        : (h == null
            ? null
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _subjectsHead(context),
                Text('Pick your IB subjects to see progress here.', style: PPType.body(context, size: 14, color: c.muted)),
              ]));
    final waiting = h == null
        ? (error == null
            ? const LoadingView()
            : MessageView(title: 'Couldn\'t load Today', body: error, actionLabel: 'Try again', onAction: _load))
        : null;

    final children = <Widget>[
      _header(context, c, nav, s, wide),
      if (offlineNow) ...[
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: GestureDetector(
            onTap: () => openOfflineVaultSettings(context),
            child: FlightMoodPill(label: 'Offline', dotColor: c.warn),
          ),
        ),
      ],
      const UpdateCard(),
      if (critical != null) ...[const SizedBox(height: 14), _critical(context, c, critical)],
      const SizedBox(height: 18),
      if (waiting != null)
        waiting
      else if (columns)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            flex: 12,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: spaced([_nextUp(context, c, nav, wide: screenW >= 1100), _classCard(context, c, s), _todayList(context, c, nav, s), _quick(context, c, nav, s), subjects]),
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            flex: 6,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: spaced([exam, if (streak.isNotEmpty) _streakCard(context, c, streak), _gettingStarted(context, c, nav, s, h!)]),
            ),
          ),
        ])
      else
        ...spaced([
          exam,
          _nextUp(context, c, nav),
          _classCard(context, c, s),
          _gettingStarted(context, c, nav, s, h!),
          if (streak.isNotEmpty) _streakCard(context, c, streak),
          _quick(context, c, nav, s),
          _todayList(context, c, nav, s),
          subjects,
        ]),
    ];
    return TickerMode(
      enabled: nav.index == 0,
      child: PageBody(
        maxWidth: screenW >= 1200 ? 1120 : (columns ? 960 : 680),
        onRefresh: _refreshToday,
        padding: EdgeInsets.fromLTRB(wide ? 36 : 18, wide ? 24 : 12, wide ? 36 : 18, 28),
        children: children,
      ),
    );
  }

  Widget _header(BuildContext context, PPColors c, NavController nav, AppState s, bool wide) {
    final now = TodayScreen.clock();
    final syncIdx = switch (s.sync) { SyncState.syncing => 1, SyncState.offline => 2, SyncState.retry => 3, SyncState.synced => 0 };
    return Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_told.isNotEmpty)
            Semantics(
              liveRegion: true,
              // rolls out from the bell
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: PPMotion.reduced(context) ? 1 : 0, end: 1),
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutCubic,
                builder: (_, t, child) => ClipRect(child: Align(alignment: Alignment.centerRight, widthFactor: 1, heightFactor: 1, child: Opacity(opacity: t, child: FractionalTranslation(translation: Offset((1 - t) * .3, 0), child: child)))),
                child: GestureDetector(
                  onTap: _openNotices,
                  child: Container(
                    height: 30,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    decoration: BoxDecoration(color: c.paper, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(15)),
                    child: Text(_told, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 14, weight: FontWeight.w500, height: 1.2)),
                  ),
                ),
              ),
            )
          else
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(children: [
              if (!wide) ...[
                const BrandMark(size: 24),
                const SizedBox(width: 7),
                Text('Studylantern', style: PPType.body(context, size: 14, weight: FontWeight.w600, height: 1.2)),
                const SizedBox(width: 7),
                Container(width: 4, height: 4, decoration: BoxDecoration(color: c.line2, shape: BoxShape.circle)),
                const SizedBox(width: 7),
              ],
              Text(dayLine(now), style: PPType.body(context, size: 14, color: c.muted, height: 1.2)),
            ]),
          ),
          const SizedBox(height: 5),
          Semantics(
            header: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(TodayScreen.greetingForHour(now.hour, s.user?.name ?? ''),
                  maxLines: 1, style: PPType.display(context, size: wide ? 34 : 27, weight: FontWeight.w600)),
            ),
          ),
        ]),
      ),
      const SizedBox(width: 10),
      PPIconButton('search', tooltip: 'Search questions', size: 40, onPressed: nav.openSearch),
      const SizedBox(width: 2),
      NoticeBell(unread: notices.where((n) => !_readNotices(s).contains(n.id)).length, onPressed: _openNotices),
      const SizedBox(width: 2),
      Semantics(
        button: true,
        label: s.sync == SyncState.offline ? 'Settings, offline' : 'Settings',
        excludeSemantics: true,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => openSettings(context),
          child: AvatarCircle(avatarId: s.avatar, photo: s.photo, initial: s.user?.initial ?? 'U', size: 40, dot: syncColor(c, syncIdx)),
        ),
      ),
    ]);
  }

  /// Something everyone has to know: across the top until it is closed.
  Widget _critical(BuildContext context, PPColors c, Notice n) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
      decoration: BoxDecoration(color: c.badSoft, borderRadius: BorderRadius.circular(14)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(n.title, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.35)),
            if (n.body.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(n.body, style: PPType.body(context, size: 14, color: c.ink2, height: 1.45)),
            ],
          ]),
        ),
        IconButton(tooltip: 'Close', onPressed: () => _markRead({n.id}), icon: PPIcon('close', size: 16, color: c.muted)),
      ]),
    );
  }

  Widget _cardTitle(BuildContext context, String text) =>
      Semantics(header: true, child: Text(text, style: PPType.display(context, size: 22, weight: FontWeight.w500)));

  // ---------- Exams in N days ----------
  Widget? _examCard(BuildContext context, PPColors c, NavController nav) {
    final e = _nextExam;
    if (e == null) {
      if (plan == null) return null;
      final over = asBool(plan!['enabled']) && _examsOver;
      return PPCard(
        onTap: () => openStudyPlan(context).then((_) => _load()),
        child: Row(children: [
          const SizedBox(width: 40, height: 44, child: Center(child: RouteLantern(lit: true, width: 26))),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(over ? 'Your exam dates have passed' : 'Plan your day', style: PPType.body(context, size: 15.5, weight: FontWeight.w600, height: 1.3)),
              const SizedBox(height: 2),
              Text(over ? 'Set new dates to keep today\'s topics coming.' : asBool(plan!['enabled']) ? 'Set your exam dates to get today\'s topics.' : 'Turn on a study plan to see today\'s topics.',
                  style: PPType.body(context, size: 13.5, color: c.muted, height: 1.35)),
            ]),
          ),
          PPIcon('chev-right', size: 18, color: c.muted),
        ]),
      );
    }
    final mocks = asStr(plan?['curriculum_mode']) == 'meb_ib';
    return PPCard(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 14, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(e.days == 0 ? '${mocks ? 'Mocks' : 'Exams'} ${e.estimate ? 'may start' : 'start'} today' : '${mocks ? 'Mocks' : 'Exams'} in${e.estimate ? ' about' : ''}',
              style: PPType.body(context, size: 13.5, weight: FontWeight.w600, color: c.accent, height: 1.3)),
          if (e.days > 0) NixieDays(e.days),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          SubjectIcon(e.subject, size: 15, color: c.muted),
          const SizedBox(width: 6),
          Flexible(
            child: Text('${shortSubject(e.subject)} · ${longDate(e.date)}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 14, color: c.muted, height: 1.3)),
          ),
        ]),
        if (e.guessed > 0)
          LinkText(
              '${e.guessed == e.ahead ? 'These dates are estimates' : '${e.guessed} more ${e.guessed == 1 ? 'date is an estimate' : 'dates are estimates'}'}. Check them',
              strong: false,
              onTap: () => _openCalendar(nav)),
        LinkText('See the calendar', onTap: () => _openCalendar(nav)),
      ]),
    );
  }

  // ---------- Quick starts ----------
  Widget _quick(BuildContext context, PPColors c, NavController nav, AppState s) {
    final wrong = mistakes ?? 0;
    final due = dueCards ?? 0;
    final read = s.noteReads.values.where(noteFinished).length;
    final started = s.noteReads.length - read;
    final notesLine = read > 0 ? '$read read' : (started > 0 ? '$started started' : '');
    final last = s.lastNote;
    Widget card(String art, String label, String number, String go, VoidCallback? onTap) => PictureCard(
          label: '$label${number.isEmpty ? '' : ': $number'}. $go',
          onTap: onTap,
          picture: Opacity(opacity: onTap == null ? .55 : 1, child: WebPicture(art, width: 62, height: 58)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(label, style: PPType.body(context, size: 14, color: c.muted, height: 1.3)),
            if (number.isNotEmpty) Text(number, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.display(context, size: 24, weight: FontWeight.w500)),
            const SizedBox(height: 2),
            Text(go,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PPType.body(context, size: 14, weight: onTap == null ? FontWeight.w400 : FontWeight.w600, color: onTap == null ? c.muted : c.ink, height: 1.3)),
          ]),
        );
    final list = [
      card('quick_mistakes', 'Mistakes to redo', wrong > 0 ? '$wrong' : '', wrong > 0 ? 'Redo mistakes' : 'Nothing to redo yet', wrong > 0 ? () => _startPack('mistakes') : null),
      card('quick_cards', 'Cards to review', due > 0 ? '$due' : '', due > 0 ? 'Review cards' : 'Learn new cards', nav.openFlashcards),
      last.isEmpty
          ? card('quick_notes', 'Revision notes', notesLine, 'Open notes', () => nav.go(2))
          : card('quick_notes', 'Revision notes', notesLine, 'Carry on: ${asStr(last['code']).isNotEmpty ? asStr(last['code']) : asStr(last['title'], 'last note')}', () {
              final raw = asMap(last['raw']);
              if (raw.isEmpty) {
                nav.openNote(id: asInt(last['id']));
              } else {
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NoteReader(note: Note(raw))));
              }
            }),
    ];
    return KeyedSubtree(
      key: AppTourTargets.todayQuickActions,
      child: Column(children: [for (var i = 0; i < list.length; i++) ...[if (i > 0) const SizedBox(height: 10), list[i]]]),
    );
  }

  // ---------- Today, 44 min ----------
  Widget? _todayList(BuildContext context, PPColors c, NavController nav, AppState s) {
    final list = _blocks;
    if (list.isEmpty) return null;
    final minutes = list.where((b) => !blockDone(b)).fold<int>(0, (a, b) => a + asInt(b['allocated_minutes']));
    return PPCard(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _cardTitle(context, minutes > 0 ? 'Today, $minutes min' : 'Today'),
        const SizedBox(height: 6),
        for (var i = 0; i < list.length; i++)
          PlanBlockRow(block: list[i], done: blockDone(list[i]), last: i == list.length - 1, onTap: () => _launchBlock(nav, list[i])),
        Align(alignment: Alignment.centerLeft, child: LinkText('Open the calendar', strong: false, onTap: () => _openCalendar(nav))),
      ]),
    );
  }

  // ---------- Next up (the website's card: subject banner with a stack of paper) ----------
  ({String topic, String subject, String reason, int minutes, Map<String, dynamic>? block}) _next() {
    final next = _blocks.where((b) => !blockDone(b)).toList();
    if (next.isNotEmpty) {
      // of the subject whose exam is next; without known dates, in the plan's order
      final days = _examDays;
      int at(Map<String, dynamic> b) => days[canonicalSubjectName(asStr(b['subject'], asStr(b['subject_name']))).toLowerCase()] ?? 1 << 30;
      final b = next.reduce((x, y) => at(y) < at(x) ? y : x);
      final n = at(b);
      final exam = n == 1 << 30 ? '' : (n == 0 ? 'exam today' : 'exam in $n day${n == 1 ? '' : 's'}');
      return (topic: asStr(b['topic']), subject: asStr(b['subject'], asStr(b['subject_name'])), reason: [exam, asStr(b['recommended_action'])].where((x) => x.isNotEmpty).join(' · '), minutes: asInt(b['allocated_minutes']), block: b);
    }
    final r = rec ?? const <String, dynamic>{};
    if (asStr(r['topic']).isNotEmpty) {
      return (
        topic: asStr(r['topic']),
        subject: asStr(r['subject_name'], asStr(r['subject'])),
        reason: asStr(r['recommended_activity'], asStr(r['reason'])),
        minutes: 0,
        block: null,
      );
    }
    return (topic: '', subject: '', reason: '', minutes: 0, block: null);
  }

  Widget _nextUp(BuildContext context, PPColors c, NavController nav, {bool wide = false}) {
    final n = _next();
    final hasTopic = n.topic.isNotEmpty;
    final firstSubject = (context.read<AppState>().user?.subjects ?? const <SubjectPref>[]).map((e) => e.subject).firstOrNull ?? '';
    final subject = hasTopic ? n.subject : firstSubject;
    final name = subject.isEmpty ? '' : shortSubject(subject);
    void launch() {
      if (n.block != null) {
        _launchBlock(nav, n.block!);
      } else if (hasTopic) {
        nav.openBank(BankRequest(subject: n.subject, topic: n.topic, sort: 'weakest'));
      } else {
        _startPack('unseen');
      }
    }

    final code = syllabusCode(n.topic);
    final title = hasTopic ? [code, topicTitle(n.topic, code: code)].where((x) => x.isNotEmpty).join(' ') : 'A fresh set of unseen questions';
    final line = [if (hasTopic) name, if (n.reason != '—') n.reason, if (n.minutes > 0) '${n.minutes} min'].where((x) => x.isNotEmpty).join(' · ');
    final artHeight = wide ? 280.0 : 156.0;
    final art = SizedBox(
      height: artHeight,
      child: ClipRect(
        child: Stack(fit: StackFit.expand, children: [
          SubjectBanner(subject: subject.isEmpty ? 'default' : subject, height: artHeight),
          Positioned(top: wide ? 62 : 12, left: 0, right: 0, child: Center(child: _PaperStack(subject: subject, label: name.isEmpty ? 'Your subjects' : name))),
        ]),
      ),
    );
    final text = Padding(
      padding: EdgeInsets.fromLTRB(20, wide ? 22 : 14, 20, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('Next up', style: PPType.body(context, size: 13.5, weight: FontWeight.w600, color: c.accent, height: 1.3)),
        const SizedBox(height: 10),
        Text(title, maxLines: 3, overflow: TextOverflow.ellipsis, style: PPType.display(context, size: wide ? 29 : 25, weight: FontWeight.w500)),
        if (line.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(line, maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 14.5, color: c.muted, height: 1.4)),
        ],
        const SizedBox(height: 16),
        Wrap(spacing: 18, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          PPButton(!hasTopic ? 'Start the set' : code.isEmpty ? 'Practise this topic' : 'Practise $code', kind: BtnKind.primary, height: 48, onPressed: launch),
          LinkText(hasTopic ? 'Read the note first' : 'Browse revision notes', onTap: () => hasTopic ? nav.openNote(subject: n.subject, topic: n.topic) : nav.go(2)),
        ]),
        Wrap(spacing: 18, runSpacing: 0, crossAxisAlignment: WrapCrossAlignment.center, children: [
          LinkText('Pick something else', strong: false, onTap: () => nav.openBank(const BankRequest())),
          LinkText('Choose your own', strong: false, onTap: _chooseOwnSet),
        ]),
      ]),
    );
    return Material(
      key: AppTourTargets.todayNextUp,
      color: c.paper,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: c.line)),
      child: wide
          ? Row(children: [Expanded(child: text), SizedBox(width: 280, child: art)])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [art, text]),
    );
  }

  // ---------- Streak ----------
  Widget _streakCard(BuildContext context, PPColors c, Map<String, dynamic> st) {
    final rule = StreakRule(st);
    final done = asBool(st['today_done']);
    final current = asInt(st['current']);
    final cal = asList(home?['calendar']).map(asMap).toList();
    final week = cal.length > 7 ? cal.sublist(cal.length - 7) : cal;
    return Semantics(
      label: '$current-day streak. ${rule.need}',
      excludeSemantics: true,
      child: PPCard(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          HeadRow(_cardTitle(context, 'Streak'), [
            EdgePill(done ? 'Done today ✓' : (asStr(st['flame_state']) == 'warning' ? 'Keep it alive' : (rule.questions > 0 ? 'In progress' : 'Not started')), done ? c.ok : c.warn),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            SizedBox(
              width: 64,
              child: StreakFlame(state: done ? 'active' : (rule.value > 0 ? 'warning' : 'extinguished'), progress: rule.value, accent: c.accent, off: c.line2, size: 60),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(rule.need, style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.35)),
                if (current > 0) ...[
                  const SizedBox(height: 4),
                  Text('$current day${current == 1 ? '' : 's'} · best ${asInt(st['best'])} days', style: PPType.body(context, size: 13.5, color: c.muted, height: 1.3)),
                ],
              ]),
            ),
          ]),
          if (week.isNotEmpty) ...[const SizedBox(height: 14), WeekDots(week)],
        ]),
      ),
    );
  }

  // ---------- Getting started (first visit; same tasks as the website) ----------
  /// Known only from the website's answer; an older server says nothing.
  bool get _needsKey => home?['recovery_key'] == false;

  Future<void> _makeKey(AppState s) async {
    await openRecoveryKey(context, s);
    if (mounted && ZkVaultSession.instance.enrolled == true && _needsKey) setState(() => home = {...home!, 'recovery_key': true});
  }

  Widget? _classCard(BuildContext context, PPColors c, AppState s) {
    final k = s.classInfo;
    if (!k.show) return null;
    final line = k.names.isEmpty
        ? 'Make a class or join one'
        : k.todo == 0
            ? 'Homework and files'
            : k.teaches
                ? '${k.todo} waiting for you'
                : '${many(k.todo, 'piece', 'pieces')} of homework to do';
    return PPCard(
      padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
      onTap: () => openClass(context),
      child: Row(children: [
        PPIcon('users', size: 22, color: c.accent),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(k.names.length == 1 ? k.names.first : 'Class', maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3)),
            Text(line, style: PPType.body(context, size: 14, weight: k.todo > 0 ? FontWeight.w600 : FontWeight.w400, color: k.todo > 0 ? c.accent : c.muted, height: 1.4)),
          ]),
        ),
        PPIcon('chev-right', size: 18, color: c.muted),
      ]),
    );
  }

  Widget _keyCard(BuildContext context, PPColors c, AppState s) => PPCard(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _cardTitle(context, 'Save a recovery key'),
          const SizedBox(height: 6),
          Text('If you forget your password, only this key lets you back in. Nobody can reset it for you.',
              style: PPType.body(context, size: 14.5, color: c.muted, height: 1.4)),
          const SizedBox(height: 12),
          Wrap(spacing: 18, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            PPButton('Make a key', kind: BtnKind.primary, onPressed: () => _makeKey(s)),
            LinkText('Not now', strong: false, onTap: () => s.setOnboarding({'key_later': true})),
          ]),
        ]),
      );

  Widget? _gettingStarted(BuildContext context, PPColors c, NavController nav, AppState s, Map<String, dynamic> h) {
    final f = s.onboarding;
    final key = _needsKey && !asBool(f['key_later']) ? _keyCard(context, c, s) : null;
    if (asBool(f['hidden'])) return key;
    final attempted = asInt(asMap(h['totals'])['attempted']);
    final tasks = <(String, String, bool, VoidCallback)>[
      ('Pick your subjects', '1 min', (s.user?.subjects ?? []).isNotEmpty, () => showSubjectsEditor(context)),
      ('Answer 3 questions', '10 min', attempted >= 3, () => nav.openBank(const BankRequest())),
      ('Read one note', '8 min', asBool(f['note']), () => nav.go(2)),
      ('Make your first pack', '3 min', asBool(f['pack']), () => nav.openPacks()),
      ('Save a recovery key', '1 min', !_needsKey, () => _makeKey(s)),
    ];
    final done = tasks.where((t) => t.$3).length;
    // somebody well into the work does not need the first steps any more
    if (done == tasks.length || attempted >= 50) return key;
    return PPCard(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        HeadRow(_cardTitle(context, 'Getting started'), [
          Text('$done of ${tasks.length}', style: PPType.body(context, size: 13.5, color: c.muted)),
          LinkText('Hide', onTap: () => s.setOnboarding({'hidden': true})),
        ]),
        const SizedBox(height: 6),
        RunwayProgress(done: done, total: tasks.length),
        const SizedBox(height: 8),
        for (final t in tasks)
          Semantics(
            button: !t.$3,
            label: '${t.$1}, ${t.$3 ? 'done' : 'to do, about ${t.$2}'}',
            excludeSemantics: true,
            child: InkWell(
              onTap: t.$3 ? null : t.$4,
              child: Container(
                constraints: const BoxConstraints(minHeight: 50),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
                child: Row(children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: t.$3 ? c.ok : Colors.transparent,
                      border: Border.all(color: t.$3 ? c.ok : c.line2, width: 1.6),
                    ),
                    alignment: Alignment.center,
                    child: t.$3 ? PPIcon('check', size: 14, color: c.dark ? c.bg : Colors.white, stroke: 2.6) : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(t.$1,
                        style: PPType.body(context, size: 15.5, weight: FontWeight.w600, height: 1.3, color: t.$3 ? c.muted : c.ink)
                            .copyWith(decoration: t.$3 ? TextDecoration.lineThrough : null, decorationColor: c.muted)),
                  ),
                  Text(t.$3 ? 'Done' : t.$2, style: PPType.body(context, size: 13.5, color: c.muted)),
                ]),
              ),
            ),
          ),
      ]),
    );
  }

  // ---------- Your subjects ----------
  Widget _subjectsHead(BuildContext context) => HeadRow(_cardTitle(context, 'Your subjects'), [
        LinkText('Edit subjects', onTap: () => showSubjectsEditor(context)),
      ]);

  Widget _subjects(BuildContext context, PPColors c, NavController nav, List<Map<String, dynamic>> cards, {required int columns}) {
    Widget tile(Map<String, dynamic> card) {
      final subject = asStr(card['subject'], asStr(card['subject_name']));
      final level = asStr(card['level']);
      // what Practise opens: the course as it is now
      final att = asInt(card['current_attempted'], asInt(card['attempted']));
      final tot = asInt(card['current_questions'], asInt(card['total_questions']));
      final topics = asInt(card['topics_total']);
      final seen = asInt(card['topics_practised']);
      final name = shortSubject(subject);
      void practise() => nav.openBank(BankRequest(subject: subject));
      return Material(
        color: c.paper,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: c.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(
            button: true,
            label: '$name $level, ${topics > 0 ? '$seen of $topics topics practised, ' : ''}$att of $tot attempted. Practise.',
            excludeSemantics: true,
            child: InkWell(
              onTap: practise,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SubjectBanner(subject: subject, height: 76),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      SubjectIcon(subject, size: 17, color: c.ink),
                      const SizedBox(width: 6),
                      Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.2))),
                      if (level.isNotEmpty) ...[const SizedBox(width: 6), LevelBadge(level)],
                    ]),
                    const SizedBox(height: 6),
                    if (topics > 0)
                      Text('$seen of $topics topics', maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 12.5, weight: FontWeight.w600, color: c.ink2, height: 1.4)),
                    Text('$att / $tot attempted', maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 12.5, color: c.muted, height: 1.3)),
                    const SizedBox(height: 8),
                    SoftBar(tot > 0 ? att / tot : 0, tint: subjectTone(subject, dark: c.dark)),
                  ]),
                ),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            child: Wrap(spacing: 14, crossAxisAlignment: WrapCrossAlignment.center, children: [
              InkWell(
                onTap: practise,
                excludeFromSemantics: true,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Align(widthFactor: 1, child: Text('Practise', style: PPType.body(context, size: 13.5, weight: FontWeight.w600, height: 1.2))),
                ),
              ),
              LinkText('Notes', size: 13.5, onTap: () => nav.openNote(subject: subject)),
            ]),
          ),
        ]),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _subjectsHead(context),
      const SizedBox(height: 4),
      LayoutBuilder(builder: (context, bc) {
        // One column when the text is so large that two would cut every name.
        final n = MediaQuery.textScalerOf(context).scale(1) > 1.6 && bc.maxWidth < 500 ? 1 : columns;
        final w = (bc.maxWidth - 12 * (n - 1)) / n;
        return Wrap(spacing: 12, runSpacing: 12, children: [for (final card in cards) SizedBox(width: w, child: tile(card))]);
      }),
    ]);
  }
}

/// One block of today's plan: the subject's picture, the topic, how long, and an arrow (or a tick once done).
class PlanBlockRow extends StatelessWidget {
  final Map<String, dynamic> block;
  final bool done;
  final bool last;
  final VoidCallback onTap;
  const PlanBlockRow({super.key, required this.block, required this.done, required this.last, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final raw = asStr(block['subject'], asStr(block['subject_name']));
    final canon = canonicalSubjectName(raw).toLowerCase();
    final mine = context.read<AppState>().user?.subjects.where((p) => canonicalSubjectName(p.subject).toLowerCase() == canon).firstOrNull;
    final level = asStr(block['level'], mine?.level ?? '');
    final topic = asStr(block['topic']);
    final code = syllabusCode(topic);
    final minutes = asInt(block['allocated_minutes']);
    final meta = ['${shortSubject(raw)}${level.isEmpty ? '' : ' $level'}', if (minutes > 0) '$minutes min', if (done) 'Done'].join(' · ');
    return Semantics(
      button: true,
      label: '$topic, $meta',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(border: last ? null : Border(bottom: BorderSide(color: c.line))),
          child: Row(children: [
            SubjectThumb(raw, size: 44, radius: 11),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text([code, topicTitle(topic, code: code)].where((x) => x.isNotEmpty).join(' '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: PPType.body(context, size: 15.5, weight: FontWeight.w600, height: 1.3, color: done ? c.muted : c.ink)
                        .copyWith(decoration: done ? TextDecoration.lineThrough : null, decorationColor: c.muted)),
                const SizedBox(height: 3),
                Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13.5, color: c.muted, height: 1.3)),
              ]),
            ),
            const SizedBox(width: 8),
            PPIcon(done ? 'check' : 'arrow-right', size: 18, color: done ? c.ok : c.ink2),
          ]),
        ),
      ),
    );
  }
}

/// A small stack of paper on the Next up banner, with the subject on top.
class _PaperStack extends StatelessWidget {
  final String subject;
  final String label;
  const _PaperStack({required this.subject, required this.label});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    Widget line(double w) => Container(height: 7, width: w, margin: const EdgeInsets.only(top: 13), decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(4)));
    return ExcludeSemantics(
      child: SizedBox(
        width: 250,
        height: 168,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned(
            left: 26,
            top: 10,
            child: Transform.rotate(
              angle: .087,
              child: Container(width: 222, height: 150, decoration: BoxDecoration(color: c.paper.withValues(alpha: .72), borderRadius: BorderRadius.circular(12))),
            ),
          ),
          Positioned(
            left: 8,
            top: 6,
            child: Transform.rotate(
              angle: -.052,
              child: Container(
                width: 230,
                height: 152,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: c.paper,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .14), blurRadius: 28, offset: const Offset(0, 8))],
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    if (subject.isNotEmpty) ...[SubjectIcon(subject, size: 16, color: c.ink), const SizedBox(width: 8)],
                    Flexible(
                      child: Text(label,
                          maxLines: 1, overflow: TextOverflow.ellipsis, textScaler: TextScaler.noScaling, style: PPType.body(context, size: 14, weight: FontWeight.w600, height: 1.2)),
                    ),
                  ]),
                  line(190),
                  line(160),
                  line(114),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
