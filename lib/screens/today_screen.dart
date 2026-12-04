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
import '../widgets/atmosphere.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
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
    if (offline) return 'Offline Vault';
    if (hour < 5) return 'Night Owl Flight · Cloud';
    if (hour < 12) return 'Morning Flight · Cloud';
    if (hour < 18) return 'Afternoon Focus · Cloud';
    return 'Evening Study · Cloud';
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
      setState(() {
        home = h;
        error = null;
      });
      final u = h['user'];
      if (u != null) app.setUser(User.fromJson(u));
    } on ApiException catch (e) {
      if (e.offline) {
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
    _loadDueCards(api);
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
    final s = context.read<AppState>();
    if ((s.user?.subjects ?? []).isEmpty) {
      toast(context, 'Pick your IB subjects (SL/HL) first so packs match your syllabus.');
      return;
    }
    try {
      final r = asMap(await s.api.post('/api/packs/autofill',
          {'status': kind == 'mistakes' ? 'mistakes' : 'unseen', 'max_marks': 25, 'my_subjects_only': true}));
      final qs = asList(r['questions']).take(10).map((e) => Question(asMap(e))).toList();
      if (!mounted) return;
      if (qs.isEmpty) {
        toast(context, kind == 'mistakes' ? 'No mistakes left in your subjects — try unseen questions!' : 'No unseen questions left in your subjects.');
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PracticeSession(title: kind == 'mistakes' ? 'Mistake drill' : 'Unseen questions', questions: qs),
      ));
      _load();
    } on ApiException catch (e) {
      if (e.offline) {
        final local = await s.store.queryOfflineBank(
          status: kind == 'mistakes' ? 'mistakes' : 'unseen',
          sort: kind == 'mistakes' ? 'weakest' : 'random',
          page: 1,
          pageSize: 10,
        );
        final qs = asList(local['questions']).map((x) => Question(asMap(x))).toList();
        if (!mounted) return;
        if (qs.isEmpty) {
          toast(context, 'No matching questions in Offline Vault — download your vault in Settings.');
          return;
        }
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PracticeSession(
            title: kind == 'mistakes' ? 'Mistake drill (Offline)' : 'Unseen drill (Offline)',
            questions: qs,
          ),
        ));
        _load();
        return;
      }
      if (mounted) toast(context, e.message);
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
    return asList(p['today_schedule']).map(asMap).where((b) => asStr(b['topic']).isNotEmpty).toList();
  }

  static bool blockDone(Map<String, dynamic> b) =>
      asBool(b['done']) || asBool(b['completed']) || asStr(b['status']) == 'done' || asStr(b['status']) == 'completed';

  /// "IB Mocks in 46 days" from the plan's exam dates.
  String? get _countdown {
    final p = plan;
    if (p == null || !asBool(p['enabled'])) return null;
    final today = DateTime.now();
    DateTime? first;
    for (final e in asList(p['exam_calendar']).map(asMap)) {
      final d = DateTime.tryParse(asStr(e['exam_date']));
      if (d == null || d.isBefore(DateTime(today.year, today.month, today.day))) continue;
      if (first == null || d.isBefore(first)) first = d;
    }
    if (first == null) return null;
    final days = first.difference(DateTime(today.year, today.month, today.day)).inDays;
    final label = asStr(p['curriculum_mode']) == 'meb_ib' ? 'IB Mocks' : 'IB Exams';
    return days == 0 ? '$label today' : '$label in $days day${days == 1 ? '' : 's'}';
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final s = context.watch<AppState>();
    final nav = context.watch<NavController>();
    if (nav.index == 0 && nav.visit != _seenVisit) {
      final first = _seenVisit == -1;
      _seenVisit = nav.visit;
      if (!first) WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
    final h = home;
    final streak = asMap(h?['streak']);
    final cards = asList(h?['subject_cards']).map(asMap).toList();
    final ann = announcements.where((a) => !dismissed.contains(asStr(a['id']))).toList();

    final hour = DateTime.now().hour;
    final moodLabel = TodayScreen.moodLabelForHour(hour, s.sync == SyncState.offline);
    final moodDot = s.sync == SyncState.offline ? c.warn : c.ok;

    final children = <Widget>[
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              MonoLabel(_dateLine()),
              FlightMoodPill(label: moodLabel, dotColor: moodDot),
            ]),
            const SizedBox(height: 8),
            Text(_greeting(s.user?.name ?? ''), style: PPType.display(context, size: 28, weight: FontWeight.w600)),
          ]),
        ),
        if (streak.isNotEmpty) _streakChip(context, c, nav, streak),
      ]),
      const UpdateCard(),
      if (asBool(h?['is_offline_deterministic']) || s.sync == SyncState.offline) ...[
        const SizedBox(height: 12),
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => openOfflineVaultSettings(context),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: c.surface2,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: c.line),
            ),
            child: Row(children: [
              Icon(Icons.offline_bolt_rounded, size: 18, color: c.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Offline Mode · Deterministic report active. Reconnect to PaperPilot Cloud for 24/7 sync, AI artifacts & coach alerts.',
                  style: PPType.body(context, size: 12, color: c.ink2, height: 1.35),
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 18, color: c.muted),
            ]),
          ),
        ),
      ],
      if (ann.isNotEmpty) ...[
        const SizedBox(height: 18),
        _announcement(context, c, ann.first),
      ],
      const SizedBox(height: 18),
      if (MediaQuery.sizeOf(context).width >= 960)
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
              _quick(context, c, nav, s),
              const SizedBox(height: 22),
              SectionHead('Your subjects', action: 'Edit', onAction: () => showSubjectsEditor(context)),
              const SizedBox(height: 10),
              if (h != null && cards.isEmpty)
                Text('Pick your IB subjects to see progress here.', style: PPType.body(context, size: 14, color: c.muted)),
              if (cards.isNotEmpty)
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [for (final card in cards) _subjectTile(context, c, nav, card)],
                ),
            ]),
          ),
        ])
      else ...[
        _flight(context, c, nav),
        const SizedBox(height: 18),
        if (h == null && error == null) const LoadingView(),
        if (error != null && h == null) MessageView(title: 'Couldn\'t load Today', body: error, actionLabel: 'Try again', onAction: _load),
        if (h != null) _boardingPass(context, c, nav),
        const SizedBox(height: 18),
        _quick(context, c, nav, s),
        const SizedBox(height: 22),
        SectionHead('Your subjects', action: 'Edit', onAction: () => showSubjectsEditor(context)),
        const SizedBox(height: 10),
        if (h != null && cards.isEmpty)
          Text('Pick your IB subjects to see progress here.', style: PPType.body(context, size: 14, color: c.muted)),
        if (cards.isNotEmpty)
          (MediaQuery.sizeOf(context).width >= 700
              ? Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [for (final card in cards) _subjectTile(context, c, nav, card)],
                )
              : SizedBox(
                  height: 128,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    clipBehavior: Clip.none,
                    itemCount: cards.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (context, i) => _subjectTile(context, c, nav, cards[i]),
                  ),
                )),
      ],
    ];
    final screenW = MediaQuery.of(context).size.width;
    final wide = screenW >= 700;
    return AtmosphericBackdrop(
      child: PageBody(
        maxWidth: screenW >= 960 ? 960 : 680,
        onRefresh: _load,
        padding: EdgeInsets.fromLTRB(wide ? 36 : 20, wide ? 28 : 18, wide ? 36 : 20, 32),
        children: children,
      ),
    );
  }

  Widget _streakChip(BuildContext context, PPColors c, NavController nav, Map<String, dynamic> st) {
    final done = asBool(st['today_done']);
    final flame = asStr(st['flame_state'], done ? 'active' : 'warning');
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
              StreakFlame(state: flame, accent: c.accent, off: c.line2, size: 20),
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
                      showDragHandle: true,
                      builder: (ctx) => Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 30),
                        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(asStr(a['title']), style: PPType.display(ctx, size: 20, weight: FontWeight.w600)),
                          const SizedBox(height: 8),
                          Text(body, style: PPType.body(ctx, size: 15)),
                        ]),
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
              Text(asBool(plan!['enabled']) ? 'Set your exam dates to get today\'s stops.' : 'Turn on a study plan to see today\'s flight path.',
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
    return PPCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: MonoLabel('Today\'s flight · $done of ${blocks.length}')),
          if (countdown != null) MonoLabel(countdown),
        ]),
        const SizedBox(height: 6),
        Semantics(
          label: 'Today\'s plan: $done of ${blocks.length} done',
          child: SizedBox(
            height: 80,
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
        const SizedBox(height: 6),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < blocks.length; i++)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => nav.openBank(BankRequest(subject: asStr(blocks[i]['subject']), topic: asStr(blocks[i]['topic']), sort: 'weakest')),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(
                    crossAxisAlignment: i == 0
                        ? CrossAxisAlignment.start
                        : (i == blocks.length - 1 ? CrossAxisAlignment.end : CrossAxisAlignment.center),
                    children: [
                      Text(asStr(blocks[i]['topic']),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: i == 0 ? TextAlign.left : (i == blocks.length - 1 ? TextAlign.right : TextAlign.center),
                          style: PPType.body(context,
                                  size: 12,
                                  height: 1.25,
                                  weight: i == nextIndex ? FontWeight.w600 : FontWeight.w400,
                                  color: blockDone(blocks[i]) ? c.muted : c.ink)
                              .copyWith(decoration: blockDone(blocks[i]) ? TextDecoration.lineThrough : null)),
                      Text(blockDone(blocks[i]) ? 'done' : (i == nextIndex ? 'next · ${asInt(blocks[i]['allocated_minutes'])} min' : '${asInt(blocks[i]['allocated_minutes'])} min'),
                          style: PPType.body(context, size: 11.5, color: c.muted, height: 1.3)),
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
    for (final p in context.read<AppState>().user?.subjects ?? <SubjectPref>[]) {
      if (p.subject == subject) level = p.level;
    }

    Widget col(String label, String value) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            MonoLabel(label, size: 10),
            const SizedBox(height: 2),
            Text(value, style: PPType.display(context, size: 17, weight: FontWeight.w600)),
          ]),
        );

    return Container(
      decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(20), border: Border.all(color: c.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: MonoLabel('Next up', color: c.accent)),
              if (level.isNotEmpty) MonoLabel(level),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(14)),
                alignment: Alignment.center,
                child: hasTopic ? SubjectIcon(subject, size: 26, color: c.ink) : PPIcon('shuffle', size: 24, color: c.ink),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(hasTopic ? topic : 'Unseen questions', maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.display(context, size: 25, weight: FontWeight.w600)),
                  const SizedBox(height: 3),
                  Text(hasTopic ? shortSubject(subject) : 'A fresh mix from your subjects', style: PPType.body(context, size: 14, color: c.muted, height: 1.2)),
                ]),
              ),
            ]),
            if (hasTopic) ...[
              const SizedBox(height: 14),
              Row(children: [
                col('Mastery', mastery == null ? '—' : '${mastery.round()}%'),
                col('Tried', attempted > 0 ? '$attempted' : '—'),
                col('Time', '~${minutes > 0 ? minutes : 20} min'),
              ]),
            ],
          ]),
        ),
        // Perforation with notches, like a ticket stub.
        SizedBox(
          height: 22,
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned(
              left: 18,
              right: 18,
              top: 10,
              child: CustomPaint(painter: _Dashes(c.line2), size: const Size(double.infinity, 2)),
            ),
            Positioned(left: -11, top: 0, child: _notch(c)),
            Positioned(right: -11, top: 0, child: _notch(c)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
              reason.isNotEmpty && reason != '—' ? reason : (hasTopic ? 'Your weakest topic right now.' : 'Finishing 3 or more keeps your streak alive.'),
              style: PPType.body(context, size: 13, color: c.ink2, height: 1.45),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: PPButton('Start Practice',
                    kind: BtnKind.primary,
                    trailingIcon: 'arrow-right',
                    expand: true,
                    height: 38,
                    onPressed: () => hasTopic ? nav.openBank(BankRequest(subject: subject, topic: topic, sort: 'weakest')) : _startPack('unseen')),
              ),
              if (hasTopic) ...[
                const SizedBox(width: 8),
                PPIconButton('notes', tooltip: 'Read the note first', size: 38, onPressed: () => nav.openNote(subject: subject, topic: topic)),
              ],
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _notch(PPColors c) => Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(color: c.bg, shape: BoxShape.circle, border: Border.all(color: c.line)),
      );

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
    return Row(children: [
      tile('refresh', 'Mistake drill', mistakes == null ? '—' : '$mistakes to redo', () => _startPack('mistakes')),
      const SizedBox(width: 10),
      tile('cards', 'Flashcards', dueCards == null ? 'Paper 1' : '$dueCards due', nav.openFlashcards),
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

  Widget _subjectTile(BuildContext context, PPColors c, NavController nav, Map<String, dynamic> s) {
    final subject = asStr(s['subject']);
    final pct = asDoubleOrNull(s['mastery_pct']);
    final level = asStr(s['level']);
    return SizedBox(
      width: 118,
      child: PPCard(
        radius: 16,
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
        onTap: () => nav.openBank(BankRequest(subject: subject)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SubjectIcon(subject, size: 22, color: c.ink),
          const SizedBox(height: 10),
          Expanded(
            child: Text('${shortSubject(subject)}${level.isNotEmpty ? ' $level' : ''}',
                maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13, weight: FontWeight.w600, height: 1.2)),
          ),
          Row(children: [
            Expanded(child: Text('Mastery', style: PPType.body(context, size: 11, color: c.muted, height: 1.2))),
            Text(pct == null ? '—' : '${pct.round()}%', style: PPType.body(context, size: 11, color: c.muted, height: 1.2)),
          ]),
          const SizedBox(height: 6),
          AccentBar((pct ?? 0) / 100),
        ]),
      ),
    );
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
    final lastDone = done.lastIndexWhere((x) => x);
    // Active intra-leg nudge based on today's live answered questions so the plane visibly advances!
    final legBoost = (todayQ.clamp(0, 5) / 5.0) * 0.28;
    if (lastDone < 0) {
      return (seg * (0.26 + legBoost)).clamp(0.06, seg * 0.85);
    }
    return (seg * lastDone + seg * (0.45 + legBoost)).clamp(0.0, 0.96);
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
    final pts = _points(size);
    if (pts.length < 2) return;
    final path = _smooth(pts);
    final metric = path.computeMetrics().first;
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
      final lastDone = done.lastIndexWhere((x) => x);
      planeAt = lastDone < 0 ? segLen * 0.35 : segLen * lastDone + segLen * 0.6;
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

class _Dashes extends CustomPainter {
  final Color color;
  _Dashes(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.5;
    for (double x = 0; x < size.width; x += 9) {
      canvas.drawLine(Offset(x, 0), Offset(math.min(x + 5, size.width), 0), p);
    }
  }

  @override
  bool shouldRepaint(covariant _Dashes old) => old.color != color;
}

/// Edit "My IB subjects" with SL/HL per subject (PATCH /api/auth/subjects).
Future<void> showSubjectsEditor(BuildContext context) async {
  final s = context.read<AppState>();
  List<String> choices = [];
  try {
    final b = asMap(await s.api.get('/api/bootstrap'));
    choices = asList(b['subject_choices']).map((e) => '$e').toList();
  } catch (_) {}
  final draft = <String, String>{for (final p in s.user?.subjects ?? <SubjectPref>[]) p.subject: p.level};
  for (final k in draft.keys) {
    if (!choices.contains(k)) choices.add(k);
  }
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
