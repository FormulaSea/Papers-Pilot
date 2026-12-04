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

/// Flashcards: dedicated Paper 1 MCQ flip cards with 4-tile A/B/C/D answer matrix,
/// plus Concept cards with embedded diagram support and SM-2 spaced repetition.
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

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final nav = context.watch<NavController>();
    if (nav.index == 1 && nav.practiceTab == 1 && !_started) {
      _started = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadMcq());
    }
    final wide = MediaQuery.of(context).size.width >= 700;
    final hp = wide ? 40.0 : 18.0;
    final count = deck == 'mcq'
        ? (card == null ? '' : '$page / $totalPages')
        : (concepts.isEmpty ? '' : (cDone ? 'Done' : '${cIndex + 1} / ${concepts.length}'));

    final top = Padding(
      padding: EdgeInsets.fromLTRB(hp, 14, hp, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: WideSegmented<String>(
              options: const [('mcq', 'Paper 1 MCQ'), ('concept', 'Concept cards')],
              value: deck,
              onChanged: _switchDeck,
            ),
          ),
          const SizedBox(width: 12),
          MonoLabel(count),
        ]),
        const SizedBox(height: 10),
        SizedBox(
          height: 36,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            PPChip('My subjects', selected: subject.isEmpty, onTap: () {
              setState(() => subject = '');
              _reload();
            }),
            for (final sj in subjects) ...[
              const SizedBox(width: 6),
              PPChip(shortSubject(sj), selected: subject == sj, onTap: () {
                setState(() => subject = sj);
                _reload();
              }),
            ],
            const SizedBox(width: 10),
            if (deck == 'mcq') ...[
              for (final st in const [('', 'All'), ('unseen', 'Unseen'), ('mistakes', 'Mistakes')]) ...[
                PPChip(st.$2, selected: status == st.$1, onTap: () {
                  setState(() => status = st.$1);
                  _loadMcq(toPage: 1);
                }),
                const SizedBox(width: 6),
              ],
              for (final lv in const [('HL', 'HL'), ('SL', 'SL')]) ...[
                PPChip(lv.$2, selected: level == lv.$1, onTap: () {
                  setState(() => level = level == lv.$1 ? '' : lv.$1);
                  _loadMcq(toPage: 1);
                }),
                const SizedBox(width: 6),
              ],
              PPChip('Saved', selected: bookmarkedOnly, onTap: () {
                setState(() => bookmarkedOnly = !bookmarkedOnly);
                _loadMcq(toPage: 1);
              }),
              const SizedBox(width: 6),
              PPChip(sort == 'weakest' ? 'Weakest' : (sort == 'random' ? 'Random' : 'Newest'), selected: sort != 'year_desc', onTap: () {
                setState(() {
                  sort = sort == 'year_desc' ? 'weakest' : (sort == 'weakest' ? 'random' : 'year_desc');
                  if (sort == 'random') seed = math.Random().nextInt(1 << 30);
                });
                _loadMcq(toPage: 1);
              }),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Shuffle',
                onPressed: () {
                  setState(() {
                    sort = 'random';
                    seed = math.Random().nextInt(1 << 30);
                  });
                  _loadMcq(toPage: 1);
                },
                icon: PPIcon('shuffle', size: 18, color: c.ink),
              ),
            ] else ...[
              PPChip('Due today', selected: dueOnly, onTap: () {
                setState(() => dueOnly = !dueOnly);
                _loadConcepts();
              }),
              const SizedBox(width: 6),
              for (final lv in const [('HL', 'HL'), ('SL', 'SL')]) ...[
                PPChip(lv.$2, selected: level == lv.$1, onTap: () {
                  setState(() => level = level == lv.$1 ? '' : lv.$1);
                  _loadConcepts();
                }),
                const SizedBox(width: 6),
              ],
              if (deckSources.isNotEmpty) ...[
                PPChip(
                  noteKey.isEmpty ? 'All decks' : '1 deck',
                  selected: noteKey.isNotEmpty,
                  onTap: () => _pickDeckSource(context),
                ),
                const SizedBox(width: 6),
              ],
              PPChip(generating ? 'Generating…' : 'Generate', icon: 'sparkle', onTap: generating ? null : _generateConcepts),
            ],
          ]),
        ),
      ]),
    );

    Widget body;
    if (loading && card == null && concepts.isEmpty) {
      body = const LoadingView();
    } else if (error != null) {
      body = MessageView(title: 'Couldn\'t load cards', body: error, actionLabel: 'Try again', onAction: _reload);
    } else if (deck == 'mcq') {
      body = card == null
          ? const MessageView(title: 'No cards here', body: 'Try another subject or status.')
          : _paper1Deck(context, c, hp, card!);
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
                  padding: EdgeInsets.fromLTRB(hp, 10, hp, 6),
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
                        PPIconButton('chev-left', tooltip: 'Previous card', size: 52, onPressed: cIndex > 0 ? () => setState(() => cIndex--) : null),
                        const SizedBox(width: 10),
                        Expanded(
                          child: PPButton('Show answer', kind: BtnKind.primary, expand: true, height: 52, onPressed: () => setState(() => flipped = true)),
                        ),
                      ],
              ),
            ]);
    }
    return Column(children: [top, Expanded(child: body)]);
  }

  void _pickDeckSource(BuildContext context) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.55,
        builder: (ctx, scroll) {
          final c = PPColors.of(ctx);
          return ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 28), children: [
            Text('Note decks', style: PPType.display(ctx, size: 22)),
            const SizedBox(height: 10),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('All decks', style: PPType.body(ctx, size: 15, weight: noteKey.isEmpty ? FontWeight.w600 : FontWeight.w400)),
              trailing: noteKey.isEmpty ? PPIcon('check', size: 18, color: c.accent) : null,
              onTap: () {
                Navigator.pop(ctx);
                setState(() => noteKey = '');
                _loadConcepts();
              },
            ),
            for (final ds in deckSources)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(asStr(ds['title'], asStr(ds['topic'])), maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.body(ctx, size: 15)),
                subtitle: Text(
                  '${shortSubject(asStr(ds['subject_name']))} · ${asInt(ds['card_count'])} cards',
                  style: PPType.body(ctx, size: 12, color: c.muted),
                ),
                trailing: noteKey == asStr(ds['note_key']) ? PPIcon('check', size: 18, color: c.accent) : null,
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => noteKey = asStr(ds['note_key']));
                  _loadConcepts();
                },
              ),
          ]);
        },
      ),
    );
  }

  /// Dedicated Paper 1 MCQ Flashcard with consistent front/back scale and 4-tile A/B/C/D answer matrix.
  Widget _paper1Deck(BuildContext context, PPColors c, double hp, Question q) {
    final official = q.mcqAnswer;
    final hasOfficial = RegExp(r'^[ABCD]$').hasMatch(official);
    final isCorrect = hasOfficial && p1Pick == official;
    final isWrong = hasOfficial && p1Pick != null && p1Pick != official;
    final metaLine = [q.sourceLine, q.level, if (q.topic.isNotEmpty) q.topic].where((x) => x.isNotEmpty).join(' · ');

    // High-contrast verdict colors for both Light/Ivory and Midnight themes.
    final okBg = c.dark ? const Color(0xFF143322) : c.okSoft;
    final okFg = c.dark ? const Color(0xFFBBF7D0) : c.ok;
    final badBg = c.dark ? const Color(0xFF3B181A) : c.badSoft;
    final badFg = c.dark ? const Color(0xFFFECACA) : c.bad;

    Widget cardBody;
    if (!p1Flipped) {
      cardBody = Column(
        key: const ValueKey('front'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(child: MonoLabel(metaLine.isEmpty ? 'Paper 1 MCQ' : metaLine)),
            if (q.marks > 0) MonoLabel('[${q.marks}m]', color: c.ink),
          ]),
          const SizedBox(height: 14),
          if (q.text.isNotEmpty) MathText(q.text, style: PPType.serif(context, size: 18.5)),
          for (final u in q.questionImages) ...[const SizedBox(height: 12), NetImage(u)],
          const SizedBox(height: 18),
          const MonoLabel('Choose your answer'),
          const SizedBox(height: 10),
          Row(children: [
            for (final letter in const ['A', 'B', 'C', 'D']) ...[
              Expanded(
                child: Material(
                  color: p1Pick == letter ? c.primary : c.surface2,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: p1Pick == letter ? c.primary : c.line2, width: 1.4),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _pickP1(letter),
                    child: SizedBox(
                      height: 54,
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
                ),
              ),
              if (letter != 'D') const SizedBox(width: 8),
            ],
          ]),
        ],
      );
    } else {
      cardBody = Column(
        key: const ValueKey('back'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(child: MonoLabel('ANSWER KEY · $metaLine')),
            if (q.marks > 0) MonoLabel('[${q.marks}m]', color: c.ink),
          ]),
          const SizedBox(height: 16),
          // Verdict banner (zero duplicate single-letter "A" stubs!)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: isCorrect ? okBg : (isWrong ? badBg : c.surface2),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: isCorrect ? c.ok : (isWrong ? c.bad : c.line2), width: 1.4),
            ),
            child: Row(children: [
              PPIcon(
                isCorrect ? 'check' : (isWrong ? 'close' : 'eye'),
                size: 20,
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
                    size: 15.5,
                    weight: FontWeight.w700,
                    color: isCorrect ? okFg : (isWrong ? badFg : c.ink),
                  ),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 18),
          // Scaled 4-tile A / B / C / D visual matrix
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
                      height: 82,
                      decoration: BoxDecoration(
                        color: tileBg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: tileBorder, width: rightTile || wrongTile ? 2 : 1),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            letter,
                            style: PPType.display(ctx, size: 28, weight: FontWeight.w700, color: tileFg),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            rightTile ? 'CORRECT' : (wrongTile ? 'YOURS' : ''),
                            style: PPType.mono(ctx, size: 9.5, color: tileFg, weight: FontWeight.w700),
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
            const SizedBox(height: 18),
            const MonoLabel('Explanation'),
            const SizedBox(height: 6),
            MathText(q.answer, style: PPType.body(context, size: 15, color: c.ink2)),
          ],
          for (final u in q.markschemeImages) ...[const SizedBox(height: 12), NetImage(u)],
        ],
      );
    }

    return Column(children: [
      Expanded(
        child: LayoutBuilder(builder: (context, cons) {
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(hp, 10, hp, 16),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 740, minHeight: math.max(360, cons.maxHeight - 28)),
                child: Material(
                  color: c.paper,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: c.line)),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: cardBody,
                    ),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
      ActionBar(border: true, children: [
        PPIconButton(
          'chev-left',
          tooltip: 'Previous card',
          size: 52,
          onPressed: page > 1 ? () => _loadMcq(toPage: page - 1) : null,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: PPButton(
            p1Flipped ? 'Show question' : 'Flip answer',
            icon: 'refresh',
            kind: p1Flipped ? BtnKind.outline : BtnKind.primary,
            expand: true,
            height: 52,
            onPressed: () => setState(() => p1Flipped = !p1Flipped),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: PPButton(
            page < totalPages ? 'Next card' : 'Start over',
            kind: p1Flipped ? BtnKind.primary : BtnKind.outline,
            trailingIcon: 'arrow-right',
            expand: true,
            height: 52,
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
          height: 58,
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
    return Semantics(
      button: true,
      label: flipped ? 'Answer. Tap to see the question' : 'Question. Tap to flip',
      child: GestureDetector(
        onTap: () => setState(() => flipped = !flipped),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 340, maxHeight: 520),
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
          decoration: BoxDecoration(
            color: c.paper,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: c.line),
            boxShadow: [
              BoxShadow(color: c.surface2, offset: const Offset(0, 10), spreadRadius: -4),
              BoxShadow(color: c.line, offset: const Offset(0, 10), spreadRadius: -5),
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
  }
}
