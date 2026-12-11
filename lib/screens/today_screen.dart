import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/local_analytics.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/app_tour.dart';
import '../widgets/atmosphere.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/tearable_boarding_pass.dart';
import '../widgets/topic_map.dart' show MasteryRingPainter;
import '../widgets/brand_details.dart';
import '../widgets/update_ui.dart';
import 'cloud_offline_settings.dart';
import 'note_reader.dart';
import 'practice_session.dart';
import 'settings_screen.dart';

/// Today: greeting, today's plan drawn as a flight path, the next topic as a
/// boarding pass, quick starts and your subjects.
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

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  Map<String, dynamic>? home;
  Map<String, dynamic>? plan;
  Map<String, dynamic>? rec;
  int? mistakes;
  int? dueCards;
  List<Map<String, dynamic>> announcements = [];
  Set<String> dismissed = {};
  String? error;
  int _seenVisit = -1;
  int _seenSubjectsVer = -1;
  int _lastNavIndex = 0;
  int _ticketGen = 0;

  Future<void> _refreshToday() async {
    if (mounted) setState(() => _ticketGen++);
    await _load();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    final api = app.api;
    final prefs = await SharedPreferences.getInstance();
    dismissed = (prefs.getStringList('pp_dismissed_ann') ?? []).toSet();

    // Seed from per-user offline SWR cache immediately for instant first paint.
    if (home == null) {
      final ch = await app.store.readJson('home');
      final cp = await app.store.readJson('study_plan');
      if (mounted && (ch is Map || cp is Map)) {
        setState(() {
          if (ch is Map) home = asMap(ch);
          if (cp is Map) plan = asMap(cp);
        });
      }
    }

    try {
      final tz = DateTime.now().timeZoneOffset.inMinutes;
      final h = asMap(await api.get('/api/home', query: {'tz_offset': '$tz'}));
      app.store.writeJson('home', h);
      if (!mounted) return;
      final totals = asMap(h['totals']);
      final hasHomeDue = totals.containsKey('cards_due');
      setState(() {
        home = h;
        if (hasHomeDue) dueCards = asInt(totals['cards_due']);
        error = null;
      });
      final u = h['user'];
      if (u != null) app.setUser(User.fromJson(u));
    } on ApiException catch (e) {
      if (e.offline || e.status == 502 || e.status == 503 || e.status == 504) {
        final vq = await app.store.readVaultQuestions();
        final la = await app.store.readLocalAttempts();
        if (vq.isNotEmpty) {
          final offHome = LocalAnalytics.buildOfflineHome(vq, la, user: app.user, cachedHome: home);
          final offPlan = LocalAnalytics.buildOfflineStudyPlan(vq, la, cachedPlan: plan);
          final offAn = LocalAnalytics.buildOfflineAnalytics(vq);
          final offDue = await app.store.queryOfflineConcepts(dueOnly: true);
          final recs = asList(offAn['recommendations']).map(asMap).toList();
          if (mounted) {
            setState(() {
              home = offHome;
              plan = offPlan;
              rec = recs.isNotEmpty ? recs.first : null;
              mistakes = asInt(asMap(offAn['kpis'])['mistakes']);
              dueCards = offDue.length;
              error = null;
            });
          }
          return;
        }
      }
      if (mounted && home == null) setState(() => error = e.message);
    }
    // The rest is extra; each part fails quietly.
    _loadPlan(api);
    _loadAnnouncements(api);
    if (!asMap(home?['totals']).containsKey('cards_due')) {
      _loadDueCards(api);
    }
    final homeTotals = asMap(home?['totals']);
    if (mounted && mistakes == null && homeTotals.containsKey('mistakes')) {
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
      if (mounted) {
        setState(() {
          rec = recs.isNotEmpty ? recs.first : null;
          mistakes = m;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadPlan(Api api) async {
    try {
      final p = asMap(await api.get('/api/study-plan'));
      if (mounted) {
        context.read<AppState>().store.writeJson('study_plan', p);
        setState(() => plan = p);
      }
    } catch (_) {}
  }

  Future<void> _loadAnnouncements(Api api) async {
    try {
      final a = asMap(await api.get('/api/announcements'));
      if (mounted) setState(() => announcements = asList(a['announcements']).map(asMap).where((x) => x['active'] != false).toList());
    } catch (_) {}
  }

  Future<void> _loadDueCards(Api api) async {
    try {
      final m = asMap(await api.get('/api/concept-cards', query: {'due_only': 'true', 'my_subjects_only': 'true'}));
      if (mounted) setState(() => dueCards = asInt(m['due_count'], asList(m['cards']).length));
    } catch (_) {}
  }

  Future<void> _startPack(String kind) async {
    void resetTicket() {
      if (mounted) setState(() => _ticketGen++);
    }
    final s = context.read<AppState>();
    if ((s.user?.subjects ?? []).isEmpty) {
      toast(context, 'Pick your IB subjects (SL/HL) first so packs match your syllabus.');
      resetTicket();
      return;
    }
    try {
      final r = asMap(await s.api.post('/api/packs/autofill',
          {'status': kind == 'mistakes' ? 'mistakes' : 'unseen', 'max_marks': 25, 'my_subjects_only': true}));
      final qs = asList(r['questions']).take(10).map((e) => Question(asMap(e))).toList();
      if (!mounted) return;
      if (qs.isEmpty) {
        toast(context, kind == 'mistakes' ? 'No mistakes left. Try unseen questions.' : 'No unseen questions left in your subjects.');
        resetTicket();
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
          page: 1,
          pageSize: 10,
        );
        final qs = asList(local['questions']).map((x) => Question(asMap(x))).toList();
        if (!mounted) return;
        if (qs.isEmpty) {
          toast(context, 'No downloaded questions match. Check Offline downloads.');
          resetTicket();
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
      resetTicket();
    }
  }

  String _greeting(String name) => TodayScreen.greetingForHour(DateTime.now().hour, name);

  String _dateLine() {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final d = DateTime.now();
    return '${days[d.weekday - 1]} ${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
  }

  List<Map<String, dynamic>> get _blocks {
    final p = plan;
    if (p == null || !asBool(p['enabled'])) return [];
    final raw = asList(p['today_schedule']).map(asMap).where((b) => asStr(b['topic']).isNotEmpty).toList();
    // Always keep completed stops on the left and remaining stops in stable order on the right,
    // so the Flight Path progresses left-to-right and NEVER flies past undone stops!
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

  /// "IB Mocks in 46 days" from the plan's exam dates.
  String? get _countdown {
    final days = _examDays;
    if (days == null) return null;
    final label = asStr(plan?['curriculum_mode']) == 'meb_ib' ? 'IB Mocks' : 'IB Exams';
    return days == 0 ? '$label today' : '$label in $days day${days == 1 ? '' : 's'}';
  }

  /// Days to the first exam, for the split-flap board.
  int? get _examDays {
    final p = plan;
    if (p == null || !asBool(p['enabled'])) return null;
    final today = DateTime.now();
    final t0 = DateTime(today.year, today.month, today.day);
    int? best;
    for (final e in asList(p['exam_calendar']).map(asMap)) {
      final d = DateTime.tryParse(asStr(e['exam_date']));
      if (d == null) continue;
      final n = DateTime(d.year, d.month, d.day).difference(t0).inDays;
      if (n < 0) continue;
      if (best == null || n < best) best = n;
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final s = context.watch<AppState>();
    final nav = context.watch<NavController>();
    // Regenerate any partially/fully torn boarding pass whenever the student leaves or returns to Today.
    if (nav.index != _lastNavIndex) {
      final wasToday = _lastNavIndex == 0;
      _lastNavIndex = nav.index;
      if (wasToday || nav.index == 0) {
        _ticketGen++;
      }
    }
    if (nav.index == 0 && nav.visit != _seenVisit) {
      final first = _seenVisit == -1;
      _seenVisit = nav.visit;
      _seenSubjectsVer = s.subjectsVersion;
      if (!first) WidgetsBinding.instance.addPostFrameCallback((_) => _refreshToday());
    } else if (_seenSubjectsVer != -1 && s.subjectsVersion != _seenSubjectsVer) {
      _seenSubjectsVer = s.subjectsVersion;
      WidgetsBinding.instance.addPostFrameCallback((_) => _refreshToday());
    }
    final h = home;
    final streak = asMap(h?['streak']);
    final cards = asList(h?['subject_cards']).map(asMap).toList();
    final ann = announcements.where((a) => !dismissed.contains(asStr(a['id']))).toList();

    final isOffline = s.sync == SyncState.offline || asBool(h?['is_offline_deterministic']);
    final moodLabel = isOffline ? 'Offline' : 'Online';
    final moodDot = isOffline ? c.warn : c.ok;

    final screenW = MediaQuery.sizeOf(context).width;
    final wide = screenW >= 700;
    final children = <Widget>[
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              MonoLabel(_dateLine()),
              GestureDetector(
                onTap: isOffline ? () => openOfflineVaultSettings(context) : null,
                child: FlightMoodPill(label: moodLabel, dotColor: moodDot),
              ),
            ]),
            const SizedBox(height: 4),
            Text(
              _greeting(s.user?.name ?? ''),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PPType.display(context, size: wide ? 28 : 23, weight: FontWeight.w600),
            ),
          ]),
        ),
        if (streak.isNotEmpty) _streakChip(context, c, nav, streak),
      ]),
      const UpdateCard(),
      if (ann.isNotEmpty) ...[
        const SizedBox(height: 12),
        _announcement(context, c, ann.first),
      ],
      const SizedBox(height: 12),
      if (screenW >= 960)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            flex: 11,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _flight(context, c, nav),
              const SizedBox(height: 18),
              if (h == null && error == null) const LoadingView(),
              if (error != null && h == null) MessageView(title: 'Couldn\'t load Today', body: error, actionLabel: 'Try again', onAction: _load),
              if (h != null) _boardingPass(context, c, nav),
            ]),
          ),
          const SizedBox(width: 22),
          Expanded(
            flex: 9,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (h != null) ..._gettingStarted(context, c, nav, s, h, top: false),
              _quick(context, c, nav, s),
              const SizedBox(height: 22),
              SectionHead('Your subjects', action: 'Edit', onAction: () => showSubjectsEditor(context)),
              const SizedBox(height: 10),
              if (h != null && cards.isEmpty)
                Text('Pick your IB subjects to see progress here.', style: PPType.body(context, size: 14, color: c.muted)),
              if (cards.isNotEmpty) _subjectsPanel(context, c, nav, cards),
            ]),
          ),
        ])
      else ...[
        _flight(context, c, nav),
        const SizedBox(height: 12),
        if (h == null && error == null) const LoadingView(),
        if (error != null && h == null) MessageView(title: 'Couldn\'t load Today', body: error, actionLabel: 'Try again', onAction: _load),
        if (h != null) _boardingPass(context, c, nav),
        if (h != null) ..._gettingStarted(context, c, nav, s, h),
        const SizedBox(height: 14),
        _quick(context, c, nav, s),
        const SizedBox(height: 18),
        SectionHead('Your subjects', action: 'Edit', onAction: () => showSubjectsEditor(context)),
        const SizedBox(height: 8),
        if (h != null && cards.isEmpty)
          Text('Pick your IB subjects to see progress here.', style: PPType.body(context, size: 14, color: c.muted)),
        if (cards.isNotEmpty) _subjectsPanel(context, c, nav, cards),
      ],
    ];
    return TickerMode(
      enabled: nav.index == 0,
      child: AtmosphericBackdrop(
        child: PageBody(
          maxWidth: screenW >= 1200 ? 1120 : (screenW >= 960 ? 960 : 680),
          onRefresh: _refreshToday,
          padding: EdgeInsets.fromLTRB(wide ? 36 : 16, wide ? 24 : 14, wide ? 36 : 16, 28),
          children: children,
        ),
      ),
    );
  }

  Widget _streakChip(BuildContext context, PPColors c, NavController nav, Map<String, dynamic> st) {
    final done = asBool(st['today_done']);
    final goal = math.max(1, asInt(st['daily_goal_questions'], 5));
    final today = asInt(st['today_distinct_questions'], asInt(st['today_attempts']));
    final progress = done ? 1.0 : (today / goal).clamp(0.0, 1.0);
    final flame = asStr(st['flame_state'], done ? 'active' : (today > 0 ? 'warning' : 'extinguished'));
    return Semantics(
      button: true,
      label: '${asInt(st['current'])}-day streak',
      excludeSemantics: true,
      child: Material(
        color: c.paper,
        shape: StadiumBorder(side: BorderSide(color: c.line)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => nav.go(3),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 13, 7),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              StreakFlame(state: flame, progress: progress, accent: c.accent, off: c.line2, size: 22),
              const SizedBox(width: 6),
              Text('${asInt(st['current'])}', style: PPType.body(context, size: 14, weight: FontWeight.w600, height: 1.1)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _announcement(BuildContext context, PPColors c, Map<String, dynamic> a) {
    final body = asStr(a['body']);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Container(width: 6, height: 6, decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle)),
        const SizedBox(width: 10),
        Expanded(
          child: GestureDetector(
            onTap: body.isEmpty
                ? null
                : () => showModalBottomSheet(
                      context: context,
                      isScrollControlled: true,
                      showDragHandle: true,
                      builder: (ctx) => SafeArea(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 30),
                          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(asStr(a['title']), style: PPType.display(ctx, size: 20, weight: FontWeight.w600)),
                            const SizedBox(height: 8),
                            Text(body, style: PPType.body(ctx, size: 15)),
                          ]),
                        ),
                      ),
                    ),
            child: Text(asStr(a['title']), maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13.5, color: c.ink2, height: 1.3)),
          ),
        ),
        IconButton(
          tooltip: 'Dismiss',
          onPressed: () async {
            setState(() => dismissed.add(asStr(a['id'])));
            final p = await SharedPreferences.getInstance();
            await p.setStringList('pp_dismissed_ann', dismissed.toList());
          },
          icon: PPIcon('close', size: 16, color: c.muted),
        ),
      ]),
    );
  }

  static String _shortStopCode(Map<String, dynamic> b) {
    final subj = asStr(b['subject']).toLowerCase();
    final topic = asStr(b['topic']).trim();
    String iata;
    if (subj.contains('math')) {
      iata = subj.contains('ai') ? 'MAI' : 'MAA';
    } else if (subj.contains('chem')) {
      iata = 'CHM';
    } else if (subj.contains('phys')) {
      iata = 'PHY';
    } else if (subj.contains('bio')) {
      iata = 'BIO';
    } else if (subj.contains('econ')) {
      iata = 'ECN';
    } else if (subj.contains('psych')) {
      iata = 'PSY';
    } else if (subj.contains('comp')) {
      iata = 'CSC';
    } else {
      final clean = shortSubject(asStr(b['subject'])).replaceAll(RegExp(r'[^A-Za-z]'), '').toUpperCase();
      iata = clean.length >= 3 ? clean.substring(0, 3) : (clean.isEmpty ? 'IB' : clean);
    }
    final codeMatch = RegExp(r'^([A-Za-z]?\d+(?:\.\d+)?)').firstMatch(topic);
    if (codeMatch != null) {
      return '$iata ${codeMatch.group(1)!.toUpperCase()}';
    }
    // No numeric prefix: show crisp 1-word topic snippet without mid-word chopping
    final firstWord = topic.split(RegExp(r'[\s:\-]+')).firstWhere((w) => w.isNotEmpty, orElse: () => iata);
    return firstWord.length <= 7 ? firstWord : '${firstWord.substring(0, 6)}…';
  }

  // ---------- Today's flight ----------
  Widget _flight(BuildContext context, PPColors c, NavController nav) {
    final blocks = _blocks;
    if (plan != null && blocks.isEmpty) {
      return PPCard(
        onTap: () => openStudyPlan(context).then((_) => _load()),
        child: Row(children: [
          SizedBox(width: 44, height: 44, child: CustomPaint(painter: _PlaneMark(c.ink, c.accent))),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Plan your day', style: PPType.body(context, size: 15, weight: FontWeight.w600)),
              Text(asBool(plan!['enabled']) ? 'Set your exam dates to get today\'s topics.' : 'Turn on a study plan to see today\'s topics.',
                  style: PPType.body(context, size: 13, color: c.muted, height: 1.35)),
            ]),
          ),
          PPIcon('chev-right', size: 18, color: c.muted),
        ]),
      );
    }
    if (blocks.isEmpty) return const SizedBox.shrink();
    final done = blocks.where(blockDone).length;
    final nextIndex = blocks.indexWhere((b) => !blockDone(b));
    final countdown = _countdown;
    final compactStops = MediaQuery.sizeOf(context).width < 520 && blocks.length >= 4;
    return PPCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: MonoLabel(
              'Today\'s plan · $done/${blocks.length}',
              size: 10.5,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (countdown != null && _examDays != null) ...[
            const SizedBox(width: 8),
            Semantics(
              label: countdown,
              excludeSemantics: true,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                MonoLabel(asStr(plan?['curriculum_mode']) == 'meb_ib' ? 'Mocks' : 'Exams'),
                const SizedBox(width: 6),
                if (_examDays == 0)
                  const MonoLabel('today')
                else ...[
                  SplitFlap(_examDays!.toString().padLeft(3, ' '), size: 13),
                  const SizedBox(width: 4),
                  MonoLabel(_examDays == 1 ? 'day' : 'days'),
                ],
              ]),
            ),
          ],
        ]),
        const SizedBox(height: 4),
        Semantics(
          label: 'Today\'s plan: $done of ${blocks.length} done',
          child: SizedBox(
            height: 64,
            child: TickerMode(
              enabled: nav.index == 0,
              child: _AnimatedFlightPath(
                stops: blocks.length,
                done: [for (final b in blocks) blockDone(b)],
                todayQuestions: asInt(asMap(home?['streak'])['today_distinct_questions']),
                accent: c.accent,
                ink: c.ink,
                line: c.line2,
                paper: c.paper,
                onAccent: c.onAccent,
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < blocks.length; i++)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () {
                  final b = blocks[i];
                  final act = asStr(b['action_type']).toLowerCase();
                  final subj = asStr(b['subject']);
                  final top = asStr(b['topic']);
                  if (act == 'flashcards') {
                    nav.openFlashcards();
                  } else if (act == 'mistake_drill') {
                    nav.openBank(BankRequest(subject: subj, topic: top, status: 'mistakes', sort: 'weakest'));
                  } else if (act == 'timed_paper2') {
                    nav.openBank(BankRequest(subject: subj, topic: top, paper: 'Paper 2', sort: 'weakest'));
                  } else {
                    nav.openBank(BankRequest(subject: subj, topic: top, sort: 'weakest'));
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                  child: Column(
                    crossAxisAlignment: i == 0
                        ? CrossAxisAlignment.start
                        : (i == blocks.length - 1 ? CrossAxisAlignment.end : CrossAxisAlignment.center),
                    children: [
                      Text(
                        compactStops ? _shortStopCode(blocks[i]) : asStr(blocks[i]['topic']),
                        maxLines: compactStops ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: i == 0 ? TextAlign.left : (i == blocks.length - 1 ? TextAlign.right : TextAlign.center),
                        style: PPType.body(context,
                                size: compactStops ? 11.5 : 12,
                                height: 1.25,
                                weight: i == nextIndex ? FontWeight.w700 : FontWeight.w500,
                                color: blockDone(blocks[i]) ? c.muted : (i == nextIndex ? c.ink : c.ink2))
                            .copyWith(decoration: blockDone(blocks[i]) ? TextDecoration.lineThrough : null),
                      ),
                      Text(
                        blockDone(blocks[i])
                            ? 'done'
                            : (i == nextIndex
                                ? (compactStops ? '${asInt(blocks[i]['allocated_minutes'])}m · next' : 'next · ${asInt(blocks[i]['allocated_minutes'])}m')
                                : '${asInt(blocks[i]['allocated_minutes'])}m'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PPType.body(
                          context,
                          size: 11,
                          weight: i == nextIndex ? FontWeight.w600 : FontWeight.w400,
                          color: i == nextIndex ? c.accent : c.muted,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ]),
      ]),
    );
  }

  // ---------- Next up ----------
  Widget _boardingPass(BuildContext context, PPColors c, NavController nav) {
    final blocks = _blocks;
    final next = blocks.where((b) => !blockDone(b)).toList();
    final r = rec ?? const <String, dynamic>{};
    String topic = '', subject = '', reason = '';
    int minutes = 0;
    if (next.isNotEmpty) {
      topic = asStr(next.first['topic']);
      subject = asStr(next.first['subject']);
      minutes = asInt(next.first['allocated_minutes']);
      reason = asStr(next.first['recommended_action']);
    } else if (rec != null && asStr(r['topic']).isNotEmpty) {
      topic = asStr(r['topic']);
      subject = asStr(r['subject_name'], asStr(r['subject']));
      reason = asStr(r['recommended_activity'], asStr(r['reason']));
    }
    final hasTopic = topic.isNotEmpty;
    // Topic stats: the analytics row for the same topic, if there is one.
    final sameRec = rec != null && asStr(r['topic']) == topic ? r : const <String, dynamic>{};
    final mastery = asDoubleOrNull(sameRec['mastery_pct']);
    final attempted = asInt(sameRec['attempted'], asInt(sameRec['attempts']));
    var level = '';
    final canonSubj = canonicalSubjectName(subject).toLowerCase();
    for (final p in context.read<AppState>().user?.subjects ?? <SubjectPref>[]) {
      if (canonicalSubjectName(p.subject).toLowerCase() == canonSubj) {
        level = p.level;
        break;
      }
    }

    String subjectIata(String s) {
      final low = s.toLowerCase();
      if (low.contains('math')) return low.contains('ai') ? 'MAI' : 'MAA';
      if (low.contains('chem')) return 'CHM';
      if (low.contains('phys')) return 'PHY';
      if (low.contains('bio')) return 'BIO';
      if (low.contains('econ')) return 'ECN';
      if (low.contains('psych')) return 'PSY';
      if (low.contains('politic')) return 'GPO';
      if (low.contains('hist')) return 'HIS';
      if (low.contains('comp')) return 'CSC';
      if (low.contains('geo')) return 'GEO';
      if (low.contains('bus')) return 'BUS';
      final clean = shortSubject(s).replaceAll(RegExp(r'[^A-Za-z]'), '').toUpperCase();
      return clean.length >= 3 ? clean.substring(0, 3) : (clean.isEmpty ? 'IBD' : clean);
    }

    String topicDestCode(String t) {
      final m = RegExp(r'^([A-Za-z]?\d+(?:\.\d+)?)').firstMatch(t.trim());
      if (m != null) return m.group(1)!.toUpperCase();
      return hasTopic ? subjectIata(subject) : 'MIX';
    }

    final originCode = hasTopic ? subjectIata(subject) : 'NOW';
    final destCode = topicDestCode(topic);
    final flightNum = 'PP-${(topic.hashCode.abs() % 890) + 100}';
    final cabin = level.isNotEmpty ? level : 'IB';

    Widget col(String label, String value) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            MonoLabel(label, size: 9.5),
            const SizedBox(height: 2),
            Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.display(context, size: 16, weight: FontWeight.w600)),
          ]),
        );

    void launchPractice() {
      if (hasTopic) {
        nav.openBank(BankRequest(subject: subject, topic: topic, sort: 'weakest'));
      } else {
        _startPack('unseen');
      }
    }

    return TearableBoardingPass(
      key: AppTourTargets.todayNextUp,
      resetGeneration: _ticketGen,
      onTearComplete: launchPractice,
      flightCode: flightNum,
      cabinClass: cabin,
      gateLabel: minutes > 0 ? '${minutes}M SESSION' : 'NEXT UP',
      topContent: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Iconic airplane boarding-pass IATA route strip (ORIGIN ---✈---> DEST)
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Flexible(
                flex: 3,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(originCode, style: PPType.display(context, size: 25, weight: FontWeight.w700)),
                  ),
                  Text(
                    hasTopic ? shortSubject(subject) : 'Study Mix',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PPType.body(context, size: 11.5, color: c.muted, height: 1.15),
                  ),
                ]),
              ),
              Expanded(
                flex: 4,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Container(width: 5, height: 5, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: c.muted, width: 1.2))),
                          Expanded(child: Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 3), color: c.line2)),
                          Transform.rotate(
                            angle: math.pi / 2,
                            child: Icon(Icons.flight_rounded, size: 15, color: c.accent),
                          ),
                          Expanded(child: Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 3), color: c.line2)),
                          Container(width: 5, height: 5, decoration: BoxDecoration(shape: BoxShape.circle, color: c.accent)),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        minutes > 0 ? '${minutes}m session' : 'NEXT UP',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PPType.mono(context, size: 9.0, color: c.muted),
                      ),
                    ],
                  ),
                ),
              ),
              Flexible(
                flex: 3,
                child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(destCode, style: PPType.display(context, size: 25, weight: FontWeight.w700, color: c.accent)),
                  ),
                  Text(
                    hasTopic ? 'TARGET' : 'UNSEEN',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PPType.mono(context, size: 9.0, color: c.muted),
                  ),
                ]),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Mission / Destination title block
          Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(11)),
              alignment: Alignment.center,
              child: hasTopic ? SubjectIcon(subject, size: 22, color: c.ink) : PPIcon('shuffle', size: 20, color: c.ink),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  hasTopic ? topic : 'Unseen questions',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: PPType.display(context, size: 19, weight: FontWeight.w600),
                ),
                if (reason.isNotEmpty && reason != '—') ...[
                  const SizedBox(height: 2),
                  Text(
                    reason,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: PPType.body(context, size: 12.5, color: c.muted, height: 1.3),
                  ),
                ],
              ]),
            ),
          ]),
          if (hasTopic) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.only(top: 10),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line.withValues(alpha: 0.75)))),
              child: Row(children: [
                col('Mastery', mastery == null ? '—' : '${mastery.round()}%'),
                const SizedBox(width: 10),
                col('Tried', attempted > 0 ? '$attempted' : '—'),
                const SizedBox(width: 10),
                col('Est. time', minutes > 0 ? '$minutes min' : '—'),
              ]),
            ),
          ],
        ]),
      ),
      stubContent: Padding(
        padding: const EdgeInsets.fromLTRB(18, 2, 18, 10),
        child: Row(children: [
          Expanded(
            child: PPButton(
              'Start practice',
              kind: BtnKind.primary,
              trailingIcon: 'arrow-right',
              expand: true,
              height: 38,
              onPressed: launchPractice,
            ),
          ),
          if (hasTopic) ...[
            const SizedBox(width: 8),
            PPIconButton('notes', tooltip: 'Open note', size: 38, onPressed: () => nav.openNote(subject: subject, topic: topic)),
          ],
        ]),
      ),
    );
  }

  // ---------- Getting started (first visit; same four tasks as the website) ----------
  List<Widget> _gettingStarted(BuildContext context, PPColors c, NavController nav, AppState s, Map<String, dynamic> h, {bool top = true}) {
    final f = s.onboarding;
    if (asBool(f['hidden'])) return const [];
    final attempted = asInt(asMap(h['totals'])['attempted']);
    final tasks = <(String, String, String, bool, VoidCallback)>[
      ('Pick your subjects', 'So questions and notes match your syllabus', '1 min', (s.user?.subjects ?? []).isNotEmpty, () => showSubjectsEditor(context)),
      ('Answer 3 questions', 'And mark them with the markscheme', '10 min', attempted >= 3, () => nav.openBank(const BankRequest())),
      ('Read one note', 'Start with your weakest topic', '8 min', asBool(f['note']), () => nav.go(2)),
      ('Make your first pack', 'Print it or do it on screen', '3 min', asBool(f['pack']), () => nav.openPacks()),
    ];
    final done = tasks.where((t) => t.$4).length;
    if (done == tasks.length) return const [];
    final card = PPCard(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              MonoLabel('Getting started · $done of ${tasks.length}'),
              const SizedBox(height: 2),
              Text('Your first ten minutes', style: PPType.display(context, size: 18, weight: FontWeight.w600)),
            ]),
          ),
          TextButton(
            onPressed: () => s.setOnboarding({'hidden': true}),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: c.muted),
            child: Text('Hide', style: PPType.body(context, size: 14, color: c.muted)),
          ),
        ]),
        const SizedBox(height: 4),
        Padding(padding: const EdgeInsets.only(right: 8, bottom: 8), child: RunwayProgress(done: done, total: tasks.length)),
        for (final t in tasks)
          Semantics(
            button: !t.$4,
            label: '${t.$1}, ${t.$4 ? 'done' : 'to do, about ${t.$3}'}',
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: t.$4 ? null : t.$5,
              child: Container(
                constraints: const BoxConstraints(minHeight: 56),
                padding: const EdgeInsets.fromLTRB(0, 8, 8, 8),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
                child: Row(children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: t.$4 ? c.ok : Colors.transparent,
                      border: Border.all(color: t.$4 ? c.ok : c.line2, width: 1.6),
                    ),
                    child: t.$4 ? Icon(Icons.check_rounded, size: 16, color: c.dark ? c.bg : Colors.white) : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t.$1,
                          style: PPType.body(context,
                              size: 15, weight: FontWeight.w600, height: 1.3, color: t.$4 ? c.muted : c.ink)),
                      if (!t.$4) Text(t.$2, style: PPType.body(context, size: 13, color: c.muted, height: 1.3)),
                    ]),
                  ),
                  if (!t.$4) ...[
                    Text(t.$3, style: PPType.mono(context, size: 11, color: c.muted)),
                    const SizedBox(width: 6),
                    PPIcon('chev-right', size: 16, color: c.muted),
                  ],
                ]),
              ),
            ),
          ),
      ]),
    );
    return top ? [const SizedBox(height: 18), card] : [card, const SizedBox(height: 22)];
  }

  // ---------- Quick starts ----------
  Widget _quick(BuildContext context, PPColors c, NavController nav, AppState s) {
    final last = s.lastNote;
    Widget tile(String icon, String title, String sub, VoidCallback onTap) => Expanded(
          child: PPCard(
            radius: 16,
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
            onTap: onTap,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              PPIcon(icon, size: 20, color: c.ink),
              const SizedBox(height: 8),
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13, weight: FontWeight.w600, height: 1.25)),
              const SizedBox(height: 4),
              MonoLabel(sub, size: 10),
            ]),
          ),
        );
    return Row(key: AppTourTargets.todayQuickActions, children: [
      tile('refresh', 'Mistake drill', mistakes == null ? '—' : '$mistakes to redo', () => _startPack('mistakes')),
      const SizedBox(width: 10),
      tile('cards', 'Flashcards', dueCards == null ? 'Review' : (dueCards == 0 ? 'None due' : '$dueCards due'), nav.openFlashcards),
      const SizedBox(width: 10),
      last.isEmpty
          ? tile('notes', 'Notes', 'Browse', () => nav.go(2))
          : tile('notes', 'Keep reading', asStr(last['code'], asStr(last['title'])).isEmpty ? 'Note' : asStr(last['code'], 'Note'), () {
              final raw = asMap(last['raw']);
              if (raw.isEmpty) {
                nav.openNote(id: asInt(last['id']));
              } else {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => NoteReader(note: Note(raw))));
              }
            }),
    ]);
  }

  /// Your subjects as one compact list: ring, progress in words, today's focus,
  /// tap to practise, notes button. Uses far less space than the old tiles.
  Widget _subjectsPanel(BuildContext context, PPColors c, NavController nav, List<Map<String, dynamic>> cards) {
    final focus = <String, String>{};
    for (final b in _blocks) {
      if (blockDone(b)) continue;
      final cs = canonicalSubjectName(asStr(b['subject'])).toLowerCase();
      if (cs.isNotEmpty) focus.putIfAbsent(cs, () => asStr(b['topic']));
    }
    final rows = <Widget>[];
    for (var i = 0; i < cards.length; i++) {
      final card = cards[i];
      final subject = asStr(card['subject'], asStr(card['subject_name']));
      final level = asStr(card['level']);
      final att = asInt(card['attempted']);
      final tot = asInt(card['total_questions']);
      final mis = asInt(card['mistakes']);
      final pct = att > 0 ? asDoubleOrNull(card['mastery_pct']) : null;
      final f = focus[canonicalSubjectName(subject).toLowerCase()] ?? '';
      final name = '${shortSubject(subject)}${level.isNotEmpty ? ' $level' : ''}';
      final line = att == 0
          ? (tot > 0 ? 'Not started · $tot questions' : 'Not started')
          : '$att${tot > 0 ? ' of $tot' : ''} tried${mis > 0 ? ' · $mis to redo' : ''}';
      rows.add(Semantics(
        button: true,
        label: '$name, ${pct == null ? 'not started' : '${pct.round()}% mastery'}, $line${f.isNotEmpty ? ', today: $f' : ''}. Practise.',
        excludeSemantics: true,
        child: InkWell(
          onTap: () => nav.openBank(BankRequest(subject: subject)),
          child: Container(
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
            decoration: BoxDecoration(border: i == 0 ? null : Border(top: BorderSide(color: c.line))),
            child: Row(children: [
              SizedBox(
                width: 44,
                height: 44,
                child: Stack(alignment: Alignment.center, children: [
                  CustomPaint(size: const Size(44, 44), painter: MasteryRingPainter(pct == null ? null : pct / 100, c.accent, c.line, label: false)),
                  SubjectIcon(subject, size: 18, color: c.ink),
                ]),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.25))),
                    const SizedBox(width: 8),
                    Text(pct == null ? '—' : '${pct.round()}%', style: PPType.body(context, size: 14, weight: FontWeight.w600, color: c.accent, height: 1.25)),
                  ]),
                  Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 12.5, color: c.muted, height: 1.3)),
                  if (f.isNotEmpty)
                    Text('Today: $f', maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 12.5, color: c.ink2, height: 1.3)),
                ]),
              ),
              IconButton(
                tooltip: 'Notes for ${shortSubject(subject)}',
                onPressed: () => nav.openNote(subject: subject),
                icon: PPIcon('notes', size: 19, color: c.muted),
              ),
            ]),
          ),
        ),
      ));
    }
    return PPCard(radius: 16, padding: EdgeInsets.zero, child: Column(children: rows));
  }
}

