import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

/// Paper 1 MCQ and syllabus Concept flashcards with responsive phone/tablet sizing.
class FlashcardsScreen extends StatefulWidget {
  const FlashcardsScreen({super.key});
  @override
  State<FlashcardsScreen> createState() => _FlashcardsScreenState();
}

class _FlashcardsScreenState extends State<FlashcardsScreen> {
  static const int _batchSize = 12;
  static final RegExp _imgTokenRe = RegExp(r'\[\[IMG:([^\]]+)\]\]');

  String deck = 'mcq';
  bool _started = false;

  // Paper 1 MCQ deck (batched for instant Prev/Next switching)
  int batchPage = 1;
  int totalBatches = 1;
  int total = 0;
  List<Question> mcqBatch = [];
  int mcqIdx = 0;
  bool _mcqFallbackAllSubjects = false;
  String subject = '';
  String status = '';
  String level = '';
  String sort = 'year_desc';
  int seed = math.Random().nextInt(1 << 30);
  List<String> subjects = [];
  bool loading = false;
  String? error;

  // Paper 1 interactive flip state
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
  bool dueOnly = false;
  bool generating = false;
  bool bookmarkedOnly = false;

  Question? get card => (mcqIdx >= 0 && mcqIdx < mcqBatch.length) ? mcqBatch[mcqIdx] : null;
  int get _globalMcqIndex => ((batchPage - 1) * _batchSize) + mcqIdx + 1;

  int get _activeFilterCount {
    if (deck == 'mcq') {
      return (subject.isNotEmpty ? 1 : 0) +
          (status.isNotEmpty ? 1 : 0) +
          (level.isNotEmpty ? 1 : 0) +
          (sort != 'year_desc' ? 1 : 0) +
          (bookmarkedOnly ? 1 : 0);
    }
    return (subject.isNotEmpty ? 1 : 0) + (level.isNotEmpty ? 1 : 0) + (noteKey.isNotEmpty ? 1 : 0) + (dueOnly ? 1 : 0);
  }

