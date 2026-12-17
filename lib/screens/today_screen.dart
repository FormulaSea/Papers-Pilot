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
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/app_tour.dart';
import '../widgets/atmosphere.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/brand_details.dart';
import '../widgets/subject_art.dart';
import '../widgets/update_ui.dart';
import '../widgets/glass.dart';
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
  int _loadGen = 0;

  Future<void> _refreshToday() async {
    if (mounted) setState(() => _ticketGen++);
    await _load();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    if (!mounted) return;
    final myGen = ++_loadGen;
    final app = context.read<AppState>();
    final api = app.api;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || myGen != _loadGen) return;
    dismissed = (prefs.getStringList('pp_dismissed_ann') ?? []).toSet();

    // Seed from per-user offline SWR cache immediately for instant first paint.
    if (home == null) {
      final ch = await app.store.readJson('home');
      final cp = await app.store.readJson('study_plan');
      if (mounted && myGen == _loadGen && (ch is Map || cp is Map)) {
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
      if (!mounted || myGen != _loadGen) return;
      final totals = asMap(h['totals']);
      // Same count as the Cards screen, web and iOS: exam cards first, old concept cards as fallback.
      final dueKey = totals.containsKey('exam_cards_due') ? 'exam_cards_due' : 'cards_due';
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
          final offPlan = LocalAnalytics.buildOfflineStudyPlan(vq, la, cachedPlan: plan);
          final offAn = LocalAnalytics.buildOfflineAnalytics(vq);
          final offDue = await app.store.queryOfflineConcepts(dueOnly: true);
          final recs = asList(offAn['recommendations']).map(asMap).toList();
          if (mounted && myGen == _loadGen) {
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
      if (mounted && myGen == _loadGen && home == null) setState(() => error = e.message);
    }
    if (!mounted || myGen != _loadGen) return;
    // The rest is extra; each part fails quietly.
    _loadPlan(api, myGen);
    _loadAnnouncements(api, myGen);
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
        setState(() => announcements = asList(a['announcements']).map(asMap).where((x) => x['active'] != false).toList());
      }
    } catch (_) {}
  }

  Future<void> _loadDueCards(Api api, int gen) async {
    try {
      final m = asMap(await api.get('/api/concept-cards', query: {'due_only': 'true', 'my_subjects_only': 'true'}));
      if (mounted && gen == _loadGen) setState(() => dueCards = asInt(m['due_count'], asList(m['cards']).length));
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

  String _dateLine() {
    const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    final d = DateTime.now();
    return '${days[d.weekday - 1]} ${d.day} ${months[d.month - 1]}';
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
    context.select<AppState, (int, bool, String?, int, bool, bool, bool, int, int, String, Map<String, dynamic>)>(
      (s) => (
        s.subjectsVersion,
        s.sync == SyncState.offline,
        s.user?.name,
        s.user?.subjects.length ?? 0,
        asBool(s.onboarding['hidden']),
        asBool(s.onboarding['note']),
        asBool(s.onboarding['pack']),
        asInt(s.lastNote['id']),
        asInt(s.lastNote['page']),
        asStr(s.lastNote['title']),
        // identity: rememberNote replaces the map, so any field the tile reads (code, raw) triggers a rebuild
        s.lastNote,
      ),
    );
    final s = context.read<AppState>();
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
    final ann = announcements.where((a) => !dismissed.contains(asStr(a['id']))).toList();

    final isOffline = s.sync == SyncState.offline || asBool(h?['is_offline_deterministic']);
    final moodLabel = isOffline ? 'Offline' : 'Online';
    final moodDot = isOffline ? c.warn : c.ok;

    final screenW = MediaQuery.sizeOf(context).width;
    final wide = screenW >= 700;
    final subjN = (s.user?.subjects ?? const <SubjectPref>[]).length;
    final weekQ = asList(h?['calendar']).map(asMap).toList().reversed.take(7).fold<int>(0, (a, d) => a + asInt(d['count']));
    final header = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            MonoLabel(_dateLine()),
            GestureDetector(
              onTap: isOffline ? () => openOfflineVaultSettings(context) : null,
              child: FlightMoodPill(label: moodLabel, dotColor: moodDot),
            ),
          ]),
          const SizedBox(height: 6),
          Text(
            'Welcome, ${(s.user?.name ?? '').split(' ').first}'.trim().replaceAll(RegExp(r',$'), ''),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: PPType.display(context, size: wide ? 34 : 30, weight: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          Text(
            '$subjN subject${subjN == 1 ? '' : 's'} · $weekQ tried this week',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: PPType.body(context, size: 13, color: c.muted),
          ),
        ]),
      ),
      if (streak.isNotEmpty) _streakChip(context, c, nav, streak),
    ]);
    final subjectsHead = SectionHead('Your subjects', action: 'Edit', onAction: () => showSubjectsEditor(context));
    final noSubjects = Text('Pick your IB subjects to see progress here.', style: PPType.body(context, size: 14, color: c.muted));
    final children = <Widget>[
      header,
      const UpdateCard(),
      if (ann.isNotEmpty) ...[
        const SizedBox(height: 12),
        _announcement(context, c, ann.first),
      ],
      const SizedBox(height: 14),
      if (screenW >= 960)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            flex: 12,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (h == null && error == null) const LoadingView(),
              if (error != null && h == null) MessageView(title: 'Couldn\'t load Today', body: error, actionLabel: 'Try again', onAction: _load),
              if (h != null) _nextUp(context, c, nav, wide: true),
              const SizedBox(height: 14),
              _quick(context, c, nav, s),
              const SizedBox(height: 20),
              subjectsHead,
              const SizedBox(height: 10),
              if (h != null && cards.isEmpty) noSubjects,
              if (cards.isNotEmpty) _subjectsPanel(context, c, nav, cards, grid: true),
            ]),
          ),
          const SizedBox(width: 20),
          Expanded(
            flex: 5,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (streak.isNotEmpty) ...[_streakCard(context, c, streak), const SizedBox(height: 12)],
              _flight(context, c, nav),
              const SizedBox(height: 12),
              if (h != null) ..._gettingStarted(context, c, nav, s, h, top: false),
            ]),
          ),
        ])
      else ...[
        if (h == null && error == null) const LoadingView(),
        if (error != null && h == null) MessageView(title: 'Couldn\'t load Today', body: error, actionLabel: 'Try again', onAction: _load),
        if (h != null) _nextUp(context, c, nav, wide: screenW >= 640),
        const SizedBox(height: 12),
        _quick(context, c, nav, s),
        if (streak.isNotEmpty) ...[const SizedBox(height: 12), _streakCard(context, c, streak)],
        const SizedBox(height: 12),
        _flight(context, c, nav),
        if (h != null) ..._gettingStarted(context, c, nav, s, h),
        const SizedBox(height: 20),
        subjectsHead,
        const SizedBox(height: 10),
        if (h != null && cards.isEmpty) noSubjects,
        if (cards.isNotEmpty) _subjectsPanel(context, c, nav, cards, grid: wide),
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
      child: PPGlass(
        child: Material(
        type: MaterialType.transparency,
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
                : () => PPSheet.show<void>(
                      context,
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

  // ---------- Next up (the website's card: subject banner with a stack of paper) ----------
  ({String topic, String subject, String reason, int minutes}) _next() {
    final next = _blocks.where((b) => !blockDone(b)).toList();
    final r = rec ?? const <String, dynamic>{};
    if (next.isNotEmpty) {
      return (
        topic: asStr(next.first['topic']),
        subject: asStr(next.first['subject']),
        reason: asStr(next.first['recommended_action']),
        minutes: asInt(next.first['allocated_minutes']),
      );
    }
    if (rec != null && asStr(r['topic']).isNotEmpty) {
      return (
        topic: asStr(r['topic']),
        subject: asStr(r['subject_name'], asStr(r['subject'])),
        reason: asStr(r['recommended_activity'], asStr(r['reason'])),
        minutes: 0,
      );
    }
    return (topic: '', subject: '', reason: '', minutes: 0);
  }

  Widget _nextUp(BuildContext context, PPColors c, NavController nav, {bool wide = false}) {
    final n = _next();
    final hasTopic = n.topic.isNotEmpty;
    final firstSubject = (context.read<AppState>().user?.subjects ?? const <SubjectPref>[]).map((e) => e.subject).firstOrNull ?? '';
    final subject = hasTopic ? n.subject : firstSubject;
    final name = subject.isEmpty ? '' : shortSubject(subject);
    void launch() {
      if (hasTopic) {
        nav.openBank(BankRequest(subject: n.subject, topic: n.topic, sort: 'weakest'));
      } else {
        _startPack('unseen');
      }
    }

    final artStack = Stack(fit: StackFit.expand, children: [
      SubjectBanner(subject: subject.isEmpty ? 'default' : subject, artOpacity: .55, fade: !wide),
      Center(child: _PaperStack(subject: subject, label: name.isEmpty ? 'Your subjects' : name)),
    ]);
    final art = wide ? artStack : SizedBox(height: 150, child: artStack);
    final reason = n.reason.isNotEmpty && n.reason != '—'
        ? n.reason
        : (hasTopic ? 'Your next topic. A pack of 3 keeps the streak alive.' : 'Picked from your subjects. Finishing a pack of 3 or more keeps your streak alive.');
    final text = Padding(
      padding: EdgeInsets.fromLTRB(18, wide ? 22 : 4, 18, 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('NEXT UP${name.isNotEmpty ? ' · ${name.toUpperCase()}' : ''}${n.minutes > 0 ? ' · ${n.minutes} MIN' : ''}',
            maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.mono(context, size: 10.5, color: c.accent).copyWith(letterSpacing: .8)),
        const SizedBox(height: 6),
        Text(hasTopic ? n.topic : 'A fresh set of unseen questions',
            maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.display(context, size: wide ? 26 : 22, weight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(reason, maxLines: 3, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 14, color: c.muted, height: 1.45)),
        const SizedBox(height: 14),
        Wrap(spacing: 14, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          IntrinsicWidth(child: PPButton('Start', kind: BtnKind.primary, trailingIcon: 'arrow-right', height: 46, onPressed: launch)),
          TextButton(
            onPressed: () => hasTopic ? nav.openNote(subject: n.subject, topic: n.topic) : nav.go(2),
            style: TextButton.styleFrom(foregroundColor: c.ink, minimumSize: const Size(48, 44)),
            child: Text('Revision notes', style: PPType.body(context, size: 14, weight: FontWeight.w500).copyWith(decoration: TextDecoration.underline)),
          ),
        ]),
      ]),
    );
    return Material(
      key: AppTourTargets.todayNextUp,
      color: c.paper,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26), side: BorderSide(color: c.line)),
      child: wide
          ? ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 270),
              child: IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: text),
                  SizedBox(width: 280, child: art),
                ]),
              ),
            )
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [art, text]),
    );
  }

  /// The week as seven dots: filled when you studied that day, a ring on today.
  Widget _streakCard(BuildContext context, PPColors c, Map<String, dynamic> st) {
    final cal = asList(home?['calendar']).map(asMap).toList();
    final last = cal.length > 7 ? cal.sublist(cal.length - 7) : cal;
    final goal = math.max(1, asInt(st['daily_goal_questions'], 5));
    final today = asInt(st['today_distinct_questions'], asInt(st['today_attempts']));
    const names = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    final days = <Widget>[];
    for (var i = 0; i < last.length; i++) {
      final d = DateTime.tryParse(asStr(last[i]['date']));
      final isToday = i == last.length - 1;
      final on = asInt(last[i]['count']) > 0 || asBool(last[i]['pack_completed']);
      days.add(Column(mainAxisSize: MainAxisSize.min, children: [
        Text(d == null ? '' : names[d.weekday - 1], style: PPType.body(context, size: 10.5, weight: FontWeight.w500, color: c.muted)),
        const SizedBox(height: 5),
        Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: on && !isToday ? c.accent : Colors.transparent,
            border: isToday ? Border.all(color: c.ink, width: 2) : (on ? null : Border.all(color: c.line2, width: 1.5)),
          ),
          alignment: Alignment.center,
          child: isToday
              ? Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: on ? c.accent : c.line2))
              : (on ? PPIcon('check', size: 12, color: c.onAccent, stroke: 3) : null),
        ),
      ]));
    }
    return Semantics(
      label: '${asInt(st['current'])}-day streak, $today of $goal questions today',
      excludeSemantics: true,
      child: PPCard(
        radius: 22,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('Streak · ${asInt(st['current'])} day${asInt(st['current']) == 1 ? '' : 's'}', style: PPType.body(context, size: 16, weight: FontWeight.w600))),
            Text('${math.min(today, goal)} OF $goal TODAY', style: PPType.mono(context, size: 10, color: c.accent).copyWith(letterSpacing: .8)),
          ]),
          if (days.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: days),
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

  // ---------- Quick starts: three small cards with a number, like the website ----------
  Widget _quick(BuildContext context, PPColors c, NavController nav, AppState s) {
    final last = s.lastNote;
    Widget tile(String label, String value, String action, Widget art, VoidCallback onTap) => Expanded(
          child: Semantics(
            button: true,
            label: '$label $value, $action',
            excludeSemantics: true,
            child: PPCard(
              radius: 18,
              padding: const EdgeInsets.fromLTRB(12, 12, 10, 10),
              onTap: onTap,
              child: Stack(children: [
                Positioned(right: 0, top: 0, child: art),
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 11.5, weight: FontWeight.w500, color: c.muted)),
                  const SizedBox(height: 2),
                  Text(value, style: PPType.display(context, size: 26, weight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text('$action →', maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 11.5, weight: FontWeight.w500)),
                ]),
              ]),
            ),
          ),
        );
    return Row(key: AppTourTargets.todayQuickActions, children: [
      tile('Mistakes', mistakes == null ? '–' : '$mistakes', 'Redo them', _MiniArt.mistakes(c), () => _startPack('mistakes')),
      const SizedBox(width: 8),
      tile('Cards', dueCards == null ? '–' : '$dueCards', dueCards == 0 ? 'Learn new' : 'Review', _MiniArt.cards(c), nav.openFlashcards),
      const SizedBox(width: 8),
      last.isEmpty
          ? tile('Notes', '–', 'Browse', _MiniArt.note(c), () => nav.go(2))
          : tile('Notes', asStr(last['code'], '1'), 'Resume', _MiniArt.note(c), () {
              final raw = asMap(last['raw']);
              if (raw.isEmpty) {
                nav.openNote(id: asInt(last['id']));
              } else {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => NoteReader(note: Note(raw))));
              }
            }),
    ]);
  }

  /// Your subjects as cards with their banners; a row that scrolls on phones, a grid on tablets.
  Widget _subjectsPanel(BuildContext context, PPColors c, NavController nav, List<Map<String, dynamic>> cards, {bool grid = false}) {
    Widget tile(Map<String, dynamic> card) {
      final subject = asStr(card['subject'], asStr(card['subject_name']));
      final level = asStr(card['level']);
      final att = asInt(card['attempted']);
      final tot = asInt(card['total_questions']);
      final pct = att > 0 ? (asDoubleOrNull(card['mastery_pct']) ?? 0) : 0.0;
      final tone = subjectTone(subject, dark: c.dark);
      return Semantics(
        button: true,
        label: '${shortSubject(subject)} $level, ${att == 0 ? 'not started' : '${pct.round()}% mastery'}. Practise.',
        excludeSemantics: true,
        child: PPPressable(
          child: Material(
            color: c.paper,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: c.line)),
            child: InkWell(
              onTap: () => nav.openBank(BankRequest(subject: subject)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SubjectBanner(subject: subject, height: grid ? 96 : 72),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      SubjectIcon(subject, size: 15, color: tone),
                      const SizedBox(width: 6),
                      Flexible(child: Text(shortSubject(subject), maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 14, weight: FontWeight.w600, height: 1.2))),
                      if (level.isNotEmpty) ...[const SizedBox(width: 6), LevelBadge(level)],
                    ]),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(value: pct / 100, minHeight: 4, color: tone, backgroundColor: c.line),
                    ),
                    const SizedBox(height: 6),
                    Row(children: [
                      Expanded(
                        child: Text(att == 0 ? (tot > 0 ? 'Not started · $tot' : 'Not started') : '${pct.round()}% · $att of $tot tried',
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 11.5, color: c.muted)),
                      ),
                      InkWell(
                        onTap: () => nav.openNote(subject: subject),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                          child: Text('Notes', style: PPType.body(context, size: 11.5, weight: FontWeight.w600)),
                        ),
                      ),
                    ]),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      );
    }

    if (grid) {
      return LayoutBuilder(builder: (context, bc) {
        final cols = bc.maxWidth >= 640 ? 3 : 2;
        final w = (bc.maxWidth - 12 * (cols - 1)) / cols;
        return Wrap(spacing: 12, runSpacing: 12, children: [for (final card in cards) SizedBox(width: w, child: tile(card))]);
      });
    }
    final scale = MediaQuery.textScalerOf(context).scale(1.0);
    return SizedBox(
      height: 176 + (scale - 1.0).clamp(0.0, 2.0) * 32,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: cards.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, i) => SizedBox(width: 160, child: tile(cards[i])),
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
    Widget line(double w) => Container(height: 6, width: w, margin: const EdgeInsets.only(top: 8), decoration: BoxDecoration(color: c.line, borderRadius: BorderRadius.circular(3)));
    return ExcludeSemantics(
      child: SizedBox(
        width: 170,
        height: 112,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned(
            left: 12,
            top: 8,
            child: Transform.rotate(
              angle: .12,
              child: Container(width: 150, height: 96, decoration: BoxDecoration(color: c.paper.withValues(alpha: .7), borderRadius: BorderRadius.circular(10))),
            ),
          ),
          Positioned(
            left: 4,
            top: 4,
            child: Transform.rotate(
              angle: -.07,
              child: Container(
                width: 156,
                height: 100,
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                decoration: BoxDecoration(
                  color: c.paper,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .16), blurRadius: 28, offset: const Offset(0, 14))],
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    if (subject.isNotEmpty) ...[SubjectIcon(subject, size: 13, color: subjectTone(subject, dark: c.dark)), const SizedBox(width: 6)],
                    Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 11, weight: FontWeight.w600))),
                  ]),
                  line(128),
                  line(100),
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

