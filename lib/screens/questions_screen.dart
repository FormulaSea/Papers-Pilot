import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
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
      (paper.isNotEmpty ? 1 : 0) +
      (difficulty.isNotEmpty ? 1 : 0) +
      (status.isNotEmpty ? 1 : 0) +
      (tz.isNotEmpty ? 1 : 0) +
      (yearMin != null ? 1 : 0) +
      (marksMin != null || marksMax != null ? 1 : 0) +
      (bookmarked ? 1 : 0);

  Map<String, String> query(int page, int pageSize, bool hasMySubjects) {
    final q = <String, String>{};
    if (subject.isNotEmpty) q['subject'] = subject;
    if (myOnly && hasMySubjects && subject.isEmpty) q['my_subjects_only'] = 'true';
    if (topics.length > 1) q['topics'] = topics.join('||');
    if (topics.length == 1) q['topic'] = topics.first;
    if (level.isNotEmpty) q['level'] = level;
    if (paper.isNotEmpty) q['paper'] = paper;
    if (difficulty.isNotEmpty) q['difficulty'] = difficulty;
    if (status.isNotEmpty) q['status'] = status;
    if (tz.isNotEmpty) q['tz'] = tz;
    if (yearMin != null) q['year_min'] = '$yearMin';
    if (marksMin != null) q['marks_min'] = '$marksMin';
    if (marksMax != null) q['marks_max'] = '$marksMax';
    if (bookmarked) q['bookmarked'] = 'true';
    if (search.isNotEmpty) q['search'] = search;
    q['sort'] = sort;
    q['page'] = '$page';
    q['page_size'] = '$pageSize';
    q['include_facets'] = '1';
    return q;
  }
}

class QuestionsScreen extends StatefulWidget {
  const QuestionsScreen({super.key});
  @override
  State<QuestionsScreen> createState() => _QuestionsScreenState();
}

