import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/local_analytics.dart';
import '../core/notification_service.dart';
import '../core/offline_pack_sync.dart';
import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/app_tour.dart';
import '../widgets/atmosphere.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/icons.dart';
import '../widgets/topic_map.dart';
import '../core/models.dart';
import 'note_reader.dart';
import 'cloud_offline_settings.dart';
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
  bool showAll = false;
  bool showBreakdown = false;
  bool showSessions = false;
  bool mySubjectsOnly = true;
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
          final offPlan = LocalAnalytics.buildOfflineStudyPlan(vq, la, cachedPlan: plan);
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
      final tz = DateTime.now().timeZoneOffset.inMinutes;
      final h = asMap(await api.get('/api/home', query: {'tz_offset': '$tz'}));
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

  String _syncText(SyncState st) {
    switch (st) {
      case SyncState.syncing:
        return 'Syncing…';
      case SyncState.offline:
        return 'Offline';
      case SyncState.retry:
        return 'Last change didn\'t save';
      case SyncState.synced:
        return 'Synced';
    }
  }

  int _syncIndex(SyncState s) => s == SyncState.syncing ? 1 : (s == SyncState.offline ? 2 : (s == SyncState.retry ? 3 : 0));

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    context.select<AppState, (int, int?, String?, String?, String?, SyncState, int, int, int, int, int, int)>(
      (s) => (
        s.subjectsVersion,
        s.user?.id,
        s.user?.name,
        s.user?.username,
        s.avatar,
        s.sync,
        s.outboxCount,
        s.deadLetterCount,
        s.noteReads.length,
        s.noteReadsVersion,
        asInt(s.lastNote['id']),
        asInt(s.lastNote['page']),
      ),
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
    final u = s.user;
    final d = data ?? const <String, dynamic>{};
    final f = asMap(d['facets']);
    final st = asMap(f['statuses']);
    final k = asMap(d['kpis']);
    final tried = st.isNotEmpty ? asInt(st['correct']) + asInt(st['partial']) + asInt(st['wrong']) : asInt(k['attempted']);
    final mistakes = st.isNotEmpty ? asInt(st['wrong']) + asInt(st['partial']) : asInt(k['mistakes']);
    final mastery = asDoubleOrNull(f['overall_mastery_pct']) ?? asDoubleOrNull(k['mastery_pct']);
    final recs = asList(d['recommendations']).map(asMap).toList();
    final topics = asList(d['analytics']).isNotEmpty ? asList(d['analytics']).map(asMap).toList() : asList(d['topics']).map(asMap).toList();
    final errTags = asList(d['top_error_tags']).isNotEmpty
        ? asList(d['top_error_tags']).map(asMap).toList()
        : asList(f['error_tags']).map(asMap).toList();
    final sessions = asList(d['sessions']).map(asMap).toList();
    final streak = asMap(home?['streak']);

    final children = <Widget>[
      Row(children: [
        AvatarCircle(avatarId: s.avatar, initial: u?.initial ?? 'U', size: 56, dot: syncColor(c, _syncIndex(s.sync))),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(u?.name ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.display(context, size: 28, weight: FontWeight.w700)),
            Text(
              '@${u?.username ?? ''} · ${_syncText(s.sync)}${s.outboxCount > 0 ? ' (${s.outboxCount} queued)' : ''}${s.deadLetterCount > 0 ? " (couldn't sync ${s.deadLetterCount})" : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PPType.body(context, size: 12.5, color: c.muted, height: 1.25),
            ),
          ]),
        ),
        PPGlass.circle(context: context, label: 'Settings', icon: PPIcon('settings', size: 20, color: c.ink), onTap: () => openSettings(context)),
      ]),
      const SizedBox(height: 10),
      ListenableBuilder(
        listenable: Listenable.merge([OfflineVaultSync.instance, NotificationService.instance]),
        builder: (context, _) {
          final vault = OfflineVaultSync.instance;
          final vm = vault.meta;
          final np = NotificationService.instance.prefs;
          final dlSub = vault.running
              ? (vault.formattedSizeProgress.isNotEmpty
                  ? '${vault.formattedSizeProgress} · ${(vault.progress * 100).round()}%'
                  : 'Downloading ${(vault.progress * 100).round()}%')
              : (vm.hasData ? '${vm.questionCount} Qs · ${vm.pdfCount} PDFs' : 'Not downloaded');
          return Row(children: [
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => openOfflineVaultSettings(context),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: c.paper,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: c.line),
                  ),
                  child: Row(children: [
                    Icon(
                      vault.running
                          ? Icons.downloading_rounded
                          : (s.sync == SyncState.offline ? Icons.cloud_off_rounded : Icons.cloud_done_rounded),
                      size: 16,
                      color: c.accent,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Offline downloads', maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 12, weight: FontWeight.w600)),
                        Text(
                          dlSub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: PPType.body(context, size: 11, color: c.muted),
                        ),
                      ]),
                    ),
                  ]),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => openNotificationsSettings(context),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: c.paper,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: c.line),
                  ),
                  child: Row(children: [
                    Icon(np.enabled ? Icons.notifications_active_rounded : Icons.notifications_off_outlined, size: 16, color: np.enabled ? c.accent : c.muted),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Notifications', maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 12, weight: FontWeight.w600)),
                        Text(
                          np.enabled ? 'Daily · ${np.formattedTime}' : 'Off',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: PPType.body(context, size: 11, color: c.muted),
                        ),
                      ]),
                    ),
                  ]),
                ),
              ),
            ),
          ]);
        },
      ),
      if (asBool(d['is_offline_deterministic'])) ...[
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: c.surface2,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.line),
          ),
          child: Row(children: [
            Icon(Icons.cloud_off_rounded, size: 15, color: c.muted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                asStr(asMap(d['deterministic_summary'])['headline'], 'Offline mode · showing saved local stats.'),
                style: PPType.body(context, size: 12.5, color: c.ink2, height: 1.3),
              ),
            ),
          ]),
        ),
      ],
      const SizedBox(height: 12),
      if ((u?.subjects ?? []).isNotEmpty) ...[
        Wrap(spacing: 6, runSpacing: 6, children: [
          PPChip('My subjects', selected: mySubjectsOnly, onTap: () {
            if (mySubjectsOnly) return;
            setState(() => mySubjectsOnly = true);
            _load();
          }),
          PPChip('All IB', selected: !mySubjectsOnly, onTap: () {
            if (!mySubjectsOnly) return;
            setState(() => mySubjectsOnly = false);
            _load();
          }),
        ]),
        const SizedBox(height: 10),
      ],
      if (streak.isNotEmpty) ...[_streakCard(context, c, streak), const SizedBox(height: 10)],
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text('MASTERY & PROGRESS', style: PPType.mono(context, size: 10.5, color: c.accent).copyWith(letterSpacing: .8)),
      ),
      if (data == null && error == null) const LoadingView(),
      if (error != null && data == null) MessageView(title: 'Couldn\'t load your progress', body: error, actionLabel: 'Try again', onAction: _load),
      if (data != null && MediaQuery.sizeOf(context).width >= 960)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            flex: 10,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _overview(context, c, mastery, topics, mistakes),
              const SizedBox(height: 14),
              _countdown(context, c),
              const SizedBox(height: 22),
              _activity(context, c),
              if (sessions.isNotEmpty) ...[
                const SizedBox(height: 22),
                SectionHead('Recent timed sessions', action: showSessions ? 'Hide' : 'Show', onAction: () => setState(() => showSessions = !showSessions)),
                if (showSessions)
                  for (final se in sessions.take(5)) _sessionRow(context, c, se),
              ],
            ]),
          ),
          const SizedBox(width: 24),
          Expanded(
            flex: 10,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SectionHead('Focus next',
                  action: recs.length > 3 ? (showAll ? 'Show fewer' : 'All topics') : null, onAction: () => setState(() => showAll = !showAll)),
              const SizedBox(height: 10),
              if (recs.isEmpty)
                Text(tried > 0 ? 'No weak spots flagged.' : 'Practise a few questions to see where to focus.', style: PPType.body(context, size: 14, color: c.muted)),
              if (recs.isNotEmpty) ...[_focusList(context, c, nav, (showAll ? recs : recs.take(3)).toList()), const SizedBox(height: 10)],
              PPButton('Mistake drill · $mistakes',
                  icon: 'refresh',
                  expand: true,
                  height: 40,
                  onPressed: mistakes > 0 ? () => nav.openBank(const BankRequest(status: 'mistakes')) : null),
              if (errTags.isNotEmpty) ...[
                const SizedBox(height: 16),
                _mistakePatterns(context, c, errTags),
              ],
              if (topics.isNotEmpty) ...[
                const SizedBox(height: 22),
                ..._mapSection(context, c, nav, topics),
              ],
            ]),
          ),
        ])
      else if (data != null) ...[
        _overview(context, c, mastery, topics, mistakes),
        const SizedBox(height: 10),
        _countdown(context, c),
        const SizedBox(height: 18),
        SectionHead('Focus next',
            action: recs.length > 3 ? (showAll ? 'Show fewer' : 'All topics') : null, onAction: () => setState(() => showAll = !showAll)),
        const SizedBox(height: 8),
        if (recs.isEmpty)
          Text(tried > 0 ? 'No weak spots flagged.' : 'Practise a few questions to see where to focus.', style: PPType.body(context, size: 14, color: c.muted)),
        if (recs.isNotEmpty) ...[_focusList(context, c, nav, (showAll ? recs : recs.take(3)).toList()), const SizedBox(height: 8)],
        PPButton('Mistake drill · $mistakes',
            icon: 'refresh',
            expand: true,
            height: 40,
            onPressed: mistakes > 0 ? () => nav.openBank(const BankRequest(status: 'mistakes')) : null),
        if (errTags.isNotEmpty) ...[
          const SizedBox(height: 16),
          _mistakePatterns(context, c, errTags),
        ],
        if (topics.isNotEmpty) ...[
          const SizedBox(height: 18),
          ..._mapSection(context, c, nav, topics),
        ],
        const SizedBox(height: 20),
        _activity(context, c),
        if (sessions.isNotEmpty) ...[
          const SizedBox(height: 18),
          SectionHead('Recent timed sessions', action: showSessions ? 'Hide' : 'Show', onAction: () => setState(() => showSessions = !showSessions)),
          if (showSessions)
            for (final se in sessions.take(5)) _sessionRow(context, c, se),
        ],
      ],
    ];
    final screenW = MediaQuery.of(context).size.width;
    final wide = screenW >= 700;
    return TickerMode(
      enabled: nav.index == 3,
      child: AtmosphericBackdrop(
        child: PageBody(
          maxWidth: screenW >= 960 ? 960 : 680,
          onRefresh: _load,
          padding: EdgeInsets.fromLTRB(wide ? 36 : 16, wide ? 24 : 14, wide ? 36 : 16, 28),
          children: children,
        ),
      ),
    );
  }

  /// Overview row: mastery, this week, syllabus covered, mistakes to review.
  Widget _overview(BuildContext context, PPColors c, double? mastery, List<Map<String, dynamic>> topics, int mistakes) {
    final cal = asList(home?['calendar']).map(asMap).toList();
    final last7 = cal.length >= 7 ? cal.sublist(cal.length - 7) : cal;
    final week = [for (final d in last7) asInt(d['attempts'], asInt(d['count']))];
    final weekTotal = week.fold<int>(0, (a, b) => a + b);
    final covered = topics.where((t) => asInt(t['attempted']) > 0).length;
    final coveredPct = topics.isEmpty ? null : (100 * covered / topics.length).round();

    Widget cell(String label, String value, {Widget? extra, Widget? art, String sub = '', Color? color, String? semantics}) => Semantics(
          label: semantics ?? '$label: $value',
          excludeSemantics: true,
          child: Container(
            constraints: const BoxConstraints(minHeight: 100),
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(20), border: Border.all(color: c.line)),
            child: Stack(children: [
              if (art != null) Positioned(right: 0, top: 2, child: art),
              Padding(
                padding: EdgeInsets.only(right: art != null ? 44 : 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, style: PPType.body(context, size: 12, weight: FontWeight.w500, color: c.muted)),
                  const SizedBox(height: 2),
                  Text(value, maxLines: 1, style: PPType.display(context, size: 28, weight: FontWeight.w700, color: color)),
                  if (sub.isNotEmpty) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 12, color: c.muted)),
                  if (extra != null) ...[const SizedBox(height: 6), extra],
                ]),
              ),
            ]),
          ),
        );
    final maxDay = week.isEmpty ? 1 : math.max(1, week.reduce(math.max));
    final bars = SizedBox(
      height: 26,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < week.length; i++) ...[
          if (i > 0) const SizedBox(width: 3),
          Expanded(
            child: Container(
              height: week[i] == 0 ? 3 : 4 + 22 * week[i] / maxDay,
              decoration: BoxDecoration(
                color: week[i] == 0 ? c.line2 : (i == week.length - 1 ? c.accent : c.accent.withValues(alpha: 0.55)),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ],
      ]),
    );
    final ring = SizedBox(
      width: 38,
      height: 38,
      child: CircularProgressIndicator(value: (mastery ?? 0) / 100, strokeWidth: 6, color: c.accent, backgroundColor: c.line),
    );
    final grid = SizedBox(
      width: 40,
      height: 26,
      child: Wrap(spacing: 2, runSpacing: 2, children: [
        for (var i = 0; i < 18; i++)
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: coveredPct != null && i < (18 * coveredPct / 100).round() ? const Color(0xFF0B8A68) : c.line,
              borderRadius: BorderRadius.circular(1.2),
            ),
          ),
      ]),
    );
    final cells = [
      cell('Mastery', mastery == null ? '—' : '${mastery.round()}%', art: ring, sub: topics.isEmpty ? 'appears once you mark' : 'across your subjects'),
      cell('This week', '$weekTotal', extra: week.isEmpty ? null : SizedBox(width: 90, child: bars), sub: 'questions', semantics: 'This week: $weekTotal questions'),
      cell('Syllabus', coveredPct == null ? '—' : '$coveredPct%', art: grid, sub: '$covered of ${topics.length} topics', semantics: 'Syllabus covered: $covered of ${topics.length} topics'),
      cell('Mistakes', '$mistakes', color: mistakes > 0 ? c.bad : null, sub: 'to review', art: Icon(Icons.assignment_late_outlined, size: 26, color: c.bad.withValues(alpha: .8))),
    ];
    // Four in a row only where each card has room for its drawing.
    final wide = MediaQuery.sizeOf(context).width >= 1400;
    if (wide) {
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < cells.length; i++) ...[if (i > 0) const SizedBox(width: 10), Expanded(child: cells[i])],
      ]);
    }
    return Column(children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: cells[0]), const SizedBox(width: 8), Expanded(child: cells[1])]),
      const SizedBox(height: 8),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: cells[2]), const SizedBox(width: 8), Expanded(child: cells[3])]),
    ]);
  }

  Widget _mistakePatterns(BuildContext context, PPColors c, List<Map<String, dynamic>> tags) {
    final rows = tags
        .map((m) => (asStr(m['tag'], asStr(m['name'])), asInt(m['count'])))
        .where((e) => e.$1.isNotEmpty && e.$2 > 0)
        .take(6)
        .toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHead('Mistake patterns'),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final r in rows)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: c.surface2,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: Text(r.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 12.5, weight: FontWeight.w500))),
                const SizedBox(width: 6),
                Text('${r.$2}', style: PPType.body(context, size: 13, weight: FontWeight.w700)),
              ]),
            ),
        ],
      ),
    ]);
  }

  List<Widget> _mapSection(BuildContext context, PPColors c, NavController nav, List<Map<String, dynamic>> topics) {
    return [
      SectionHead('Topic map', key: AppTourTargets.youTopicMap),
      Text('Colour shows mastery. Tap a topic to practise or open its notes.',
          style: PPType.body(context, size: 13, color: c.muted, height: 1.35)),
      const SizedBox(height: 12),
      TopicMap(topics: topics, onTap: (t) => _openTopic(context, nav, t)),
      SectionHead('All topics as a table', action: showBreakdown ? 'Hide' : 'Show', onAction: () => setState(() => showBreakdown = !showBreakdown)),
      if (showBreakdown) _breakdown(context, c, topics),
    ];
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

  Widget _streakCard(BuildContext context, PPColors c, Map<String, dynamic> st) {
    final goal = math.max(1, asInt(st['daily_goal_questions'], 5));
    final today = asInt(st['today_distinct_questions'], asInt(st['today_attempts']));
    final done = asBool(st['today_done']);
    final progress = done ? 1.0 : (today / goal).clamp(0.0, 1.0);
    final flame = asStr(st['flame_state'], done ? 'active' : (today > 0 ? 'warning' : 'extinguished'));
    final left = (goal - today).clamp(0, goal).toInt();
    // Last 7 days from the activity calendar (oldest first).
    final cal = asList(home?['calendar']).map(asMap).toList();
    final last7 = cal.length >= 7 ? cal.sublist(cal.length - 7) : cal;
    const letters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    return PPCard(
      radius: 18,
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          StreakFlame(state: flame, progress: progress, accent: c.accent, off: c.line2, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text('${asInt(st['current'])}-day streak', style: PPType.display(context, size: 18, weight: FontWeight.w600)),
                ),
                if (!done && today > 0) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(999)),
                    child: Text('In progress', style: PPType.mono(context, size: 9.5, color: c.accent)),
                  ),
                ],
              ]),
              Text(done ? 'Today counts · best ${asInt(st['best'])}' : '$today of $goal today${left > 0 ? ' · $left more to keep it alive' : ''}',
                  style: PPType.body(context, size: 12.5, color: c.muted, height: 1.25)),
            ]),
          ),
        ]),
        if (last7.isNotEmpty) ...[
          const SizedBox(height: 10),
          Row(children: [
            for (var i = 0; i < last7.length; i++)
              Expanded(
                child: Builder(builder: (context) {
                  final day = last7[i];
                  final date = DateTime.tryParse(asStr(day['date']));
                  final count = asInt(day['attempts'], asInt(day['count']));
                  final wp = asInt(day['weighted_points'], count);
                  int lvl = asInt(day['level'], -1);
                  if (lvl < 0) {
                    lvl = wp <= 0 ? 0 : (wp < 5 ? 1 : (wp < 12 ? 2 : (wp < 24 ? 3 : 4)));
                  }
                  if (count > 0 && lvl == 0) lvl = 1;
                  lvl = lvl.clamp(0, 4);
                  final isToday = asBool(day['is_today']) || i == last7.length - 1;
                  const alphas = [0.0, 0.26, 0.52, 0.78, 1.0];
                  final fill = lvl == 0 ? c.paper : c.accent.withValues(alpha: alphas[lvl]);
                  final border = isToday
                      ? c.ink
                      : (lvl == 0 ? c.line2 : c.accent.withValues(alpha: (alphas[lvl] + 0.18).clamp(0.35, 1.0)));
                  return Column(children: [
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: fill,
                        shape: BoxShape.circle,
                        border: Border.all(color: border, width: isToday ? 1.8 : 1.5),
                        boxShadow: lvl >= 4
                            ? [BoxShadow(color: c.accent.withValues(alpha: 0.42), blurRadius: 8, spreadRadius: 0.5)]
                            : null,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      date == null ? '' : letters[date.weekday - 1],
                      style: PPType.body(
                        context,
                        size: 10.5,
                        color: isToday ? c.ink : c.muted,
                        weight: isToday ? FontWeight.w600 : FontWeight.w400,
                        height: 1,
                      ),
                    ),
                  ]);
                }),
              ),
          ]),
        ],
      ]),
    );
  }

  Widget _countdown(BuildContext context, PPColors c) {
    final p = plan;
    final enabled = p != null && asBool(p['enabled']);
    DateTime? first;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (enabled) {
      for (final e in asList(p['exam_calendar']).map(asMap)) {
        final d = DateTime.tryParse(asStr(e['exam_date']));
        if (d == null || d.isBefore(today)) continue;
        if (first == null || d.isBefore(first)) first = d;
      }
    }
    final label = p != null && asStr(p['curriculum_mode']) == 'meb_ib' ? 'IB Mocks' : 'IB Exams';
    final minutes = asInt(p?['effective_daily_minutes'], asInt(p?['daily_minutes_target']));
    final pace = asStr(p?['mode'], 'steady') == 'intensive' ? 'Intensive' : 'Steady';
    final dark = c.dark ? c : PPColors.build(PPTheme.midnight, accentFor(PPTheme.midnight, null));
    return Material(
      color: c.dark ? c.surface2 : c.ink,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => openStudyPlan(context).then((_) {
          if (mounted) _load();
        }),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(children: [
            if (first != null) ...[
              SizedBox(
                width: 52,
                child: Column(children: [
                  Text('${first.difference(today).inDays}', style: PPType.display(context, size: 26, weight: FontWeight.w600, color: c.dark ? c.ink : c.bg)),
                  Text('days', style: PPType.body(context, size: 11, color: dark.muted, height: 1.15)),
                ]),
              ),
              Container(width: 1, height: 34, color: dark.line2, margin: const EdgeInsets.symmetric(horizontal: 10)),
            ],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(first != null ? '$label · ${dmy(first.toIso8601String())}' : (enabled ? 'Set your exam dates' : 'Set up a study plan'),
                    style: PPType.body(context, size: 15, weight: FontWeight.w600, color: c.dark ? c.ink : c.bg, height: 1.3)),
                Text(enabled ? '$pace plan${minutes > 0 ? ' · $minutes min a day' : ''}' : 'Get daily stops on Today',
                    style: PPType.body(context, size: 13, color: dark.muted, height: 1.3)),
              ]),
            ),
            PPIcon('chev-right', size: 18, color: c.dark ? c.ink : c.bg),
          ]),
        ),
      ),
    );
  }

  /// Topics to focus on as one compact list: tap a row to practise, book icon to revise.
  Widget _focusList(BuildContext context, PPColors c, NavController nav, List<Map<String, dynamic>> recs) {
    return PPCard(
      radius: 16,
      padding: EdgeInsets.zero,
      child: Column(children: [
        for (var i = 0; i < recs.length; i++) _focusRow(context, c, nav, recs[i], first: i == 0),
      ]),
    );
  }

  Widget _focusRow(BuildContext context, PPColors c, NavController nav, Map<String, dynamic> r, {bool first = false}) {
    final pctN = asDoubleOrNull(r['mastery_pct']);
    final seen = pctN != null && asInt(r['attempted'], asInt(r['attempts'])) > 0;
    final double pct = pctN ?? 0.0;
    final subject = asStr(r['subject_name'], asStr(r['subject']));
    final topic = asStr(r['topic']);
    return Semantics(
      button: true,
      label: '$topic, ${shortSubject(subject)}, ${seen ? '${pct.round()}% mastery' : 'not started'}. Practise.',
      excludeSemantics: true,
      child: InkWell(
        onTap: () => nav.openBank(BankRequest(subject: subject, topic: topic, sort: 'weakest')),
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
          decoration: BoxDecoration(border: first ? null : Border(top: BorderSide(color: c.line))),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text(topic, maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.3)),
                  ),
                  const SizedBox(width: 8),
                  Text(seen ? '${pct.round()}%' : 'New', style: PPType.body(context, size: 14, weight: FontWeight.w600, color: seen ? c.ink : c.muted)),
                ]),
                Text(shortSubject(subject), style: PPType.body(context, size: 12.5, color: c.muted, height: 1.3)),
                const SizedBox(height: 6),
                AccentBar(seen ? pct / 100 : 0),
              ]),
            ),
            IconButton(
              tooltip: 'Revise $topic',
              onPressed: () => nav.openNote(subject: subject, topic: topic),
              icon: PPIcon('notes', size: 19, color: c.muted),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _activity(BuildContext context, PPColors c) {
    final cal = asList(home?['calendar']).map(asMap).toList();
    if (cal.isEmpty) return const SizedBox.shrink();
    // Columns of weeks (Mon..Sun), most recent 12 weeks.
    final byDate = <String, int>{};
    for (final d in cal) {
      final ds = asStr(d['date']);
      byDate[ds.length >= 10 ? ds.substring(0, 10) : ds] = asInt(d['count']);
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final start = today.subtract(Duration(days: 7 * 11 + (today.weekday - 1)));
    int level(int n) => n <= 0 ? 0 : (n < 3 ? 1 : (n < 6 ? 2 : (n < 10 ? 3 : 4)));
    Color shade(int l) => l == 0 ? c.surface2 : Color.lerp(c.accentSoft, c.accent, [0.0, 0.25, 0.5, 0.78, 1.0][l])!;
    final active = byDate.values.where((v) => v > 0).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text('Activity', style: PPType.display(context, size: 17, weight: FontWeight.w600))),
        MonoLabel('$active active days'),
      ]),
      const SizedBox(height: 10),
      LayoutBuilder(builder: (context, cons) {
        const gap = 4.0;
        final cell = ((cons.maxWidth - gap * 11) / 12).clamp(8.0, 38.0).toDouble();
        final gridW = cell * 12 + gap * 11;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            for (var w = 0; w < 12; w++) ...[
              Column(children: [
                for (var dd = 0; dd < 7; dd++)
                  Builder(builder: (context) {
                    final day = start.add(Duration(days: w * 7 + dd));
                    final key = '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
                    final future = day.isAfter(today);
                    final n = byDate[key] ?? 0;
                    return Tooltip(
                      message: '${dmy(key)}: $n questions',
                      child: Container(
                        width: cell,
                        height: cell,
                        margin: EdgeInsets.only(bottom: dd == 6 ? 0 : gap),
                        decoration: BoxDecoration(color: future ? Colors.transparent : shade(level(n)), borderRadius: BorderRadius.circular(4)),
                      ),
                    );
                  }),
              ]),
              if (w < 11) const SizedBox(width: gap),
            ],
          ]),
          const SizedBox(height: 8),
          SizedBox(
            width: gridW,
            child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              Text('Less', style: PPType.body(context, size: 11, color: c.muted)),
              const SizedBox(width: 4),
              for (var l = 0; l < 5; l++)
                Container(width: 11, height: 11, margin: const EdgeInsets.symmetric(horizontal: 2), decoration: BoxDecoration(color: shade(l), borderRadius: BorderRadius.circular(3))),
              const SizedBox(width: 4),
              Text('More', style: PPType.body(context, size: 11, color: c.muted)),
            ]),
          ),
        ]);
      }),
    ]);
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

  Widget _breakdown(BuildContext context, PPColors c, List<Map<String, dynamic>> topics) {
    return Column(children: [
      for (final t in topics)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(asStr(t['topic']), style: PPType.body(context, size: 14, weight: FontWeight.w500, height: 1.3)),
                Text(shortSubject(asStr(t['subject_name'], asStr(t['subject']))), style: PPType.body(context, size: 12, color: c.muted, height: 1.3)),
              ]),
            ),
            Text('${asInt(t['attempted'])}/${asInt(t['total'], asInt(t['total_questions']))}', style: PPType.mono(context, size: 12)),
            const SizedBox(width: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44),
              child: Text(asDoubleOrNull(t['mastery_pct']) == null ? '—' : '${asDoubleOrNull(t['mastery_pct'])!.round()}%',
                  textAlign: TextAlign.right, style: PPType.body(context, size: 14)),
            ),
          ]),
        ),
    ]);
  }
}
