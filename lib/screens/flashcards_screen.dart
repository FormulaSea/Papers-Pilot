import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/math_text.dart';
import '../widgets/net_image.dart';

/// Focused Flashcards: edge-to-edge smart-trimmed Paper 1 MCQ flip cards with 4-tile A/B/C/D matrix,
/// plus Concept cards with embedded diagrams and FSRS spaced repetition.
class FlashcardsScreen extends StatefulWidget {
  const FlashcardsScreen({super.key});
  @override
  State<FlashcardsScreen> createState() => _FlashcardsScreenState();
}

class _FlashcardsScreenState extends State<FlashcardsScreen> {
  String deck = 'mcq';
  bool _started = false;

  // Paper 1 MCQ deck
  int page = 1;
  int totalPages = 1;
  int total = 0;
  Question? card;
  String subject = '';
  String status = '';
  String level = '';
  String sort = 'year_desc';
  int seed = math.Random().nextInt(1 << 30);
  List<String> subjects = [];
  bool loading = false;
  String? error;

  // Paper 1 interactive flip card state
  bool p1Flipped = false;
  String? p1Pick;
  bool p1Busy = false;
  DateTime _p1ShownAt = DateTime.now();

  // Concept deck
  List<Map<String, dynamic>> concepts = [];
  List<Map<String, dynamic>> deckSources = [];
  String noteKey = '';
  int cIndex = 0;
  bool flipped = false;
  bool cDone = false;
  bool dueOnly = true;
  bool generating = false;
  bool bookmarkedOnly = false;

  int get _activeFilterCount {
    if (deck == 'mcq') {
      return (subject.isNotEmpty ? 1 : 0) +
          (status.isNotEmpty ? 1 : 0) +
          (level.isNotEmpty ? 1 : 0) +
          (sort != 'year_desc' ? 1 : 0) +
          (bookmarkedOnly ? 1 : 0);
    }
    return (subject.isNotEmpty ? 1 : 0) + (level.isNotEmpty ? 1 : 0) + (noteKey.isNotEmpty ? 1 : 0) + (!dueOnly ? 1 : 0);
  }

  Future<void> _loadMcq({int? toPage}) async {
    final s = context.read<AppState>();
    if (toPage != null) page = toPage;
    final q = <String, String>{
      'page': '$page',
      'page_size': '1',
      'seed': '$seed',
      'sort': sort,
      if (subjects.isNotEmpty) 'include_facets': '0',
    };
    if (subject.isNotEmpty) q['subject'] = subject;
    if (subject.isEmpty && (s.user?.subjects ?? []).isNotEmpty) q['my_subjects_only'] = 'true';
    if (status.isNotEmpty) q['status'] = status;
    if (level.isNotEmpty) q['level'] = level;
    if (bookmarkedOnly) q['bookmarked'] = 'true';
    final cacheKey = 'p1fc:${q.entries.map((e) => '${e.key}=${e.value}').join('&')}';

    setState(() {
      loading = true;
      error = null;
      p1Flipped = false;
      p1Pick = null;
    });
    try {
      final r = asMap(await s.api.get('/api/paper1/flashcards', query: q));
      unawaited(s.store.writeJson(cacheKey, r));
      _applyMcqResponse(r);
    } on ApiException catch (e) {
      if (e.offline) {
        final localCards = await s.store.queryOfflinePaper1(
          subject: subject,
          status: status,
          bookmarked: bookmarkedOnly,
          limit: 500,
        );
        if (localCards.isNotEmpty && mounted) {
          final safeIdx = (page - 1).clamp(0, localCards.length - 1);
          final subjSet = localCards.map((m) => '${m['subject_name'] ?? ''}'.trim()).where((x) => x.isNotEmpty).toSet().toList()..sort();
          _applyMcqResponse({
            'cards': [localCards[safeIdx]],
            'total': localCards.length,
            'total_pages': localCards.length,
            'facets': {
              'subjects': subjSet.map((name) => {'name': name}).toList(),
            },
          });
          return;
        }
      }
      final cached = await s.store.readJson(cacheKey);
      if (cached is Map && mounted) {
        _applyMcqResponse(asMap(cached));
        return;
      }
      if (mounted) {
        setState(() {
          error = e.message;
          loading = false;
        });
      }
    }
  }

