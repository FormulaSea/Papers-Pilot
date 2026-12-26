import 'dart:typed_data';

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/day_query.dart';
import '../core/local_analytics.dart';
import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/app_tour.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/subject_art.dart';
import '../widgets/topic_map.dart';
import '../widgets/web_ui.dart';
import '../core/models.dart';
import 'note_reader.dart';
import 'settings_screen.dart';

/// You (Progress): profile, overview numbers, a topic map by subject and theme,
/// what to focus on next and activity. Mirrors the website's Progress page.
class YouScreen extends StatefulWidget {
  const YouScreen({super.key});
  @override
  State<YouScreen> createState() => _YouScreenState();
}

class _YouScreenState extends State<YouScreen> {
  Map<String, dynamic>? data;
  Map<String, dynamic>? home;
  Map<String, dynamic>? plan;
  String? error;
  bool showSessions = false;
  bool mySubjectsOnly = true;
  String subject = ''; // '' = every subject
  List<Note> _notes = [];
  int _seenVisit = -1;
  int _seenSubjectsVer = -1;
  int _loadGen = 0;

  Future<void> _load() async {
    if (!mounted) return;
    final myGen = ++_loadGen;
    final s = context.read<AppState>();
    final api = s.api;
    if (data == null) {
      final ca = await s.store.readJson('analytics_my');
      final ch = await s.store.readJson('home');
      final cp = await s.store.readJson('study_plan');
      if (mounted && myGen == _loadGen && (ca is Map || ch is Map || cp is Map)) {
        setState(() {
          if (ca is Map) data = asMap(ca);
          if (ch is Map) home = asMap(ch);
          if (cp is Map) plan = asMap(cp);
        });
      }
    }
    try {
      final q = <String, String>{};
      if (mySubjectsOnly && (s.user?.subjects ?? []).isNotEmpty) q['my_subjects_only'] = 'true';
      final d = asMap(await api.get('/api/analytics', query: q));
      if (!mounted || myGen != _loadGen) return;
      if (mySubjectsOnly) s.store.writeJson('analytics_my', d);
      setState(() {
        data = d;
        error = null;
      });
    } on ApiException catch (e) {
      if (!mounted || myGen != _loadGen) return;
      if (e.offline || e.status == 502 || e.status == 503 || e.status == 504) {
        final vq = await s.store.readVaultQuestions();
        final la = await s.store.readLocalAttempts();
        if (!mounted || myGen != _loadGen) return;
        if (vq.isNotEmpty) {
          final offAn = LocalAnalytics.buildOfflineAnalytics(
            vq,
            user: s.user,
            mySubjectsOnly: mySubjectsOnly,
            cachedAnalytics: data,
          );
          final offHome = LocalAnalytics.buildOfflineHome(vq, la, user: s.user, cachedHome: home);
          final offPlan = LocalAnalytics.buildOfflineStudyPlan(vq, la, user: s.user, cachedPlan: plan);
          setState(() {
            data = offAn;
            home = offHome;
            plan = offPlan;
            error = null;
          });
          return;
        }
      }
      if (mounted && myGen == _loadGen && data == null) setState(() => error = e.message);
    }
    try {
      final h = asMap(await api.get('/api/home', query: await dayQuery()));
      s.store.writeJson('home', h);
      if (mounted && myGen == _loadGen) setState(() => home = h);
    } catch (_) {}
    try {
      final tz = DateTime.now().timeZoneOffset.inMinutes;
      final p = asMap(await api.get('/api/study-plan', query: {'tz_offset': '$tz'}));
      s.store.writeJson('study_plan', p);
      if (mounted && myGen == _loadGen) setState(() => plan = p);
    } catch (_) {}
  }

  int _syncIndex(SyncState s) => s == SyncState.syncing ? 1 : (s == SyncState.offline ? 2 : (s == SyncState.retry ? 3 : 0));

  static bool _same(String a, String b) => canonicalSubjectName(a).toLowerCase() == canonicalSubjectName(b).toLowerCase();
  static String _subj(Map<String, dynamic> t) => asStr(t['subject_name'], asStr(t['subject']));
  static double? _pct(Map<String, dynamic> t) => asInt(t['attempted'], asInt(t['attempts'])) > 0 ? asDoubleOrNull(t['mastery_pct']) : null;
  static int _total(Map<String, dynamic> t) => asInt(t['total'], asInt(t['total_questions']));

