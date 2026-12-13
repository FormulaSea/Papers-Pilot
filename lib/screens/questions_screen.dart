import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/app_tour.dart';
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
  bool _showBottomBar = true;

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
      ..paper = r.paper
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

  List<Question> _pickTimedQuestions(int minutes) {
    final budget = (minutes / 1.2).floor();
    final pick = <Question>[];
    var marks = 0;
    for (final q in questions) {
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
  void _startTimed(int minutes) {
    if (questions.isEmpty) return;
    final pick = _pickTimedQuestions(minutes);
    if (pick.isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PracticeSession(title: '$minutes-minute paper', questions: pick, timedMinutes: minutes),
    ));
  }

  void _openTimedSheet() {
    if (questions.isEmpty) return;
    final c = PPColors.of(context);
    final scope = f.subject.isNotEmpty ? shortSubject(f.subject) : (f.myOnly ? 'My subjects' : 'All IB');
    showModalBottomSheet<void>(
      context: context,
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
              for (final m in const [15, 30, 60]) ...[
                Builder(builder: (_) {
                  final pick = _pickTimedQuestions(m);
                  final totalM = pick.fold<int>(0, (sum, q) => sum + (q.marks < 1 ? 1 : q.marks));
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: cc.surface2,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: cc.line)),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          Navigator.pop(ctx);
                          _startTimed(m);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          child: Row(children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                              decoration: BoxDecoration(color: m == 60 ? cc.accent : cc.paper, borderRadius: BorderRadius.circular(9)),
                              child: Text('$m min',
                                  style: PPType.mono(ctx, size: 12, weight: FontWeight.w700, color: m == 60 ? cc.onAccent : cc.ink)),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text('${pick.length} question${pick.length == 1 ? '' : 's'} · $totalM mark${totalM == 1 ? '' : 's'}',
                                    style: PPType.body(ctx, size: 14, weight: FontWeight.w600)),
                                Text(
                                  m == 15 ? 'Quick sprint' : (m == 30 ? 'Half-paper drill' : 'Full exam block'),
                                  style: PPType.body(ctx, size: 12, color: cc.muted),
                                ),
                              ]),
                            ),
                            PPIcon('arrow-right', size: 17, color: cc.ink),
                          ]),
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ]),
          ),
        );
      },
    );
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
    final screenW = MediaQuery.of(context).size.width;
    final wide = screenW >= 700;
    final hp = wide ? 40.0 : 16.0;
    // Tablets: two columns of question cards, as on the website.
    final twoCol = screenW >= 1100 && s.bankView != 'feed';
    final listMax = twoCol ? 1120.0 : 840.0;
    final chips = _activeChips();
    final feed = s.bankView == 'feed';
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
            padding: EdgeInsets.fromLTRB(hp, 8, hp, 4),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _search,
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
                tooltip: 'Timed paper',
                size: 44,
                onPressed: questions.isEmpty ? null : _openTimedSheet,
              ),
              const SizedBox(width: 6),
              PPIconButton('filter',
                  tooltip: f.count > 0 ? 'Filters, ${f.count} on' : 'Filters',
                  size: 44,
                  onPressed: _openFilters,
                  badge: f.count > 0 ? CountBadge('${f.count}') : null),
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
            key: AppTourTargets.questionsFilter,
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
        child: MessageView(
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
                    onDrawingActiveChanged: (active) => _onFeedDrawToggle(qItem.id, active),
                    onParentTwoFingerScroll: _scrollFeedBy,
                  )
                : _row(context, c, s, i);
            return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: child));
          },
        ),
      );
    }

    final barVisible = _showBottomBar || questions.isEmpty;

    return Column(children: [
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
              cacheExtent: feed ? 2400 : 800,
              slivers: [
                searchSliver,
                statusSliver,
                contentSliver,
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
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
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

    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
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