class _QuestionsScreenState extends State<QuestionsScreen> {
  final f = BankFilters();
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
    _scroll.dispose();
    _searchTimer?.cancel();
    _warmTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final myGen = ++_loadGen;
    _warmTimer?.cancel();
    final s = context.read<AppState>();
    final hasMine = (s.user?.subjects ?? []).isNotEmpty;
    final query = f.query(1, pageSize, hasMine);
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
            if (r['facets'] != null) facets = asMap(r['facets']);
          });
        }
      }
    }

    setState(() {
      loading = true;
      error = null;
      page = 1;
    });
    try {
      final r = asMap(await s.api.get('/api/bank', query: query));
      if (!mounted || myGen != _loadGen) return;
      final loadedQs = asList(r['questions']).map((e) => Question(asMap(e))).toList();
      final totalMatch = asInt(r['total_matching'], asInt(r['total'], loadedQs.length));
      final rFacets = r['facets'] != null ? asMap(r['facets']) : null;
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
          marksMin: f.marksMin,
          marksMax: f.marksMax,
          tz: f.tz,
          bookmarked: f.bookmarked,
          search: f.search,
          sort: f.sort,
          page: 1,
          pageSize: pageSize,
        );
        final localQs = asList(local['questions']).map((x) => Question(asMap(x))).toList();
        final hasVault = (await s.store.readVaultMeta()).hasData;
        if (!mounted || myGen != _loadGen) return;
        setState(() {
          if (localQs.isNotEmpty || hasVault) {
            questions = localQs;
            total = asInt(local['total_matching'], localQs.length);
            totalPages = asInt(local['total_pages'], 1).clamp(1, 100000).toInt();
            if (local['facets'] != null) facets = asMap(local['facets']);
            servingOfflineVault = true;
            error = null;
          } else if (questions.isEmpty) {
            error = '${e.message}. Use Offline downloads in Settings to browse offline.';
          }
          loading = false;
        });
        return;
      }
      setState(() {
        if (questions.isEmpty) error = e.message;
        loading = false;
      });
    }
  }

  /// Appends the next page; also used by the one-at-a-time view.
  Future<List<Question>> _loadNextPage() async {
    if (loadingMore || loading || page >= totalPages) return const [];
    final myGen = _loadGen;
    final s = context.read<AppState>();
    setState(() => loadingMore = true);
    try {
      if (servingOfflineVault) {
        final local = await s.store.queryOfflineBank(
          subject: f.subject,
          topics: f.topics.toList(),
          level: f.level,
          paper: f.paper,
          difficulty: f.difficulty,
          status: f.status,
          yearMin: f.yearMin,
          marksMin: f.marksMin,
          marksMax: f.marksMax,
          tz: f.tz,
          bookmarked: f.bookmarked,
          search: f.search,
          sort: f.sort,
          page: page + 1,
          pageSize: pageSize,
        );
        final more = asList(local['questions']).map((e) => Question(asMap(e))).toList();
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
      final r = asMap(await s.api.get('/api/bank', query: f.query(page + 1, pageSize, hasMine)));
      final more = asList(r['questions']).map((e) => Question(asMap(e))).toList();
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

  void _applyRequest(BankRequest r) {
    _search.clear();
    f
      ..subject = r.subject
      ..topics = r.topic.isNotEmpty ? {r.topic} : {}
      ..status = r.status
      ..level = ''
      ..paper = ''
      ..difficulty = ''
      ..tz = ''
      ..yearMin = null
      ..marksMin = null
      ..marksMax = null
      ..search = ''
      ..bookmarked = false;
    if (r.sort.isNotEmpty) f.sort = r.sort;
    _load();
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
    if (!f.myOnly && f.subject.isEmpty) {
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
    if (f.level.isNotEmpty) out.add((f.level, () {
          f.level = '';
          reload();
        }));
    if (f.paper.isNotEmpty) out.add((f.paper, () {
          f.paper = '';
          reload();
        }));
    if (f.difficulty.isNotEmpty) out.add((capitalize(f.difficulty), () {
          f.difficulty = '';
          reload();
        }));
    if (f.status.isNotEmpty) {
      const names = {'unseen': 'Unseen', 'mistakes': 'Mistakes', 'correct': 'Mastered', 'bookmarked': 'Saved'};
      out.add((names[f.status] ?? f.status, () {
        f.status = '';
        reload();
      }));
    }
    if (f.bookmarked && f.status != 'bookmarked') {
      out.add(('Saved', () {
        f.bookmarked = false;
        reload();
      }));
    }
    if (f.tz.isNotEmpty) {
      out.add((f.tz, () {
        f.tz = '';
        reload();
      }));
    }
    if (f.yearMin != null) {
      out.add(('${f.yearMin}+', () {
        f.yearMin = null;
        reload();
      }));
    }
    if (f.marksMin != null || f.marksMax != null) {
      final lbl = f.marksMax != null ? '${f.marksMin ?? 1}–${f.marksMax}m' : '${f.marksMin}+m';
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
        WidgetsBinding.instance.addPostFrameCallback((_) => _applyRequest(req));
      } else if (!_started) {
        _started = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => _load());
      }
    }
    final wide = MediaQuery.of(context).size.width >= 700;
    final hp = wide ? 40.0 : 20.0;
    final chips = _activeChips();

    final header = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840),
        child: Padding(
          padding: EdgeInsets.fromLTRB(hp, 14, hp, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  decoration: ppInput(context, hint: 'Search Questions', prefix: Padding(
                    padding: const EdgeInsets.all(12),
                    child: PPIcon('search', size: 18, color: c.muted),
                  )).copyWith(
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.line)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.line)),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.ink, width: 1.4)),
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
              const SizedBox(width: 10),
              PPIconButton('filter',
                  tooltip: f.count > 0 ? 'Filters, ${f.count} on' : 'Filters',
                  size: 42,
                  onPressed: _openFilters,
                  badge: f.count > 0 ? CountBadge('${f.count}') : null),
            ]),
            const SizedBox(height: 10),
            SizedBox(
              height: 34,
              child: Row(children: [
                Expanded(
                  child: chips.isEmpty
                      ? Align(
                          alignment: Alignment.centerLeft,
                          child: Text(f.myOnly ? 'My subjects' : 'All IB', style: PPType.body(context, size: 13, color: c.muted)),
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
                                  padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
                                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                                    Text(chips[i].$1, style: PPType.body(context, size: 13, weight: FontWeight.w500, height: 1)),
                                    const SizedBox(width: 4),
                                    PPIcon('close', size: 14, color: c.ink),
                                  ]),
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
                const SizedBox(width: 8),
                Text(loading ? 'Loading…' : '$total found', style: PPType.body(context, size: 13, color: c.muted)),
              ]),
            ),
          ]),
        ),
      ),
    );

    Widget body;
    if (loading && questions.isEmpty) {
      body = const LoadingView(label: 'Loading questions');
    } else if (error != null && questions.isEmpty) {
      body = MessageView(title: 'Couldn\'t load questions', body: error, actionLabel: 'Try again', onAction: _load);
    } else if (questions.isEmpty) {
      body = MessageView(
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
            ..marksMin = null
            ..marksMax = null
            ..search = ''
            ..bookmarked = false
            ..subject = '';
          _load();
        },
      );
    } else {
      final feed = s.bankView == 'feed';
      body = RefreshIndicator(
        color: c.accent,
        onRefresh: _load,
        child: ListView.separated(
          controller: _scroll,
          physics: _drawingCards.isNotEmpty ? const NeverScrollableScrollPhysics() : null,
          padding: EdgeInsets.fromLTRB(hp, 8, hp, 16),
          itemCount: questions.length + 1,
          separatorBuilder: (_, __) => SizedBox(height: feed ? 28 : 10),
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
                    onDrawingActiveChanged: (active) => _onFeedDrawToggle(qItem.id, active),
                    onParentTwoFingerScroll: _scrollFeedBy,
                  )
                : _row(context, c, s, i);
            return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: child));
          },
        ),
      );
    }

    return Column(children: [
      header,
      if (loading && questions.isNotEmpty) LinearProgressIndicator(minHeight: 2, color: c.accent, backgroundColor: Colors.transparent),
      Expanded(child: body),
      ActionBar(children: [
        _packButton(context, c, s, nav),
        const SizedBox(width: 10),
        Expanded(
          child: PPButton('Start one at a time',
              kind: BtnKind.primary, trailingIcon: 'arrow-right', expand: true, height: 38, onPressed: questions.isEmpty ? null : () => _openPager(0)),
        ),
      ]),
    ]);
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
    final (label, fg, bg) = switch (q.status) {
      'correct' => ('Got it', c.ok, c.okSoft),
      'partial' => ('Partly', c.warn, c.warnSoft),
      'wrong' => ('Review again', c.bad, c.badSoft),
      _ => (q.attempts > 0 ? 'Seen' : 'New', c.sl, c.surface2),
    };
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
    final subjects = asList(facets['subjects']).map(asMap).toList();
    final topics = asList(facets['topics']).map(asMap).toList();
    final papers = asList(facets['papers']).map((e) => asStr(asMap(e)['name'])).where((e) => e.isNotEmpty).toList();
    final s = context.read<AppState>();
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        final c = PPColors.of(ctx);
        final view = ctx.watch<AppState>().bankView;
        Widget label(String t) => Padding(padding: const EdgeInsets.only(top: 20, bottom: 8), child: MonoLabel(t));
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
                    PPChip(st.$2, selected: f.status == st.$1, onTap: () => setSt(() => f.status = st.$1)),
                ]),
                label('Subject'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  PPChip('Any', selected: f.subject.isEmpty, onTap: () => setSt(() {
                        f.subject = '';
                        f.topics = {};
                      })),
                  for (final sj in subjects)
                    PPChip(shortSubject(asStr(sj['name'])),
                        icon: subjectIconKey(asStr(sj['name'])),
                        selected: f.subject == asStr(sj['name']),
                        onTap: () => setSt(() {
                              f.subject = asStr(sj['name']);
                              f.topics = {};
                            })),
                ]),
                if (topics.isNotEmpty) ...[
                  label('Syllabus topics'),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final t in topics.take(80))
                      PPChip('${asStr(t['name'])}${t['count'] != null ? ' · ${asInt(t['count'])}' : ''}',
                          selected: f.topics.contains(asStr(t['name'])),
                          onTap: () => setSt(() {
                                final n = asStr(t['name']);
                                if (!f.topics.remove(n)) f.topics.add(n);
                              })),
                  ]),
                ],
                label('Level'),
                WideSegmented<String>(options: const [('', 'Both'), ('HL', 'HL'), ('SL', 'SL')], value: f.level, onChanged: (v) => setSt(() => f.level = v)),
                label('Paper'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  PPChip('All', selected: f.paper.isEmpty, onTap: () => setSt(() => f.paper = '')),
                  for (final p in (papers.isEmpty ? const ['Paper 1', 'Paper 2', 'Paper 3'] : papers))
                    PPChip(p, selected: f.paper == p, onTap: () => setSt(() => f.paper = p)),
                ]),
                label('Difficulty'),
                WideSegmented<String>(
                  options: const [('', 'Any'), ('easy', 'Easy'), ('medium', 'Medium'), ('hard', 'Hard')],
                  value: f.difficulty,
                  onChanged: (v) => setSt(() => f.difficulty = v),
                ),
                label('Year'),
                WideSegmented<int?>(
                  options: const [(null, 'Any'), (2020, '2020+'), (2022, '2022+'), (2024, '2024+')],
                  value: f.yearMin,
                  onChanged: (v) => setSt(() => f.yearMin = v),
                ),
                label('Marks'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  PPChip('Any', selected: f.marksMin == null && f.marksMax == null, onTap: () => setSt(() {
                    f.marksMin = null;
                    f.marksMax = null;
                  })),
                  PPChip('1–3m', selected: f.marksMin == 1 && f.marksMax == 3, onTap: () => setSt(() {
                    f.marksMin = 1;
                    f.marksMax = 3;
                  })),
                  PPChip('4–8m', selected: f.marksMin == 4 && f.marksMax == 8, onTap: () => setSt(() {
                    f.marksMin = 4;
                    f.marksMax = 8;
                  })),
                  PPChip('9+m', selected: f.marksMin == 9 && f.marksMax == null, onTap: () => setSt(() {
                    f.marksMin = 9;
                    f.marksMax = null;
                  })),
                ]),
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