  void _applyMcqResponse(Map<String, dynamic> r) {
    final cards = asList(r['cards']).map((e) => Question(asMap(e))).toList();
    final f = asMap(r['facets']);
    if (!mounted) return;
    setState(() {
      card = cards.isEmpty ? null : cards.first;
      total = asInt(r['total'], cards.length);
      totalPages = math.max(1, asInt(r['total_pages'], total));
      if (subjects.isEmpty) {
        subjects = asList(f['subjects']).map((e) => asStr(asMap(e)['name'])).where((e) => e.isNotEmpty).toList();
      }
      _p1ShownAt = DateTime.now();
      p1Flipped = false;
      p1Pick = null;
      loading = false;
    });
  }

  Future<void> _pickP1(String letter) async {
    final q = card;
    if (q == null || p1Busy) return;
    final official = q.mcqAnswer;
    setState(() {
      p1Pick = letter;
      p1Flipped = true;
    });
    if (!RegExp(r'^[ABCD]$').hasMatch(official)) return;
    final s = context.read<AppState>();
    final ok = letter == official;
    final dur = DateTime.now().difference(_p1ShownAt).inSeconds.clamp(1, 3600);
    final passId = 'p1fc-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${q.id}';
    final body = {
      'status': ok ? 'correct' : 'wrong',
      'marks_earned': ok ? math.max(1, q.marks) : 0,
      'duration_sec': dur,
      'notes': 'MCQ:$letter',
      'pass_id': passId,
    };
    setState(() => p1Busy = true);
    final newSt = ok ? 'correct' : 'wrong';
    q.status = newSt;
    unawaited(s.store.updateOfflineQuestion(q.id, {
      'mastery_status': newSt,
      'attempts_count': q.attempts + 1,
      if (!ok) 'wrong_count': q.wrongCount + 1,
    }));
    unawaited(s.store.recordLocalAttempt(
      qid: q.id,
      subject: q.subject,
      topic: q.topic,
      status: newSt,
      marksAwarded: ok ? math.max(1, q.marks) : 0,
      maxMarks: math.max(1, q.marks),
    ));
    try {
      final r = asMap(await s.write(() => s.api.post('/api/bank/question/${q.id}/attempt', body)));
      if (r['question'] != null) q.raw.addAll(asMap(r['question']));
    } on ApiException catch (e) {
      if (e.offline) {
        await s.queueOfflineWrite(
          method: 'POST',
          path: '/api/bank/question/${q.id}/attempt',
          body: body,
          dedupeKey: 'attempt:${q.id}:$passId',
        );
      } else if (mounted) {
        toast(context, e.message);
      }
    } finally {
      if (mounted) setState(() => p1Busy = false);
    }
  }

  Future<void> _loadConcepts() async {
    final s = context.read<AppState>();
    final q = <String, String>{};
    if (dueOnly) q['due_only'] = 'true';
    if (subject.isNotEmpty) q['subject'] = subject;
    if (subject.isEmpty && (s.user?.subjects ?? []).isNotEmpty) q['my_subjects_only'] = 'true';
    if (level.isNotEmpty) q['level'] = level;
    if (noteKey.isNotEmpty) q['note_key'] = noteKey;
    final cacheKey = 'concepts:${q.entries.map((e) => '${e.key}=${e.value}').join('&')}';

    setState(() {
      loading = true;
      error = null;
      cDone = false;
    });
    try {
      final r = asMap(await s.api.get('/api/concept-cards', query: q));
      unawaited(s.store.writeJson(cacheKey, r));
      if (!mounted) return;
      setState(() {
        concepts = asList(r['cards']).map(asMap).toList();
        if (r['deck_sources'] != null) deckSources = asList(r['deck_sources']).map(asMap).toList();
        cIndex = 0;
        flipped = false;
        cDone = false;
        loading = false;
      });
    } on ApiException catch (e) {
      if (e.offline) {
        final localCards = await s.store.queryOfflineConcepts(
          subject: subject,
          level: level,
          noteKey: noteKey,
          dueOnly: dueOnly,
        );
        if (localCards.isNotEmpty && mounted) {
          setState(() {
            concepts = localCards;
            cIndex = 0;
            flipped = false;
            cDone = false;
            loading = false;
          });
          return;
        }
      }
      final cached = await s.store.readJson(cacheKey);
      if (cached is Map && mounted) {
        setState(() {
          concepts = asList(asMap(cached)['cards']).map(asMap).toList();
          cIndex = 0;
          flipped = false;
          cDone = false;
          loading = false;
        });
        return;
      }
      if (mounted) {
        setState(() {
          error = e.message;
          loading = false;
        });
      }
    }
  }