  String _levelOf(AppState s, String subject) =>
      (s.user?.subjects ?? const <SubjectPref>[]).where((p) => _same(p.subject, subject)).map((p) => p.level).firstOrNull ?? '';

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    context.select<AppState, (int, int?, String?, (String?, Uint8List?), SyncState, int, int, int)>(
      (s) => (s.subjectsVersion, s.user?.id, s.user?.name, (s.avatar, s.photo), s.sync, s.outboxCount, s.deadLetterCount, s.noteReadsVersion),
    );
    final s = context.read<AppState>();
    final nav = context.watch<NavController>();
    if (nav.index == 3 && nav.visit != _seenVisit) {
      _seenVisit = nav.visit;
      _seenSubjectsVer = s.subjectsVersion;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    } else if (_seenSubjectsVer != -1 && s.subjectsVersion != _seenSubjectsVer) {
      _seenSubjectsVer = s.subjectsVersion;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
    final d = data ?? const <String, dynamic>{};
    final f = asMap(d['facets']);
    final st = asMap(f['statuses']);
    final k = asMap(d['kpis']);
    final all = (asList(d['analytics']).isNotEmpty ? asList(d['analytics']) : asList(d['topics'])).map(asMap).where((t) => asStr(t['topic']).isNotEmpty).toList();
    final choices = <String>[];
    for (final t in all) {
      final n = _subj(t);
      if (n.isNotEmpty && !choices.any((x) => _same(x, n))) choices.add(n);
    }
    // The chosen subject may be gone after switching between My subjects and All IB.
    final chosen = choices.any((x) => _same(x, subject)) ? subject : '';
    final topics = chosen.isEmpty ? all : all.where((t) => _same(_subj(t), chosen)).toList();
    var focus = asList(d['recommendations']).map(asMap).where((t) => asStr(t['topic']).isNotEmpty).toList();
    if (focus.isEmpty) {
      focus = all.where((t) => _pct(t) != null).toList()..sort((a, b) => (_pct(a) ?? 0).compareTo(_pct(b) ?? 0));
    }
    if (chosen.isNotEmpty) focus = focus.where((t) => _same(_subj(t), chosen)).toList();
    final mistakes = chosen.isNotEmpty
        ? topics.fold<int>(0, (a, t) => a + asInt(t['wrong']) + asInt(t['partial']))
        : (st.isNotEmpty ? asInt(st['wrong']) + asInt(st['partial']) : asInt(k['mistakes']));
    final tried = topics.fold<int>(0, (a, t) => a + asInt(t['attempted']));
    final weighted = topics.fold<double>(0, (a, t) => a + (_pct(t) ?? 0) * asInt(t['attempted']));
    final double? overall = tried == 0
        ? null
        : (chosen.isEmpty ? (asDoubleOrNull(f['overall_mastery_pct']) ?? asDoubleOrNull(k['mastery_pct']) ?? weighted / tried) : weighted / tried);
    final errTags = asList(d['top_error_tags']).isNotEmpty ? asList(d['top_error_tags']).map(asMap).toList() : asList(f['error_tags']).map(asMap).toList();
    final sessions = asList(d['sessions']).map(asMap).toList();
    final streak = asMap(home?['streak']);

    final screenW = MediaQuery.sizeOf(context).width;
    final wide = screenW >= 700;
    final columns = screenW >= 960;
    final overview = _overview(context, c, nav, s, chosen, choices.length, topics, focus, overall, tried, mistakes);
    final focusCard = _focusList(context, c, nav, focus.take(5).toList());
    final map = topics.isEmpty
        ? null
        : PPCard(
            key: AppTourTargets.youTopicMap,
            child: TopicMap(
              key: ValueKey('map-$mySubjectsOnly-$chosen'),
              topics: topics,
              levelOf: (n) => _levelOf(s, n),
              onTap: (t) => _openTopic(context, nav, t),
            ),
          );
    final side = <Widget>[
      if (streak.isNotEmpty) _streakCard(context, c, streak),
      if (asList(home?['calendar']).isNotEmpty) _activity(context, c),
      if (errTags.isNotEmpty) _mistakePatterns(context, c, nav, errTags),
      if (sessions.isNotEmpty) _sessions(context, c, sessions),
    ];
    List<Widget> spaced(List<Widget?> list) {
      final shown = list.whereType<Widget>().toList();
      return [for (var i = 0; i < shown.length; i++) ...[if (i > 0) const SizedBox(height: 16), shown[i]]];
    }

    final children = <Widget>[
      LargeTitle('Progress', trailing: [
        Semantics(
          button: true,
          label: 'Settings',
          excludeSemantics: true,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => openSettings(context),
            child: AvatarCircle(avatarId: s.avatar, photo: s.photo, initial: s.user?.initial ?? 'U', size: 40, dot: syncColor(c, _syncIndex(s.sync))),
          ),
        ),
      ]),
      if (asBool(d['is_offline_deterministic'])) ...[
        const SizedBox(height: 8),
        Row(children: [
          PPIcon('wifi-off', size: 15, color: c.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(asStr(asMap(d['deterministic_summary'])['headline'], 'Offline: these are the numbers saved on this device.'),
                style: PPType.body(context, size: 13, color: c.muted, height: 1.35)),
          ),
        ]),
      ],
      const SizedBox(height: 14),
      if ((s.user?.subjects ?? []).isNotEmpty) ...[
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: WideSegmented<bool>(
              options: const [(true, 'My subjects'), (false, 'All IB')],
              value: mySubjectsOnly,
              onChanged: (v) {
                if (v == mySubjectsOnly) return;
                setState(() {
                  mySubjectsOnly = v;
                  subject = '';
                });
                _load();
              },
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (choices.length > 1) ...[
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(children: [
            SubjectChip(mySubjectsOnly && (s.user?.subjects ?? []).isNotEmpty ? 'All my subjects' : 'All subjects',
                selected: chosen.isEmpty, onTap: () => setState(() => subject = '')),
            for (final n in choices) ...[
              const SizedBox(width: 8),
              SubjectChip(shortSubject(n),
                  subject: n,
                  level: _levelOf(s, n),
                  count: all.where((t) => _same(_subj(t), n)).fold<int>(0, (a, t) => a + _total(t)),
                  selected: chosen.isNotEmpty && _same(chosen, n),
                  onTap: () => setState(() => subject = n)),
            ],
          ]),
        ),
        const SizedBox(height: 16),
      ],
      if (data == null && error == null) const LoadingView(),
      if (data == null && error != null) MessageView(title: 'Couldn\'t load your progress', body: error, actionLabel: 'Try again', onAction: _load),
      if (data != null && columns) ...[
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 11, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([overview, focusCard]))),
          const SizedBox(width: 20),
          Expanded(flex: 9, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(side))),
        ]),
        if (map != null) ...[const SizedBox(height: 16), map],
      ] else if (data != null)
        ...spaced([overview, map, focusCard, ...side]),
    ];
    return TickerMode(
      enabled: nav.index == 3,
      child: PageBody(
        maxWidth: columns ? 1120 : 680,
        onRefresh: _load,
        padding: EdgeInsets.fromLTRB(wide ? 36 : 18, wide ? 24 : 12, wide ? 36 : 18, 28),
        children: children,
      ),
    );
  }

  /// The next topic, then readiness and three numbers, in one card.
  Widget _overview(BuildContext context, PPColors c, NavController nav, AppState s, String chosen, int subjects, List<Map<String, dynamic>> topics,
      List<Map<String, dynamic>> focus, double? overall, int tried, int mistakes) {
    final seen = topics.where((t) => asInt(t['attempted']) > 0).length;
    final unseen = topics.length - seen;
    final covered = topics.isEmpty ? 0 : (100 * seen / topics.length).round();
    final cal = asList(home?['calendar']).map(asMap).toList();
    final week = [for (final d in cal.length > 7 ? cal.sublist(cal.length - 7) : cal) asInt(d['attempts'], asInt(d['count']))];
    final next = focus.firstOrNull ?? topics.firstOrNull;

    Widget figure(String label, String value, String sub, Widget art, {String unit = '', Color? tint, VoidCallback? onTap}) => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Semantics(
            button: onTap != null,
            label: '$label: $value $unit. $sub',
            excludeSemantics: true,
            child: Material(
              color: c.surface2.withValues(alpha: .4),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c.line)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(label, style: PPType.body(context, size: 13.5, color: c.muted, height: 1.3)),
                        Text.rich(TextSpan(children: [
                          TextSpan(text: value, style: PPType.display(context, size: 22, weight: FontWeight.w600, color: tint)),
                          if (unit.isNotEmpty) TextSpan(text: ' $unit', style: PPType.body(context, size: 14, color: c.muted)),
                        ])),
                        Text(sub, style: PPType.body(context, size: 13.5, color: c.muted, height: 1.3)),
                      ]),
                    ),
                    const SizedBox(width: 10),
                    art,
                  ]),
                ),
              ),
            ),
          ),
        );
    final top = week.isEmpty ? 1 : math.max(1, week.reduce(math.max));
    final bars = SizedBox(
      height: 34,
      child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < week.length; i++)
          Container(
            width: 7,
            margin: EdgeInsets.only(left: i == 0 ? 0 : 5),
            height: week[i] == 0 ? 3 : math.max(5.0, 32 * week[i] / top),
            decoration: BoxDecoration(
              color: week[i] == 0 ? c.line2 : (i == week.length - 1 ? c.accent : c.accent.withValues(alpha: .45)),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
      ]),
    );
    final on = (covered / 100 * 16).round();
    final grid = Column(mainAxisSize: MainAxisSize.min, children: [
      for (var r = 0; r < 4; r++)
        Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < 4; i++)
            Container(
              width: 8,
              height: 7,
              margin: const EdgeInsets.all(1.25),
              decoration: BoxDecoration(color: r * 4 + i < on ? c.ok : c.line, borderRadius: BorderRadius.circular(2)),
            ),
        ]),
    ]);

    return Material(
      color: c.paper,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: c.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (next != null) _nextCard(context, c, nav, s, next),
        Padding(
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(chosen.isEmpty ? 'IB Readiness · $subjects subject${subjects == 1 ? '' : 's'}' : 'IB Readiness · ${shortSubject(chosen)}',
                style: PPType.body(context, size: 13.5, weight: FontWeight.w600, color: c.accent, height: 1.3)),
            const SizedBox(height: 12),
            Row(children: [
              PctRing(overall, size: 78, line: 7),
              const SizedBox(width: 18),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(topics.isEmpty ? 'Syllabus readiness' : '$seen of ${topics.length} syllabus topics practised',
                      style: PPType.display(context, size: 20, weight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(
                      overall == null
                          ? '${topics.length} syllabus topics ready'
                          : 'Weighted accuracy across $tried attempted question${tried == 1 ? '' : 's'}',
                      style: PPType.body(context, size: 14, color: c.muted, height: 1.35)),
                ]),
              ),
            ]),
            const SizedBox(height: 6),
            figure('This week', '${week.fold<int>(0, (a, b) => a + b)}', 'Today: ${week.isEmpty ? 0 : week.last} so far', bars, unit: 'Qs'),
            figure('Syllabus covered', '$covered%',
                topics.isEmpty ? 'No topics yet' : (unseen == 0 ? 'Every topic tried' : '$unseen topic${unseen == 1 ? '' : 's'} still unseen'), grid),
            figure('Mistakes to review', '$mistakes', mistakes == 0 ? 'Nothing to redo' : 'Missed or partly right', const WebPicture('set_mistakes', width: 36, height: 32),
                tint: mistakes == 0 ? null : c.accent,
                onTap: mistakes == 0 ? null : () => nav.openBank(BankRequest(subject: chosen, status: 'mistakes', sort: 'weakest'))),
          ]),
        ),
      ]),
    );
  }

  /// The next topic on a sheet of paper, lying on its subject's colours.
  Widget _nextCard(BuildContext context, PPColors c, NavController nav, AppState s, Map<String, dynamic> t) {
    final subj = _subj(t);
    final topic = asStr(t['topic']);
    final code = resolveTopicUnit(t).code;
    final level = _levelOf(s, subj);
    final pct = _pct(t);
    final total = _total(t);
    final sheet = Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: c.paper,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .12), blurRadius: 24, offset: const Offset(0, 6))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Focus next · ${shortSubject(subj)}${level.isEmpty ? '' : ' $level'}',
            style: PPType.body(context, size: 13.5, weight: FontWeight.w600, color: c.accent, height: 1.3)),
        const SizedBox(height: 8),
        Text(topicTitle(topic, code: code), style: PPType.display(context, size: 19, weight: FontWeight.w600)),
        const SizedBox(height: 9),
        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          BandPill(pct),
          if (total > 0) Text('$total question${total == 1 ? '' : 's'} in bank', style: PPType.body(context, size: 13.5, color: c.muted, height: 1.2)),
        ]),
        const SizedBox(height: 14),
        Wrap(spacing: 18, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          PPButton('${pct != null ? 'Practise' : 'Start'}${code.isEmpty ? '' : ' $code'}',
              kind: BtnKind.primary, trailingIcon: 'arrow-right', onPressed: () => nav.openBank(BankRequest(subject: subj, topic: topic, sort: 'weakest'))),
          LinkText('Revise topic', strong: false, onTap: () => nav.openNote(subject: subj, topic: topic)),
        ]),
      ]),
    );
    return Stack(children: [
      Positioned.fill(child: SubjectWash(subject: subj)),
      Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: const Alignment(0, .2), end: Alignment.bottomCenter, colors: [c.paper.withValues(alpha: 0), c.paper]),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 20, 26, 20),
        child: Stack(children: [
          Positioned.fill(
            child: Transform.translate(
              offset: const Offset(5, 5),
              child: Transform.rotate(
                angle: .035,
                child: DecoratedBox(decoration: BoxDecoration(color: c.paper.withValues(alpha: .7), borderRadius: BorderRadius.circular(14))),
              ),
            ),
          ),
          Transform.rotate(angle: -.014, child: SizedBox(width: double.infinity, child: sheet)),
        ]),
      ),
    ]);
  }

  Widget _title(BuildContext context, String t, {Widget? trailing}) => Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(child: Semantics(header: true, child: Text(t, style: PPType.display(context, size: 22, weight: FontWeight.w500)))),
        if (trailing != null) ...[const SizedBox(width: 10), trailing],
      ]);

  Widget _focusList(BuildContext context, PPColors c, NavController nav, List<Map<String, dynamic>> list) {
    return PPCard(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title(context, 'Focus next'),
        const SizedBox(height: 2),
        Text(list.isEmpty ? 'Answer a few questions and your weakest topics show up here.' : 'Lowest mastery first',
            style: PPType.body(context, size: 13.5, color: c.muted, height: 1.4)),
        if (list.isEmpty) const SizedBox(height: 10),
        for (var i = 0; i < list.length; i++)
          Builder(builder: (context) {
            final t = list[i];
            final subj = _subj(t);
            final topic = asStr(t['topic']);
            return Container(
              padding: const EdgeInsets.only(top: 14),
              decoration: BoxDecoration(border: i == list.length - 1 ? null : Border(bottom: BorderSide(color: c.line))),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SubjectThumb(subj, size: 44, radius: 11),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(topic, maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15.5, weight: FontWeight.w600, height: 1.3)),
                    const SizedBox(height: 2),
                    Text('${shortSubject(subj)} · ${masteryBandLabel(_pct(t))}',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13.5, color: c.muted, height: 1.3)),
                    Wrap(spacing: 18, children: [
                      LinkText('Revise', onTap: () => nav.openNote(subject: subj, topic: topic)),
                      LinkText('Practise', strong: false, onTap: () => nav.openBank(BankRequest(subject: subj, topic: topic, sort: 'weakest'))),
                    ]),
                  ]),
                ),
              ]),
            );
          }),
      ]),
    );
  }

  Widget _streakCard(BuildContext context, PPColors c, Map<String, dynamic> st) {
    final rule = StreakRule(st);
    final done = asBool(st['today_done']);
    final current = asInt(st['current']);
    final cal = asList(home?['calendar']).map(asMap).toList();
    final week = cal.length > 7 ? cal.sublist(cal.length - 7) : cal;
    return PPCard(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title(context, 'Streak'),
        const SizedBox(height: 14),
        Row(children: [
          SizedBox(width: 64, child: StreakFlame(state: done ? 'active' : (rule.value > 0 ? 'warning' : 'extinguished'), progress: rule.value, accent: c.accent, off: c.line2, size: 60)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$current day${current == 1 ? '' : 's'}', style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3)),
              const SizedBox(height: 3),
              Text(done ? 'Today counts · best ${asInt(st['best'])}' : rule.need, style: PPType.body(context, size: 13.5, color: c.muted, height: 1.35)),
            ]),
          ),
        ]),
        if (week.isNotEmpty) ...[const SizedBox(height: 14), WeekDots(week)],
      ]),
    );
  }

  Widget _activity(BuildContext context, PPColors c) {
    final cal = asList(home?['calendar']).map(asMap).toList();
    final days = cal.length > 28 ? cal.sublist(cal.length - 28) : cal;
    int n(Map<String, dynamic> d) => asInt(d['count'], asInt(d['attempts']));
    final active = days.where((d) => n(d) > 0).length;
    return PPCard(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title(context, 'Last 4 weeks', trailing: Text('$active active day${active == 1 ? '' : 's'}', style: PPType.body(context, size: 13, color: c.muted))),
        const SizedBox(height: 12),
        ActivityGrid([for (final d in days) n(d)], columns: 14),
      ]),
    );
  }

  Widget _mistakePatterns(BuildContext context, PPColors c, NavController nav, List<Map<String, dynamic>> tags) {
    final rows = tags.map((m) => (asStr(m['tag'], asStr(m['name'])), asInt(m['count']))).where((e) => e.$1.isNotEmpty && e.$2 > 0).take(5).toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    final sum = math.max(1, rows.fold<int>(0, (a, r) => a + r.$2));
    return PPCard(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title(context, 'Mistake patterns', trailing: LinkText('Drill', onTap: () => nav.openBank(const BankRequest(status: 'mistakes', sort: 'weakest')))),
        for (final r in rows) ...[
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: Text(r.$1, style: PPType.body(context, size: 14, weight: FontWeight.w500, height: 1.3))),
            const SizedBox(width: 8),
            Text('${r.$2}', style: PPType.body(context, size: 13, weight: FontWeight.w600, color: c.muted, height: 1.3)),
          ]),
          const SizedBox(height: 5),
          SoftBar(r.$2 / sum, tint: c.bad, height: 4),
        ],
      ]),
    );
  }

  Widget _sessions(BuildContext context, PPColors c, List<Map<String, dynamic>> sessions) {
    return PPCard(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title(context, 'Timed sessions', trailing: LinkText(showSessions ? 'Hide' : 'Show', onTap: () => setState(() => showSessions = !showSessions))),
        if (showSessions)
          for (final se in sessions.take(5)) _sessionRow(context, c, se),
      ]),
    );
  }

  Future<void> _openTopic(BuildContext context, NavController nav, Map<String, dynamic> t) async {
    final s = context.read<AppState>();
    if (_notes.isEmpty) {
      final cached = await s.store.readJson('notes_library');
      if (cached is Map) _notes = asList(asMap(cached)['notes']).map((e) => Note(asMap(e))).toList();
    }
    if (!context.mounted) return;
    final unit = resolveTopicUnit(t);
    final code = unit.code.isNotEmpty ? unit.code : syllabusCode(asStr(t['topic']));
    final subject = asStr(t['subject_name'], asStr(t['subject']));
    final subjNorm = canonicalNoteSubjectName(subject);
    final wantLvl = (s.user?.subjects ?? const <SubjectPref>[])
        .where((p) => canonicalNoteSubjectName(p.subject) == subjNorm)
        .map((p) => p.level.toUpperCase())
        .firstWhere((l) => l == 'HL' || l == 'SL', orElse: () => '');
    Note? note;
    for (final n in _notes) {
      if (canonicalNoteSubjectName(n.subject) == subjNorm &&
          code.isNotEmpty &&
          syllabusCode(n.code.isNotEmpty ? n.code : n.title) == code) {
        if (note == null) {
          note = n;
        } else if (wantLvl.isNotEmpty && n.level.toUpperCase().contains(wantLvl) && !note.level.toUpperCase().contains(wantLvl)) {
          note = n;
        }
      }
    }
    String? line;
    VoidCallback? cont;
    if (note != null) {
      final read = s.noteReads[note.id] ?? (note.raw['read'] is Map ? asMap(note.raw['read']) : null);
      final pc = asInt(read?['page_count'], asInt(note.raw['page_count']));
      final lp = asInt(read?['last_page'], 1);
      line = read == null ? 'Not opened yet' : (pc > 1 ? 'Page $lp of $pc' : 'Opened');
      final n = note;
      cont = () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NoteReader(note: n, startPage: read == null ? 1 : lp)));
    }
    await showTopicSheet(context, t, nav, notebookLine: line, onContinue: cont);
  }

  Widget _sessionRow(BuildContext context, PPColors c, Map<String, dynamic> se) {
    final durMin = (asInt(se['duration_sec']) / 60).round().clamp(1, 999);
    final qCnt = asInt(se['question_count']);
    final okCnt = asInt(se['correct_count']);
    final dt = asStr(se['completed_at'], asStr(se['started_at'], asStr(se['created_at'])));
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(asStr(se['title'], shortSubject(asStr(se['subject_name'], 'Practice'))),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 14, weight: FontWeight.w500, height: 1.3)),
            Text('${dt.length >= 10 ? '${dmy(dt)} · ' : ''}$durMin min', style: PPType.body(context, size: 12, color: c.muted, height: 1.3)),
          ]),
        ),
        if (qCnt > 0) MonoLabel('$okCnt/$qCnt', color: c.ink),
      ]),
    );
  }
}