  Future<void> _loadMcq({int? toBatch, int startIdx = 0, bool resetSubjectFallback = false}) async {
    final s = context.read<AppState>();
    if (toBatch != null) batchPage = toBatch;
    if (resetSubjectFallback) _mcqFallbackAllSubjects = false;
    final useMySubjects = subject.isEmpty && !_mcqFallbackAllSubjects && (s.user?.subjects ?? []).isNotEmpty;
    final q = <String, String>{
      'page': '$batchPage',
      'page_size': '$_batchSize',
      'seed': '$seed',
      'sort': sort,
      if (subjects.isNotEmpty) 'include_facets': '0',
    };
    if (subject.isNotEmpty) q['subject'] = subject;
    if (useMySubjects) q['my_subjects_only'] = 'true';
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
      var r = asMap(await s.api.get('/api/paper1/flashcards', query: q));
      var gotTotal = asInt(r['total'], asList(r['cards']).length);
      // If user's configured subjects have <=1 Paper 1 MCQ (e.g. non-MCQ subjects), broaden cleanly to all Paper 1 subjects.
      if (useMySubjects && gotTotal <= 1 && status.isEmpty && level.isEmpty && !bookmarkedOnly) {
        final qAll = Map<String, String>.from(q)..remove('my_subjects_only');
        final rAll = asMap(await s.api.get('/api/paper1/flashcards', query: qAll));
        if (asInt(rAll['total'], asList(rAll['cards']).length) > gotTotal) {
          _mcqFallbackAllSubjects = true;
          r = rAll;
        }
      }
      unawaited(s.store.writeJson(cacheKey, r));
      _applyMcqResponse(r, startIdx: startIdx);
    } on ApiException catch (e) {
      if (e.offline) {
        final localCards = await s.store.queryOfflinePaper1(
          subject: subject,
          status: status,
          bookmarked: bookmarkedOnly,
          limit: 500,
        );
        if (localCards.isNotEmpty && mounted) {
          final subjSet = localCards
              .map((m) => '${m['subject_name'] ?? ''}'.trim())
              .where((x) => x.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
          final totalB = math.max(1, (localCards.length / _batchSize).ceil());
          final safeBatch = batchPage.clamp(1, totalB);
          final from = (safeBatch - 1) * _batchSize;
          final slice = localCards.sublist(from, math.min(localCards.length, from + _batchSize));
          batchPage = safeBatch;
          _applyMcqResponse({
            'cards': slice,
            'total': localCards.length,
            'total_pages': totalB,
            'facets': {
              'subjects': subjSet.map((name) => {'name': name}).toList(),
            },
          }, startIdx: startIdx);
          return;
        }
      }
      final cached = await s.store.readJson(cacheKey);
      if (cached is Map && mounted) {
        _applyMcqResponse(asMap(cached), startIdx: startIdx);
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

  void _applyMcqResponse(Map<String, dynamic> r, {int startIdx = 0}) {
    final cards = asList(r['cards']).map((e) => Question(asMap(e))).toList();
    final f = asMap(r['facets']);
    if (!mounted) return;
    setState(() {
      mcqBatch = cards;
      mcqIdx = cards.isEmpty ? 0 : startIdx.clamp(0, cards.length - 1);
      total = asInt(r['total'], cards.length);
      totalBatches = math.max(1, asInt(r['total_pages'], math.max(1, (total / _batchSize).ceil())));
      if (subjects.isEmpty) {
        subjects = asList(f['subjects']).map((e) => asStr(asMap(e)['name'])).where((e) => e.isNotEmpty).toList();
      }
      _p1ShownAt = DateTime.now();
      p1Flipped = false;
      p1Pick = null;
      loading = false;
    });
  }

  void _prevMcq() {
    if (mcqIdx > 0) {
      setState(() {
        mcqIdx--;
        p1Flipped = false;
        p1Pick = null;
        _p1ShownAt = DateTime.now();
      });
    } else if (batchPage > 1) {
      _loadMcq(toBatch: batchPage - 1, startIdx: _batchSize - 1);
    }
  }

  void _nextMcq() {
    if (mcqIdx < mcqBatch.length - 1) {
      setState(() {
        mcqIdx++;
        p1Flipped = false;
        p1Pick = null;
        _p1ShownAt = DateTime.now();
      });
    } else if (batchPage < totalBatches) {
      _loadMcq(toBatch: batchPage + 1, startIdx: 0);
    } else {
      _loadMcq(toBatch: 1, startIdx: 0);
    }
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
      if (e.offline || e.status == 502 || e.status == 503 || e.status == 504) {
        final localCards = await s.store.queryOfflineConcepts(
          subject: subject,
          level: level,
          noteKey: noteKey,
          dueOnly: dueOnly,
        );
        final hasVault = (await s.store.readVaultMeta()).hasData;
        if ((localCards.isNotEmpty || hasVault) && mounted) {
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

  Future<void> _generateConcepts({bool forceRebuild = false}) async {
    if (generating) return;
    final s = context.read<AppState>();
    if (s.user?.isAdmin != true) return;
    setState(() => generating = true);
    try {
      int selectedNoteId = 0;
      if (noteKey.isNotEmpty) {
        for (final ds in deckSources) {
          if (asStr(ds['note_key']) == noteKey) {
            selectedNoteId = asInt(ds['note_id']);
            break;
          }
        }
      }
      final body = <String, dynamic>{
        'use_ai': true,
        if (selectedNoteId > 0) 'note_id': selectedNoteId,
        if (forceRebuild) 'force_rebuild': true,
      };
      if (selectedNoteId == 0 && subject.isNotEmpty) body['subject'] = subject;
      final res = asMap(await s.api.post('/api/concept-cards/generate', body));
      if (!mounted) return;
      final bg = asInt(res['queued_background']);
      toast(
        context,
        bg > 0
            ? 'Deck updated · $bg more topics refreshing in background'
            : (forceRebuild ? 'Deck rebuilt' : 'Deck ready'),
      );
      await _loadConcepts();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => generating = false);
    }
  }

  bool _ratingBusy = false;

  Future<void> _rate(String rating) async {
    if (_ratingBusy || cIndex >= concepts.length) return;
    _ratingBusy = true;
    final s = context.read<AppState>();
    final c = concepts[cIndex];
    final cardId = asStr(c['card_id']);
    final ratingNum = switch (rating.toLowerCase()) { 'again' => 1, 'hard' => 2, 'good' => 3, 'easy' => 4, _ => int.tryParse(rating) ?? 3 };
    unawaited(s.store.updateOfflineConceptReview(cardId, ratingNum));
    try {
      await s.write(() => s.api.post('/api/concept-cards/${Uri.encodeComponent(cardId)}/review', {'rating': rating}));
    } on ApiException catch (e) {
      if (e.offline || e.status == 502 || e.status == 503 || e.status == 504) {
        await s.queueOfflineWrite(
          method: 'POST',
          path: '/api/concept-cards/${Uri.encodeComponent(cardId)}/review',
          body: {'rating': rating},
          dedupeKey: 'cc_rev:$cardId',
        );
      } else {
        _ratingBusy = false;
        if (mounted) toast(context, e.message);
        return;
      }
    }
    _ratingBusy = false;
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
      _loadMcq(toBatch: 1, startIdx: 0, resetSubjectFallback: true);
    } else {
      _loadConcepts();
    }
  }

  void _switchDeck(String d) {
    if (deck == d) return;
    setState(() => deck = d);
    if (d == 'mcq') {
      _loadMcq(toBatch: 1, startIdx: 0);
    } else {
      _loadConcepts();
    }
  }

  String _ivl(Map<String, dynamic> card, String rating) {
    final m = asMap(card['next_intervals']);
    final v = asStr(m[rating]).trim();
    if (v.isEmpty) return '';
    return v
        .replaceAll(' mins', 'm')
        .replaceAll(' min', 'm')
        .replaceAll(' hrs', 'h')
        .replaceAll(' hr', 'h')
        .replaceAll(' days', 'd')
        .replaceAll(' day', 'd');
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
                dueOnly = false;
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
                lbl('Topic'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  PPChip('All topics', selected: noteKey.isEmpty, onTap: () => setSt(() => noteKey = '')),
                  for (final ds in deckSources.take(20))
                    PPChip(
                      asStr(ds['title'], asStr(ds['topic'])),
                      selected: noteKey == asStr(ds['note_key']),
                      onTap: () => setSt(() => noteKey = asStr(ds['note_key'])),
                    ),
                ]),
              ],
              if (context.read<AppState>().user?.isAdmin == true) ...[
                const SizedBox(height: 16),
                PPButton(
                  generating ? 'Building…' : 'Build deck (Admin)',
                  icon: 'sparkle',
                  expand: true,
                  height: 44,
                  busy: generating,
                  onPressed: generating
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          _generateConcepts();
                        },
                ),
                const SizedBox(height: 8),
                PPButton(
                  generating ? 'Rebuilding…' : 'Rebuild deck (AI)',
                  icon: 'refresh',
                  kind: BtnKind.outline,
                  expand: true,
                  height: 42,
                  busy: generating,
                  onPressed: generating
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          _generateConcepts(forceRebuild: true);
                        },
                ),
              ],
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
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadMcq(toBatch: 1, startIdx: 0));
    }
    final screenW = MediaQuery.sizeOf(context).width;
    final isPhone = screenW < 600;
    final wide = screenW >= 700;
    final hp = wide ? 40.0 : (isPhone ? 4.0 : 12.0);
    final count = deck == 'mcq'
        ? (card == null ? '' : '$_globalMcqIndex / ${math.max(total, mcqBatch.length)}')
        : (concepts.isEmpty ? '' : (cDone ? 'Done' : '${cIndex + 1} / ${concepts.length}'));
    final fCount = _activeFilterCount;

    final top = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: Padding(
          padding: EdgeInsets.fromLTRB(wide ? 32 : 10, 6, wide ? 32 : 10, 4),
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
                  _loadMcq(toBatch: 1, startIdx: 0);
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
              title: 'No matching cards',
              body: 'Adjust your filters to see more questions.',
              actionLabel: fCount > 0 ? 'Reset' : null,
              onAction: () {
                setState(() {
                  subject = '';
                  status = '';
                  level = '';
                  bookmarkedOnly = false;
                });
                _loadMcq(toBatch: 1, startIdx: 0);
              },
            )
          : _paper1Deck(context, c, hp, isPhone, wide, card!);
    } else if (cDone) {
      body = MessageView(
        title: 'All done',
        body: '${concepts.length} cards reviewed.',
        actionLabel: dueOnly ? 'Show all cards' : 'Restart',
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
              title: dueOnly ? 'Nothing due today' : 'No cards yet',
              body: dueOnly
                  ? 'Turn off "Due today only" to review all cards.'
                  : (context.read<AppState>().user?.isAdmin == true
                      ? 'Build cards from your revision notes.'
                      : 'Pick another subject or topic in filters, or check back soon.'),
              actionLabel: dueOnly
                  ? 'Show all cards'
                  : (context.read<AppState>().user?.isAdmin == true ? 'Build deck' : null),
              onAction: dueOnly
                  ? () {
                      setState(() => dueOnly = false);
                      _loadConcepts();
                    }
                  : (context.read<AppState>().user?.isAdmin == true ? _generateConcepts : null),
            )
          : Column(children: [
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(wide ? 40 : 10, 4, wide ? 40 : 10, 4),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: _conceptCard(context, c, concepts[cIndex], isPhone),
                    ),
                  ),
                ),
              ),
              ActionBar(
                children: flipped
                    ? [
                        for (final r in const [('again', 'Again'), ('hard', 'Hard'), ('good', 'Good'), ('easy', 'Easy')]) ...[
                          Expanded(child: _rateBtn(context, c, r.$1, r.$2, concepts[cIndex], isPhone)),
                          if (r.$1 != 'easy') SizedBox(width: isPhone ? 6 : 8),
                        ],
                      ]
                    : [
                        PPIconButton('chev-left', tooltip: 'Previous', size: isPhone ? 36 : 40, onPressed: cIndex > 0 ? () => setState(() => cIndex--) : null),
                        const SizedBox(width: 8),
                        Expanded(
                          child: PPButton(
                            'Show answer',
                            kind: BtnKind.primary,
                            expand: true,
                            height: isPhone ? 36 : 40,
                            onPressed: () => setState(() => flipped = true),
                          ),
                        ),
                      ],
              ),
            ]);
    }
    return Column(children: [top, Expanded(child: body)]);
  }

  Widget _paper1Deck(BuildContext context, PPColors c, double hp, bool isPhone, bool wide, Question q) {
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
          Padding(
            padding: EdgeInsets.fromLTRB(isPhone ? 10 : 14, 8, isPhone ? 10 : 14, 2),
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
              padding: EdgeInsets.fromLTRB(isPhone ? 10 : 14, 0, isPhone ? 10 : 14, 6),
              child: Text(
                q.topic,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PPType.body(context, size: 12, color: c.muted, height: 1.2),
              ),
            ),
          Builder(builder: (ctx) {
            final sz = MediaQuery.sizeOf(ctx);
            final landscapeSplit = sz.width >= 900 && sz.width > sz.height;
            final double tileH = landscapeSplit ? 52 : (isPhone ? 36 : 44);
            final double tileFont = landscapeSplit ? 19 : (isPhone ? 15.5 : 18);
            final double tileRadius = isPhone ? 10 : 12;

            Widget buildChoiceTile(String letter) => _HoverSelectChoiceTile(
                  letter: letter,
                  selected: p1Pick == letter,
                  height: tileH,
                  fontSize: tileFont,
                  radius: tileRadius,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    _pickP1(letter);
                  },
                );

            final stemWidget = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (q.text.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.fromLTRB(isPhone ? 12 : 16, 4, isPhone ? 12 : 16, 8),
                    child: MathText(q.text, style: PPType.serif(context, size: isPhone ? 19.5 : 20)),
                  ),
                for (final u in q.questionImages)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: NetImage(u, bleed: true, smartTrim: true),
                  ),
              ],
            );

            if (landscapeSplit) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 16, 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(flex: 7, child: stemWidget),
                    const SizedBox(width: 18),
                    Expanded(
                      flex: 3,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(children: [
                            Expanded(child: buildChoiceTile('A')),
                            const SizedBox(width: 8),
                            Expanded(child: buildChoiceTile('B')),
                          ]),
                          const SizedBox(height: 8),
                          Row(children: [
                            Expanded(child: buildChoiceTile('C')),
                            const SizedBox(width: 8),
                            Expanded(child: buildChoiceTile('D')),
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
                  padding: EdgeInsets.fromLTRB(isPhone ? 10 : 14, 8, isPhone ? 10 : 14, isPhone ? 10 : 14),
                  child: Row(children: [
                    for (final letter in const ['A', 'B', 'C', 'D']) ...[
                      Expanded(child: buildChoiceTile(letter)),
                      if (letter != 'D') SizedBox(width: isPhone ? 6 : 8),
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
        padding: EdgeInsets.fromLTRB(isPhone ? 12 : 16, 12, isPhone ? 12 : 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                child: Text(
                  sourceShort.isNotEmpty ? sourceShort : shortSubject(q.subject),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PPType.mono(context, size: 11, color: c.muted),
                ),
              ),
              if (q.marks > 0) MonoLabel('[${q.marks}m]', color: c.ink, size: 11),
            ]),
            const SizedBox(height: 10),
            Container(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: isPhone ? 9 : 11),
              decoration: BoxDecoration(
                color: isCorrect ? okBg : (isWrong ? badBg : c.surface2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: isCorrect ? c.ok : (isWrong ? c.bad : c.line2), width: 1.2),
              ),
              child: Row(children: [
                PPIcon(
                  isCorrect ? 'check' : (isWrong ? 'close' : 'eye'),
                  size: 17,
                  color: isCorrect ? okFg : (isWrong ? badFg : c.ink),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isCorrect
                        ? 'Correct · $official'
                        : isWrong
                            ? 'Picked $p1Pick · Answer is $official'
                            : (hasOfficial ? 'Answer: $official' : 'Markscheme'),
                    style: PPType.body(
                      context,
                      size: isPhone ? 14 : 15,
                      weight: FontWeight.w700,
                      color: isCorrect ? okFg : (isWrong ? badFg : c.ink),
                    ),
                  ),
                ),
              ]),
            ),
            if (hasOfficial) ...[
              const SizedBox(height: 8),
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
                        height: isPhone ? 34 : 42,
                        decoration: BoxDecoration(
                          color: tileBg,
                          borderRadius: BorderRadius.circular(isPhone ? 9 : 11),
                          border: Border.all(color: tileBorder, width: rightTile || wrongTile ? 1.6 : 1),
                        ),
                        child: Center(
                          child: Text(
                            letter,
                            style: PPType.display(ctx, size: isPhone ? 15 : 17, weight: FontWeight.w700, color: tileFg),
                          ),
                        ),
                      );
                    }),
                  ),
                  if (letter != 'D') SizedBox(width: isPhone ? 6 : 8),
                ],
              ]),
            ],
            if (q.answer.isNotEmpty) ...[
              const SizedBox(height: 12),
              MathText(q.answer, style: PPType.body(context, size: isPhone ? 15 : 15.5, color: c.ink2, height: 1.5)),
            ],
            for (final u in q.markschemeImages) ...[
              const SizedBox(height: 8),
              NetImage(u, bleed: true, smartTrim: true),
            ],
          ],
        ),
      );
    }

    final canPrev = mcqIdx > 0 || batchPage > 1;
    final hasNext = mcqIdx < mcqBatch.length - 1 || batchPage < totalBatches;
    final barH = isPhone ? 36.0 : 40.0;

    return Column(children: [
      if (loading) LinearProgressIndicator(minHeight: 2, color: c.accent, backgroundColor: Colors.transparent),
      Expanded(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(hp, 2, hp, 10),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 780),
              child: Material(
                color: c.paper,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(wide ? 18 : 12),
                  side: BorderSide(color: c.line),
                ),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 160),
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
          tooltip: 'Previous',
          size: barH,
          onPressed: canPrev ? _prevMcq : null,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: PPButton(
            p1Flipped ? 'Question' : 'Show answer',
            kind: BtnKind.outline,
            expand: true,
            height: barH,
            onPressed: () => setState(() => p1Flipped = !p1Flipped),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: PPButton(
            hasNext ? 'Next' : 'Restart',
            kind: p1Flipped ? BtnKind.primary : BtnKind.outline,
            trailingIcon: 'arrow-right',
            expand: true,
            height: barH,
            onPressed: _nextMcq,
          ),
        ),
      ]),
    ]);
  }

  Widget _rateBtn(BuildContext context, PPColors c, String rating, String label, Map<String, dynamic> card, bool isPhone) {
    final col = rating == 'again' ? c.bad : (rating == 'hard' ? c.warn : (rating == 'easy' ? c.ok : c.ink));
    final sub = _ivl(card, rating);
    return Material(
      color: c.paper,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(isPhone ? 10 : 12),
        side: BorderSide(color: c.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(isPhone ? 10 : 12),
        onTap: () => _rate(rating),
        child: SizedBox(
          height: isPhone ? 38 : 44,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PPType.body(context, size: isPhone ? 12.5 : 13.5, weight: FontWeight.w600, color: col, height: 1.05),
            ),
            if (sub.isNotEmpty)
              Text(
                sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PPType.body(context, size: isPhone ? 10 : 11, color: c.muted, height: 1.2),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _conceptCard(BuildContext context, PPColors c, Map<String, dynamic> card, bool isPhone) {
    final frontRaw = asStr(card['front_text']);
    final raw = asStr(flipped ? card['back_text'] : frontRaw);
    final imgs = _imgTokenRe.allMatches(raw).map((m) => (m.group(1) ?? '').trim()).where((u) => u.isNotEmpty).toList();
    final cleanText = raw.replaceAll(_imgTokenRe, '').trim();
    final subj = shortSubject(asStr(card['subject_name']));
    final topic = asStr(card['topic']);
    final meta = [subj, if (topic.isNotEmpty) topic].join(' · ');
    final ctype = asStr(card['card_type'], 'recall_check').toLowerCase();
    final isCloze = frontRaw.contains('[ ______ ]') || frontRaw.contains('______');
    final typeLabel = switch (ctype) {
      'definition' => 'Definition',
      'formula' => 'Formula',
      'comparison' => 'Compare',
      'recall_check' => 'Recall Check',
      'exam_check' || 'examiner_tip' => 'Exam Check',
      'diagram' => 'Diagram',
      _ => 'Knowledge Check',
    };

    // Split cloze answer header ("positive · decreases\n\nFull fact...") for crisp instant verification
    String? clozeKeyAnswer;
    String bodyText = cleanText;
    if (flipped && isCloze && cleanText.contains('\n\n')) {
      final splitIdx = cleanText.indexOf('\n\n');
      final head = cleanText.substring(0, splitIdx).trim();
      final tail = cleanText.substring(splitIdx + 2).trim();
      if (head.isNotEmpty && head.length <= 90 && !head.startsWith('•') && tail.isNotEmpty) {
        clozeKeyAnswer = head;
        bodyText = tail;
      }
    }

    return LayoutBuilder(builder: (context, cons) {
      final availH = cons.maxHeight.isFinite ? cons.maxHeight : 540.0;
      final minH = math.min(220.0, availH);
      final maxH = math.max(minH, math.min(680.0, availH * 0.96));
      return Semantics(
        button: true,
        label: flipped ? 'Answer' : 'Knowledge Check',
        child: GestureDetector(
          onTap: () => setState(() => flipped = !flipped),
          child: Container(
            width: double.infinity,
            constraints: BoxConstraints(minHeight: minH, maxHeight: maxH),
            padding: EdgeInsets.fromLTRB(isPhone ? 16 : 22, isPhone ? 16 : 20, isPhone ? 16 : 22, isPhone ? 14 : 18),
            decoration: BoxDecoration(
              color: c.paper,
              borderRadius: BorderRadius.circular(isPhone ? 16 : 20),
              border: Border.all(color: flipped ? c.ok.withValues(alpha: 0.45) : c.line),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PPType.mono(context, size: 11, color: c.muted),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: (flipped ? c.ok : c.accent).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: MonoLabel(
                    flipped ? 'Answer' : typeLabel,
                    size: 9.5,
                    color: flipped ? c.ok : c.accent,
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final u in imgs) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: NetImage(u, bleed: true, smartTrim: false),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (clozeKeyAnswer != null) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: c.ok.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: c.ok.withValues(alpha: 0.35)),
                            ),
                            child: Text(
                              clozeKeyAnswer,
                              style: PPType.display(context, size: isPhone ? 18 : 20, weight: FontWeight.w600, color: c.ok),
                            ),
                          ),
                        ],
                        if (bodyText.isNotEmpty)
                          MathText(
                            bodyText,
                            style: flipped
                                ? PPType.body(context, size: isPhone ? 15.5 : 17, color: c.ink, height: 1.55)
                                : PPType.serif(context, size: isPhone ? 20 : 23),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
      );
    });
  }
}

class _HoverSelectChoiceTile extends StatefulWidget {
  final String letter;
  final bool selected;
  final double height;
  final double fontSize;
  final double radius;
  final VoidCallback onTap;

  const _HoverSelectChoiceTile({
    required this.letter,
    required this.selected,
    required this.height,
    required this.fontSize,
    required this.radius,
    required this.onTap,
  });

  @override
  State<_HoverSelectChoiceTile> createState() => _HoverSelectChoiceTileState();
}

class _HoverSelectChoiceTileState extends State<_HoverSelectChoiceTile> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final preview = !widget.selected && (_hovered || _pressed);
    final bg = widget.selected
        ? c.primary
        : preview
            ? Color.lerp(c.surface2, c.accent, c.dark ? 0.18 : 0.12)!
            : c.surface2;
    final border = widget.selected ? c.primary : (preview ? c.accent : c.line2);
    final fg = widget.selected ? c.onPrimary : (preview ? c.accent : c.ink);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedScale(
        scale: _pressed ? 0.96 : (_hovered && !widget.selected ? 1.03 : 1.0),
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(widget.radius),
            border: Border.all(color: border, width: preview || widget.selected ? 1.5 : 1.2),
            boxShadow: preview
                ? [BoxShadow(color: c.accent.withValues(alpha: 0.18), blurRadius: 8)]
                : const [],
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(widget.radius),
              splashColor: c.accent.withValues(alpha: 0.14),
              highlightColor: Colors.transparent,
              onHighlightChanged: (v) {
                if (_pressed != v) setState(() => _pressed = v);
              },
              onTap: widget.onTap,
              child: SizedBox(
                height: widget.height,
                child: Center(
                  child: Text(
                    widget.letter,
                    style: PPType.display(context, size: widget.fontSize, weight: FontWeight.w700, color: fg),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