/// Today's plan as a dotted flight path: done stops filled, the plane heading to the next one.
class _AnimatedFlightPath extends StatefulWidget {
  final int stops;
  final List<bool> done;
  final int todayQuestions;
  final Color accent, ink, line, paper, onAccent;
  const _AnimatedFlightPath({
    required this.stops,
    required this.done,
    required this.todayQuestions,
    required this.accent,
    required this.ink,
    required this.line,
    required this.paper,
    required this.onAccent,
  });

  @override
  State<_AnimatedFlightPath> createState() => _AnimatedFlightPathState();
}

class _AnimatedFlightPathState extends State<_AnimatedFlightPath> with TickerProviderStateMixin {
  late final AnimationController _ambient = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3600),
  )..repeat();

  late final AnimationController _flight = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1050),
  );
  late Animation<double> _progressAnim;
  double _currentFrac = 0.0;

  double _targetFraction(int stops, List<bool> done, int todayQ) {
    final n = math.max(stops, 1);
    final doneCount = done.where((x) => x).length;
    if (doneCount >= n) return 1.0;
    if (n == 1) {
      return (0.28 + (todayQ.clamp(0, 5) / 5.0) * 0.52).clamp(0.28, 0.86);
    }
    final seg = 1.0 / (n - 1);
    // Count contiguous leading completed stops so the plane NEVER jumps over an undone stop!
    final firstUndone = done.indexWhere((x) => !x);
    final completedPrefix = firstUndone < 0 ? n : firstUndone;
    final legBoost = (todayQ.clamp(0, 5) / 5.0) * 0.24;
    if (completedPrefix <= 0) {
      // 0 leading stops done: stay right near takeoff approaching stop 0 (never past stop 1)
      return (seg * (0.14 + legBoost * 0.6)).clamp(0.04, seg * 0.48);
    }
    // k leading stops done (0..k-1): glide cleanly between stop k-1 and next stop k!
    final legStart = ((completedPrefix - 1) * seg).clamp(0.0, 0.96);
    final legEnd = math.max(legStart, math.min(0.96, completedPrefix * seg - 0.03));
    return (legStart + seg * (0.36 + legBoost)).clamp(legStart, legEnd);
  }

  @override
  void initState() {
    super.initState();
    final target = _targetFraction(widget.stops, widget.done, widget.todayQuestions);
    _progressAnim = Tween<double>(begin: 0.0, end: target).animate(
      CurvedAnimation(parent: _flight, curve: Curves.easeOutCubic),
    )..addListener(() => _currentFrac = _progressAnim.value);
    _flight.forward(from: 0.0);
  }

  @override
  void didUpdateWidget(covariant _AnimatedFlightPath oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _targetFraction(widget.stops, widget.done, widget.todayQuestions);
    if ((next - _progressAnim.value).abs() > 0.005 || oldWidget.stops != widget.stops) {
      _progressAnim = Tween<double>(begin: _currentFrac, end: next).animate(
        CurvedAnimation(parent: _flight, curve: Curves.easeOutCubic),
      )..addListener(() => _currentFrac = _progressAnim.value);
      _flight.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _ambient.dispose();
    _flight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: Listenable.merge([_ambient, _flight]),
        builder: (_, __) => CustomPaint(
          painter: FlightPathPainter(
            stops: widget.stops,
            done: widget.done,
            accent: widget.accent,
            ink: widget.ink,
            line: widget.line,
            paper: widget.paper,
            onAccent: widget.onAccent,
            progressFraction: _progressAnim.value,
            phase: _ambient.value,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class FlightPathPainter extends CustomPainter {
  final int stops;
  final List<bool> done;
  final Color accent, ink, line, paper, onAccent;
  final double? progressFraction;
  final double phase;
  FlightPathPainter({
    required this.stops,
    required this.done,
    required this.accent,
    required this.ink,
    required this.line,
    required this.paper,
    required this.onAccent,
    this.progressFraction,
    this.phase = 0.0,
  });

  List<Offset> _points(Size size) {
    const pad = 14.0;
    final n = math.max(stops, 1);
    if (n == 1) {
      return [
        Offset(pad, size.height * 0.72),
        Offset(size.width - pad, size.height * 0.30),
      ];
    }
    final pts = <Offset>[];
    for (var i = 0; i < n; i++) {
      final t = i / (n - 1);
      final x = pad + t * (size.width - 2 * pad);
      // Climbs from bottom-left to top-right with a gentle wave.
      final y = size.height * 0.74 - t * size.height * 0.48 + math.sin(t * math.pi * 2) * size.height * 0.1;
      pts.add(Offset(x, y));
    }
    return pts;
  }

  Path _smooth(List<Offset> p) {
    final path = Path()..moveTo(p.first.dx, p.first.dy);
    for (var i = 0; i < p.length - 1; i++) {
      final p0 = i == 0 ? p[i] : p[i - 1];
      final p1 = p[i];
      final p2 = p[i + 1];
      final p3 = i + 2 < p.length ? p[i + 2] : p2;
      final c1 = p1 + (p2 - p0) / 6;
      final c2 = p2 - (p3 - p1) / 6;
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 28 || size.height <= 0) return;
    final pts = _points(size);
    if (pts.length < 2) return;
    final path = _smooth(pts);
    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty || metrics.first.length <= 0) return;
    final metric = metrics.first;
    final total = metric.length;

    // Animated flowing dotted route (glides gently forward along the flight path).
    final dashPeriod = 9.0;
    final dashShift = (phase * dashPeriod * 2) % dashPeriod;
    final dotPaint = Paint()
      ..color = line
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    for (double d = dashShift; d < total; d += dashPeriod) {
      canvas.drawPath(metric.extractPath(d, math.min(d + 2.4, total)), dotPaint);
    }

    // Smooth animated plane position along the path.
    final doneCount = done.where((x) => x).length;
    double planeAt;
    if (progressFraction != null) {
      planeAt = total * progressFraction!.clamp(0.0, 1.0);
    } else if (doneCount >= math.max(stops, 1)) {
      planeAt = total;
    } else {
      final segLen = total / (pts.length - 1);
      final firstUndone = done.indexWhere((x) => !x);
      final completedPrefix = firstUndone < 0 ? stops : firstUndone;
      planeAt = completedPrefix <= 0
          ? segLen * 0.20
          : (segLen * (completedPrefix - 1) + segLen * 0.50).clamp(0.0, math.max(0.0, segLen * completedPrefix - 4.0));
    }
    // Gentle forward-glide breathing when actively en-route.
    if (doneCount < math.max(stops, 1) && total > 0) {
      planeAt = (planeAt + math.sin(phase * math.pi * 2) * 3.0).clamp(0.0, total);
    }

    // Soft glowing contrail under completed route.
    final activePath = metric.extractPath(0, planeAt);
    canvas.drawPath(
      activePath,
      Paint()
        ..color = accent.withValues(alpha: 0.22)
        ..strokeWidth = 6.5
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );
    canvas.drawPath(
      activePath,
      Paint()
        ..color = accent
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );

    // Stops (with expanding radar pulse on active "next up" beacon).
    final stopPts = stops == 1 ? [pts.last] : pts;
    final nextIdx = done.indexWhere((x) => !x);
    for (var i = 0; i < stopPts.length; i++) {
      final isDone = i < done.length && done[i];
      if (isDone) {
        canvas.drawCircle(stopPts[i], 9, Paint()..color = accent);
        final tick = Path()
          ..moveTo(stopPts[i].dx - 4, stopPts[i].dy + 0.5)
          ..lineTo(stopPts[i].dx - 1, stopPts[i].dy + 3.5)
          ..lineTo(stopPts[i].dx + 4, stopPts[i].dy - 2.5);
        canvas.drawPath(
            tick,
            Paint()
              ..color = onAccent
              ..strokeWidth = 2
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round);
      } else {
        if (i == nextIdx) {
          final pulse = (phase * 1.4) % 1.0;
          final pulseR = 8.0 + pulse * 10.0;
          final pulseAlpha = (1.0 - pulse) * 0.38;
          canvas.drawCircle(
            stopPts[i],
            pulseR,
            Paint()
              ..color = accent.withValues(alpha: pulseAlpha)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.8,
          );
        }
        canvas.drawCircle(stopPts[i], 8, Paint()..color = paper);
        canvas.drawCircle(
            stopPts[i],
            8,
            Paint()
              ..color = i == nextIdx ? accent : line
              ..strokeWidth = i == nextIdx ? 2.5 : 2
              ..style = PaintingStyle.stroke);
      }
    }

    // The paper plane, gliding smoothly with nose aligned to tangent + soft halo.
    if (doneCount < math.max(stops, 1)) {
      final tan = metric.getTangentForOffset(planeAt);
      if (tan != null) {
        final bob = math.sin(phase * math.pi * 4) * 1.4;
        canvas.save();
        canvas.translate(tan.position.dx, tan.position.dy + bob);
        // Subtle luminous halo under plane
        canvas.drawCircle(Offset.zero, 11, Paint()..color = accent.withValues(alpha: 0.14));
        // The mark's nose points up-right (about -43°); turn it to follow the path.
        canvas.rotate(-tan.angle + 0.75);
        canvas.scale(0.42);
        canvas.translate(-32, -32);
        canvas.drawPath(Path()
          ..moveTo(5, 29)
          ..lineTo(59, 7)
          ..lineTo(33, 38)
          ..close(), Paint()..color = ink);
        canvas.drawPath(Path()
          ..moveTo(33, 38)
          ..lineTo(59, 7)
          ..lineTo(39, 58)
          ..close(), Paint()..color = accent);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(covariant FlightPathPainter old) =>
      old.stops != stops ||
      old.done.toString() != done.toString() ||
      old.progressFraction != progressFraction ||
      old.phase != phase ||
      old.accent != accent ||
      old.line != line ||
      old.onAccent != onAccent ||
      old.ink != ink ||
      old.paper != paper;
}

class _PlaneMark extends CustomPainter {
  final Color ink, accent;
  _PlaneMark(this.ink, this.accent);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64);
    canvas.drawPath(Path()
      ..moveTo(5, 29)
      ..lineTo(59, 7)
      ..lineTo(33, 38)
      ..close(), Paint()..color = ink);
    canvas.drawPath(Path()
      ..moveTo(33, 38)
      ..lineTo(59, 7)
      ..lineTo(39, 58)
      ..close(), Paint()..color = accent);
  }

  @override
  bool shouldRepaint(covariant _PlaneMark old) => old.ink != ink || old.accent != accent;
}

/// Edit "My IB subjects" with SL/HL per canonical subject (PATCH /api/auth/subjects).
Future<void> showSubjectsEditor(BuildContext context) async {
  final s = context.read<AppState>();
  final rawChoices = <String>[];
  try {
    final b = asMap(await s.api.get('/api/bootstrap'));
    rawChoices.addAll(asList(b['subject_choices']).map((e) => '$e'));
  } catch (_) {}
  // Deduplicate legacy / "(First Assessment 2025)" / trailing HL-SL duplicates into clean canonical IB subjects.
  final draft = <String, String>{};
  for (final p in s.user?.subjects ?? <SubjectPref>[]) {
    final canon = canonicalSubjectName(p.subject);
    if (canon.isEmpty) continue;
    var lvl = p.level.trim().toUpperCase();
    if (lvl != 'HL' && lvl != 'SL') {
      final m = RegExp(r'\s+(HL|SL)\s*$', caseSensitive: false).firstMatch(p.subject.trim());
      lvl = m != null ? m.group(1)!.toUpperCase() : 'HL';
    }
    draft[canon] = lvl;
  }
  final choices = dedupeCanonicalSubjects([...rawChoices, ...draft.keys])
    ..sort((a, b) => a.replaceFirst(RegExp(r'^IB\s+'), '').compareTo(b.replaceFirst(RegExp(r'^IB\s+'), '')));
  if (!context.mounted) return;
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
      final c = PPColors.of(ctx);
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.8,
        builder: (ctx, scroll) => Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(children: [
              Expanded(child: Text('My IB subjects', style: PPType.display(ctx, size: 22))),
              PPButton('Save', kind: BtnKind.primary, height: 38, onPressed: () async {
                try {
                  final r = asMap(await s.api.patch('/api/auth/subjects', {
                    'subjects': draft.entries.map((e) => {'subject': e.key, 'level': e.value}).toList(),
                  }));
                  if (r['user'] != null) s.setUser(User.fromJson(r['user']));
                  if (ctx.mounted) Navigator.pop(ctx);
                } on ApiException catch (e) {
                  if (ctx.mounted) toast(ctx, e.message);
                }
              }),
            ]),
          ),
          Expanded(
            child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 30), children: [
              if (choices.isEmpty) Text('Couldn\'t load the subject list.', style: PPType.body(ctx, color: c.muted)),
              for (final subj in choices)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
                  child: Row(children: [
                    SubjectIcon(subj, size: 22, color: draft.containsKey(subj) ? c.ink : c.sl),
                    const SizedBox(width: 12),
                    Expanded(child: Text(subj.replaceFirst(RegExp(r'^IB\s+'), ''), style: PPType.body(ctx, weight: FontWeight.w500))),
                    Segmented<String>(
                      dense: true,
                      options: const [('', 'Off'), ('SL', 'SL'), ('HL', 'HL')],
                      value: draft[subj] ?? '',
                      onChanged: (v) => setSt(() {
                        if (v.isEmpty) {
                          draft.remove(subj);
                        } else {
                          draft[subj] = v;
                        }
                      }),
                    ),
                  ]),
                ),
            ]),
          ),
        ]),
      );
    }),
  );
}