  Future<void> _generateConcepts() async {
    if (generating) return;
    final s = context.read<AppState>();
    setState(() => generating = true);
    try {
      final body = <String, dynamic>{};
      if (subject.isNotEmpty) body['subject'] = subject;
      await s.api.post('/api/concept-cards/generate', body);
      if (!mounted) return;
      toast(context, 'Generated concept cards from revision notes');
      await _loadConcepts();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => generating = false);
    }
  }

  Future<void> _rate(String rating) async {
    if (cIndex >= concepts.length) return;
    final s = context.read<AppState>();
    final c = concepts[cIndex];
    final cardId = asStr(c['card_id']);
    final ratingNum = switch (rating.toLowerCase()) { 'again' => 1, 'hard' => 2, 'good' => 3, 'easy' => 4, _ => int.tryParse(rating) ?? 3 };
    unawaited(s.store.updateOfflineConceptReview(cardId, ratingNum));
    try {
      await s.write(() => s.api.post('/api/concept-cards/${Uri.encodeComponent(cardId)}/review', {'rating': rating}));
    } on ApiException catch (e) {
      if (e.offline) {
        await s.queueOfflineWrite(
          method: 'POST',
          path: '/api/concept-cards/${Uri.encodeComponent(cardId)}/review',
          body: {'rating': rating},
          dedupeKey: 'cc_rev:$cardId',
        );
      } else {
        if (mounted) toast(context, e.message);
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      flipped = false;
      if (cIndex < concepts.length - 1) {
        cIndex++;
      } else {
        cDone = true;
      }
    });
  }

  void _reload() {
    if (deck == 'mcq') {
      _loadMcq(toPage: 1);
    } else {
      _loadConcepts();
    }
  }

  void _switchDeck(String d) {
    if (deck == d) return;
    setState(() => deck = d);
    if (d == 'mcq') {
      _loadMcq(toPage: 1);
    } else {
      _loadConcepts();
    }
  }

  String _ivl(Map<String, dynamic> card, String rating) {
    final m = asMap(card['next_intervals']);
    final v = asStr(m[rating]);
    return v.isEmpty ? '' : 'in $v';
  }

  Future<void> _openFilterSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        Widget lbl(String t) => Padding(padding: const EdgeInsets.only(top: 16, bottom: 8), child: MonoLabel(t));
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          maxChildSize: 0.92,
          builder: (ctx, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 28), children: [
            Row(children: [
              Expanded(child: Text(deck == 'mcq' ? 'Paper 1 filters' : 'Concept filters', style: PPType.display(ctx, size: 22, weight: FontWeight.w600))),
              PPButton('Reset', kind: BtnKind.ghost, onPressed: () => setSt(() {
                subject = '';
                status = '';
                level = '';
                sort = 'year_desc';
                bookmarkedOnly = false;
                noteKey = '';
                dueOnly = true;
              })),
            ]),
            lbl('Subject'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              PPChip('My subjects', selected: subject.isEmpty, onTap: () => setSt(() => subject = '')),
              for (final sj in subjects)
                PPChip(shortSubject(sj), selected: subject == sj, onTap: () => setSt(() => subject = sj)),
            ]),
            lbl('Level'),
            WideSegmented<String>(
              options: const [('', 'Both'), ('HL', 'HL'), ('SL', 'SL')],
              value: level,
              onChanged: (v) => setSt(() => level = v),
            ),
            if (deck == 'mcq') ...[
              lbl('Status'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final st in const [('', 'All'), ('unseen', 'Unseen'), ('mistakes', 'Mistakes')])
                  PPChip(st.$2, selected: status == st.$1, onTap: () => setSt(() => status = st.$1)),
                PPChip('Saved', selected: bookmarkedOnly, onTap: () => setSt(() => bookmarkedOnly = !bookmarkedOnly)),
              ]),
              lbl('Order'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final so in const [('year_desc', 'Newest'), ('year_asc', 'Oldest'), ('weakest', 'Weakest'), ('random', 'Random')])
                  PPChip(so.$2, selected: sort == so.$1, onTap: () => setSt(() {
                    sort = so.$1;
                    if (sort == 'random') seed = math.Random().nextInt(1 << 30);
                  })),
              ]),
            ] else ...[
              const SizedBox(height: 12),
              SwitchRow('Due today only', value: dueOnly, onChanged: (v) => setSt(() => dueOnly = v)),
              if (deckSources.isNotEmpty) ...[
                lbl('Revision note deck'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  PPChip('All decks', selected: noteKey.isEmpty, onTap: () => setSt(() => noteKey = '')),
                  for (final ds in deckSources.take(20))
                    PPChip(
                      asStr(ds['title'], asStr(ds['topic'])),
                      selected: noteKey == asStr(ds['note_key']),
                      onTap: () => setSt(() => noteKey = asStr(ds['note_key'])),
                    ),
                ]),
              ],
              const SizedBox(height: 16),
              PPButton(
                generating ? 'Generating…' : 'Generate cards from notes',
                icon: 'sparkle',
                expand: true,
                height: 46,
                busy: generating,
                onPressed: generating
                    ? null
                    : () {
                        Navigator.pop(ctx);
                        _generateConcepts();
                      },
              ),
            ],
            const SizedBox(height: 20),
            PPButton('Apply', kind: BtnKind.primary, expand: true, height: 40, onPressed: () => Navigator.pop(ctx)),
          ]),
        );
      }),
    );
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final nav = context.watch<NavController>();
    if (nav.index == 1 && nav.practiceTab == 1 && !_started) {
      _started = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadMcq());
    }
    final wide = MediaQuery.of(context).size.width >= 700;
    final hp = wide ? 40.0 : 8.0;
    final count = deck == 'mcq'
        ? (card == null ? '' : '$page / $totalPages')
        : (concepts.isEmpty ? '' : (cDone ? 'Done' : '${cIndex + 1} / ${concepts.length}'));
    final fCount = _activeFilterCount;

    // Single compact, focused 1-row top bar so the question/card commands the entire screen.
    final top = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: Padding(
          padding: EdgeInsets.fromLTRB(wide ? 32 : 12, 8, wide ? 32 : 12, 6),
          child: Row(children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  Segmented<String>(
                    dense: true,
                    options: const [('mcq', 'Paper 1'), ('concept', 'Concepts')],
                    value: deck,
                    onChanged: _switchDeck,
                  ),
                  if (subject.isNotEmpty || count.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Text(
                      subject.isNotEmpty ? shortSubject(subject) : count,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: PPType.mono(context, size: 11.5, color: c.muted),
                    ),
                  ],
                  if (subject.isNotEmpty && count.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    MonoLabel(count, size: 11),
                  ],
                ]),
              ),
            ),
            if (deck == 'mcq') ...[
              const SizedBox(width: 6),
              PPIconButton(
                'shuffle',
                tooltip: 'Shuffle',
                size: 34,
                onPressed: () {
                  setState(() {
                    sort = 'random';
                    seed = math.Random().nextInt(1 << 30);
                  });
                  _loadMcq(toPage: 1);
                },
              ),
            ],
            const SizedBox(width: 6),
            PPIconButton(
              'filter',
              tooltip: 'Filters',
              size: 34,
              onPressed: _openFilterSheet,
              badge: fCount > 0 ? CountBadge('$fCount') : null,
            ),
          ]),
        ),
      ),
    );

    Widget body;
    if (loading && card == null && concepts.isEmpty) {
      body = const LoadingView();
    } else if (error != null) {
      body = MessageView(title: 'Couldn\'t load cards', body: error, actionLabel: 'Try again', onAction: _reload);
    } else if (deck == 'mcq') {
      body = card == null
          ? MessageView(
              title: 'No cards match',
              body: 'Try resetting your filters.',
              actionLabel: fCount > 0 ? 'Reset filters' : null,
              onAction: () {
                setState(() {
                  subject = '';
                  status = '';
                  level = '';
                  bookmarkedOnly = false;
                });
                _loadMcq(toPage: 1);
              },
            )
          : _paper1Deck(context, c, hp, wide, card!);
    } else if (cDone) {
      body = MessageView(
        title: 'Deck complete!',
        body: 'You reviewed all ${concepts.length} concept cards in this session.',
        actionLabel: dueOnly ? 'Review all cards' : 'Restart deck',
        onAction: () {
          if (dueOnly) {
            setState(() => dueOnly = false);
            _loadConcepts();
          } else {
            setState(() {
              cIndex = 0;
              flipped = false;
              cDone = false;
            });
          }
        },
      );
    } else {
      body = concepts.isEmpty
          ? MessageView(
              title: dueOnly ? 'Nothing due today' : 'No concept cards yet',
              body: dueOnly ? 'Turn off "Due today" to review everything.' : 'Tap Generate to build cards from your revision notes.',
              actionLabel: dueOnly ? 'Show all cards' : 'Generate cards',
              onAction: dueOnly
                  ? () {
                      setState(() => dueOnly = false);
                      _loadConcepts();
                    }
                  : _generateConcepts,
            )
          : Column(children: [
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(wide ? 40 : 12, 6, wide ? 40 : 12, 6),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: _conceptCard(context, c, concepts[cIndex]),
                    ),
                  ),
                ),
              ),
              ActionBar(
                children: flipped
                    ? [
                        for (final r in const [('again', 'Again'), ('hard', 'Hard'), ('good', 'Good'), ('easy', 'Easy')]) ...[
                          Expanded(child: _rateBtn(context, c, r.$1, r.$2, concepts[cIndex])),
                          if (r.$1 != 'easy') const SizedBox(width: 8),
                        ],
                      ]
                    : [
                        PPIconButton('chev-left', tooltip: 'Previous card', size: 40, onPressed: cIndex > 0 ? () => setState(() => cIndex--) : null),
                        const SizedBox(width: 10),
                        Expanded(
                          child: PPButton('Show answer', kind: BtnKind.primary, expand: true, height: 40, onPressed: () => setState(() => flipped = true)),
                        ),
                      ],
              ),
            ]);
    }
    return Column(children: [top, Expanded(child: body)]);
  }

  /// Edge-to-edge, smart-trimmed Paper 1 MCQ card built for fast mobile reading & solving.
  Widget _paper1Deck(BuildContext context, PPColors c, double hp, bool wide, Question q) {
    final official = q.mcqAnswer;
    final hasOfficial = RegExp(r'^[ABCD]$').hasMatch(official);
    final isCorrect = hasOfficial && p1Pick == official;
    final isWrong = hasOfficial && p1Pick != null && p1Pick != official;
    final sourceShort = [q.sourceLine, q.level].where((x) => x.isNotEmpty).join(' · ');

    final okBg = c.dark ? const Color(0xFF143322) : c.okSoft;
    final okFg = c.dark ? const Color(0xFFBBF7D0) : c.ok;
    final badBg = c.dark ? const Color(0xFF3B181A) : c.badSoft;
    final badFg = c.dark ? const Color(0xFFFECACA) : c.bad;

    Widget cardBody;
    if (!p1Flipped) {
      cardBody = Column(
        key: ValueKey('front_${q.id}'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Clean 1-line meta header (never wraps into a noisy 3-line ALL-CAPS wall!)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Row(children: [
              Expanded(
                child: Text(
                  sourceShort.isNotEmpty ? sourceShort : shortSubject(q.subject),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PPType.mono(context, size: 11, color: c.muted),
                ),
              ),
              if (q.marks > 0) ...[
                const SizedBox(width: 8),
                MonoLabel('[${q.marks}m]', color: c.ink, size: 11),
              ],
            ]),
          ),
          if (q.topic.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Text(
                q.topic,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PPType.body(context, size: 12.5, color: c.muted, height: 1.2),
              ),
            ),
          // Tactile A / B / C / D answer pills — 2-pane beside question on landscape tablets, row below on phones/portrait
          Builder(builder: (ctx) {
            final sz = MediaQuery.sizeOf(ctx);
            final landscapeSplit = sz.width >= 900 && sz.width > sz.height;
            Widget buildChoiceTile(String letter, {double height = 44}) => Material(
                  color: p1Pick == letter ? c.primary : c.surface2,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: p1Pick == letter ? c.primary : c.line2, width: 1.4),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _pickP1(letter),
                    child: SizedBox(
                      height: height,
                      child: Center(
                        child: Text(
                          letter,
                          style: PPType.display(
                            context,
                            size: 20,
                            weight: FontWeight.w700,
                            color: p1Pick == letter ? c.onPrimary : c.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                );

            final stemWidget = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (q.text.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
                    child: MathText(q.text, style: PPType.serif(context, size: 18)),
                  ),
                for (final u in q.questionImages)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: NetImage(u, bleed: true, smartTrim: true),
                  ),
              ],
            );

            if (landscapeSplit) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 16, 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(flex: 6, child: stemWidget),
                    const SizedBox(width: 20),
                    Expanded(
                      flex: 4,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const MonoLabel('Choose answer'),
                          const SizedBox(height: 10),
                          Row(children: [
                            Expanded(child: buildChoiceTile('A', height: 64)),
                            const SizedBox(width: 10),
                            Expanded(child: buildChoiceTile('B', height: 64)),
                          ]),
                          const SizedBox(height: 10),
                          Row(children: [
                            Expanded(child: buildChoiceTile('C', height: 64)),
                            const SizedBox(width: 10),
                            Expanded(child: buildChoiceTile('D', height: 64)),
                          ]),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                stemWidget,
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
                  child: Row(children: [
                    for (final letter in const ['A', 'B', 'C', 'D']) ...[
                      Expanded(child: buildChoiceTile(letter)),
                      if (letter != 'D') const SizedBox(width: 8),
                    ],
                  ]),
                ),
              ],
            );
          }),
        ],
      );
    } else {
      cardBody = Padding(
        key: ValueKey('back_${q.id}'),
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                child: Text(
                  'ANSWER KEY · ${sourceShort.isNotEmpty ? sourceShort : shortSubject(q.subject)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PPType.mono(context, size: 11, color: c.muted),
                ),
              ),
              if (q.marks > 0) MonoLabel('[${q.marks}m]', color: c.ink, size: 11),
            ]),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: isCorrect ? okBg : (isWrong ? badBg : c.surface2),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: isCorrect ? c.ok : (isWrong ? c.bad : c.line2), width: 1.4),
              ),
              child: Row(children: [
                PPIcon(
                  isCorrect ? 'check' : (isWrong ? 'close' : 'eye'),
                  size: 19,
                  color: isCorrect ? okFg : (isWrong ? badFg : c.ink),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    isCorrect
                        ? 'Correct — $official'
                        : isWrong
                            ? 'You picked $p1Pick · Official answer is $official'
                            : (hasOfficial ? 'Official answer: $official' : 'Markscheme'),
                    style: PPType.body(
                      context,
                      size: 15,
                      weight: FontWeight.w700,
                      color: isCorrect ? okFg : (isWrong ? badFg : c.ink),
                    ),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 14),
            if (hasOfficial)
              Row(children: [
                for (final letter in const ['A', 'B', 'C', 'D']) ...[
                  Expanded(
                    child: Builder(builder: (ctx) {
                      final rightTile = letter == official;
                      final wrongTile = p1Pick == letter && letter != official;
                      final tileBg = rightTile ? okBg : (wrongTile ? badBg : c.surface2);
                      final tileBorder = rightTile ? c.ok : (wrongTile ? c.bad : c.line);
                      final tileFg = rightTile ? okFg : (wrongTile ? badFg : c.muted);
                      return Container(
                        height: 78,
                        decoration: BoxDecoration(
                          color: tileBg,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: tileBorder, width: rightTile || wrongTile ? 2 : 1),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(letter, style: PPType.display(ctx, size: 26, weight: FontWeight.w700, color: tileFg)),
                            const SizedBox(height: 2),
                            Text(
                              rightTile ? 'CORRECT' : (wrongTile ? 'YOURS' : ''),
                              style: PPType.mono(ctx, size: 9, color: tileFg, weight: FontWeight.w700),
                            ),
                          ],
                        ),
                      );
                    }),
                  ),
                  if (letter != 'D') const SizedBox(width: 8),
                ],
              ]),
            if (q.answer.isNotEmpty) ...[
              const SizedBox(height: 16),
              const MonoLabel('Explanation'),
              const SizedBox(height: 6),
              MathText(q.answer, style: PPType.body(context, size: 15, color: c.ink2)),
            ],
            for (final u in q.markschemeImages) ...[
              const SizedBox(height: 10),
              NetImage(u, bleed: true, smartTrim: true),
            ],
          ],
        ),
      );
    }

    return Column(children: [
      if (loading) LinearProgressIndicator(minHeight: 2, color: c.accent, backgroundColor: Colors.transparent),
      Expanded(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(hp, 4, hp, 12),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 740),
              child: Material(
                color: c.paper,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(wide ? 20 : 14),
                  side: BorderSide(color: c.line),
                ),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  child: cardBody,
                ),
              ),
            ),
          ),
        ),
      ),
      ActionBar(border: true, children: [
        PPIconButton(
          'chev-left',
          tooltip: 'Previous card',
          size: 40,
          onPressed: page > 1 ? () => _loadMcq(toPage: page - 1) : null,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: PPButton(
            p1Flipped ? 'Question' : 'Flip answer',
            icon: 'refresh',
            kind: p1Flipped ? BtnKind.outline : BtnKind.primary,
            expand: true,
            height: 40,
            onPressed: () => setState(() => p1Flipped = !p1Flipped),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: PPButton(
            page < totalPages ? 'Next' : 'Restart',
            kind: p1Flipped ? BtnKind.primary : BtnKind.outline,
            trailingIcon: 'arrow-right',
            expand: true,
            height: 40,
            onPressed: () => _loadMcq(toPage: page < totalPages ? page + 1 : 1),
          ),
        ),
      ]),
    ]);
  }

  Widget _rateBtn(BuildContext context, PPColors c, String rating, String label, Map<String, dynamic> card) {
    final col = rating == 'again' ? c.bad : (rating == 'hard' ? c.warn : (rating == 'easy' ? c.ok : c.ink));
    final sub = _ivl(card, rating);
    return Material(
      color: c.paper,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c.line)),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _rate(rating),
        child: SizedBox(
          height: 46,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(label, style: PPType.body(context, size: 14, weight: FontWeight.w600, color: col, height: 1.1)),
            if (sub.isNotEmpty) Text(sub, style: PPType.body(context, size: 11, color: c.muted, height: 1.3)),
          ]),
        ),
      ),
    );
  }

  Widget _conceptCard(BuildContext context, PPColors c, Map<String, dynamic> card) {
    final type = asStr(card['card_type']).replaceAll('_', ' ');
    return LayoutBuilder(builder: (context, cons) {
      final availH = cons.maxHeight.isFinite ? cons.maxHeight : 540.0;
      final minH = math.min(220.0, availH);
      final maxH = math.max(minH, math.min(680.0, availH * 0.94));
      return Semantics(
        button: true,
        label: flipped ? 'Answer. Tap to see the question' : 'Question. Tap to flip',
        child: GestureDetector(
          onTap: () => setState(() => flipped = !flipped),
          child: Container(
            width: double.infinity,
            constraints: BoxConstraints(minHeight: minH, maxHeight: maxH),
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
            decoration: BoxDecoration(
              color: c.paper,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: c.line),
              boxShadow: [
                BoxShadow(color: c.surface2, offset: const Offset(0, 8), spreadRadius: -4),
                BoxShadow(color: c.line, offset: const Offset(0, 8), spreadRadius: -5),
              ],
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              MonoLabel(
                '${flipped ? 'Answer' : 'Question'} · ${shortSubject(asStr(card['subject_name']))}${asStr(card['topic']).isNotEmpty ? ' · ${asStr(card['topic'])}' : ''}',
              ),
              if (type.isNotEmpty) Text(capitalize(type), style: PPType.body(context, size: 12, color: c.muted)),
              const SizedBox(height: 10),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    child: MathText(
                      asStr(flipped ? card['back_text'] : card['front_text']),
                      style: PPType.serif(context, size: flipped ? 18 : 22),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  PPIcon('refresh', size: 15, color: c.muted),
                  const SizedBox(width: 6),
                  Text(flipped ? 'Tap to see the question' : 'Tap to flip', style: PPType.body(context, size: 13, color: c.muted)),
                ]),
              ),
            ]),
          ),
        ),
      );
    });
  }
}