/// Little drawings on the quick-start cards.
class _MiniArt {
  static Widget mistakes(PPColors c) => SizedBox(
        width: 30,
        height: 30,
        child: CustomPaint(painter: _MiniPainter(0, c)),
      );
  static Widget cards(PPColors c) => SizedBox(width: 30, height: 30, child: CustomPaint(painter: _MiniPainter(1, c)));
  static Widget note(PPColors c) => SizedBox(width: 30, height: 30, child: CustomPaint(painter: _MiniPainter(2, c)));
}

class _MiniPainter extends CustomPainter {
  final int kind;
  final PPColors c;
  _MiniPainter(this.kind, this.c);
  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    final fill = Paint();
    switch (kind) {
      case 0:
        final sheet = RRect.fromRectAndRadius(const Rect.fromLTWH(5, 3, 18, 24), const Radius.circular(2));
        canvas.drawRRect(sheet, fill..color = c.paper);
        canvas.drawRRect(sheet, stroke..color = c.muted);
        canvas.drawLine(const Offset(9, 10), const Offset(19, 10), stroke..color = c.line2);
        canvas.drawLine(const Offset(9, 14), const Offset(16, 14), stroke);
        stroke
          ..color = c.bad
          ..strokeWidth = 2.4;
        canvas.drawLine(const Offset(17, 18), const Offset(25, 26), stroke);
        canvas.drawLine(const Offset(25, 18), const Offset(17, 26), stroke);
        break;
      case 1:
        canvas.save();
        canvas.translate(10, 17);
        canvas.rotate(-.18);
        final a = RRect.fromRectAndRadius(const Rect.fromLTWH(-8, -10, 15, 19), const Radius.circular(3));
        canvas.drawRRect(a, fill..color = const Color(0xFF7B4AE2).withValues(alpha: .18));
        canvas.drawRRect(a, stroke..color = const Color(0xFF7B4AE2));
        canvas.restore();
        canvas.save();
        canvas.translate(19, 13);
        canvas.rotate(.14);
        final b = RRect.fromRectAndRadius(const Rect.fromLTWH(-8, -10, 15, 19), const Radius.circular(3));
        canvas.drawRRect(b, fill..color = c.paper);
        canvas.drawRRect(b, stroke..color = const Color(0xFF3B63E0));
        canvas.restore();
        break;
      default:
        const book = Rect.fromLTWH(5, 3, 20, 24);
        canvas.drawRect(book, fill..color = const Color(0xFFD9521C).withValues(alpha: .12));
        canvas.drawRect(book, stroke..color = const Color(0xFFD9521C));
        canvas.drawLine(const Offset(5, 3), const Offset(5, 27), stroke..strokeWidth = 3.5);
        final wave = Path()
          ..moveTo(10, 19)
          ..cubicTo(12, 12, 15, 12, 17, 19)
          ..cubicTo(19, 24, 21, 21, 23, 15);
        canvas.drawPath(wave, stroke..strokeWidth = 1.6);
    }
  }

  @override
  bool shouldRepaint(_MiniPainter old) => old.kind != kind || old.c != c;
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
  );

  late final AnimationController _flight = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1050),
  );
  late Animation<double> _progressAnim;
  double _currentFrac = 0.0;
  bool _reduceMotion = false;
  bool _flightStarted = false;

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
      CurvedAnimation(parent: _flight, curve: PPMotion.easeOut),
    )..addListener(() => _currentFrac = _progressAnim.value);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = PPMotion.reduced(context);
    _reduceMotion = reduce;
    if (reduce) {
      if (_ambient.isAnimating) _ambient.stop();
      _ambient.value = 0.0;
      if (_flight.isAnimating) _flight.stop();
      _flight.value = 1.0;
      _currentFrac = _progressAnim.value;
    } else {
      if (!_ambient.isAnimating) _ambient.repeat();
      if (!_flightStarted) {
        _flightStarted = true;
        _flight.forward(from: 0.0);
      }
    }
  }

  @override
  void didUpdateWidget(covariant _AnimatedFlightPath oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _targetFraction(widget.stops, widget.done, widget.todayQuestions);
    if ((next - _progressAnim.value).abs() > 0.005 || oldWidget.stops != widget.stops) {
      _progressAnim = Tween<double>(begin: _currentFrac, end: next).animate(
        CurvedAnimation(parent: _flight, curve: PPMotion.easeOut),
      )..addListener(() => _currentFrac = _progressAnim.value);
      if (_reduceMotion) {
        _flight.value = 1.0;
        _currentFrac = _progressAnim.value;
      } else {
        _flight.forward(from: 0.0);
      }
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
    const dashPeriod = 9.0;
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

bool _openingSubjectsSheet = false;

/// Edit "My IB subjects" with SL/HL per canonical subject (PATCH /api/auth/subjects).
Future<void> showSubjectsEditor(BuildContext context) async {
  if (_openingSubjectsSheet) return;
  _openingSubjectsSheet = true;
  try {
    await _showSubjectsEditorBody(context);
  } finally {
    _openingSubjectsSheet = false;
  }
}

Future<void> _showSubjectsEditorBody(BuildContext context) async {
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
  await PPSheet.show<void>(
    context,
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
