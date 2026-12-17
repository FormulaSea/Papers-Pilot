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
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/brand_details.dart';
import '../widgets/app_tour.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/math_text.dart';
import '../widgets/net_image.dart';
import '../widgets/subject_art.dart';

/// Submits a Paper 1 MCQ flashcard attempt with optimistic local writes and
/// definitive-rejection rollback matching [QuestionCard]. Returns an error toast
/// message if the request failed online, or null on success / offline queue.
@visibleForTesting
Future<String?> submitP1FlashcardAttempt({
  required AppState app,
  required Question question,
  required String letter,
  required int durationSec,
  required String passId,
}) async {
  final official = question.mcqAnswer;
  final ok = letter == official;
  final body = {
    'status': ok ? 'correct' : 'wrong',
    'marks_earned': ok ? math.max(1, question.marks) : 0,
    'duration_sec': durationSec,
    'notes': 'MCQ:$letter',
    'pass_id': passId,
  };
  final prev = question.status;
  final prevVault = <String, dynamic>{
    'mastery_status': prev,
    'error_tags': List<String>.from(question.errorTags),
    'attempts_count': question.attempts,
    'wrong_count': question.wrongCount,
  };
  final newSt = ok ? 'correct' : 'wrong';
  question.status = newSt;
  await app.store.updateOfflineQuestion(question.id, {
    'mastery_status': newSt,
    'attempts_count': question.attempts + 1,
    if (!ok) 'wrong_count': question.wrongCount + 1,
  });
  final localAttemptAt = await app.store.recordLocalAttempt(
    qid: question.id,
    subject: question.subject,
    topic: question.topic,
    status: newSt,
    paper: question.paper,
    marksAwarded: ok ? math.max(1, question.marks) : 0,
    maxMarks: math.max(1, question.marks),
  );
  final idemKey = Api.newIdempotencyKey();
  try {
    final r = asMap(await app.write(() => app.api.post('/api/bank/question/${question.id}/attempt', body, const Duration(seconds: 75), idemKey)));
    if (r['question'] != null) question.raw.addAll(asMap(r['question']));
    return null;
  } on ApiException catch (e) {
    if (e.shouldQueue) {
      await app.queueOfflineWrite(
        method: 'POST',
        path: '/api/bank/question/${question.id}/attempt',
        body: body,
        dedupeKey: 'attempt:${question.id}:$passId',
        idempotencyKey: idemKey,
      );
      return null;
    }
    if (e.isDefinitiveRejection) {
      await app.store.rollbackLocalAttempt(
        qid: question.id,
        attemptAt: localAttemptAt,
        previousVaultFields: prevVault,
      );
      question.status = prev;
    }
    return e.message;
  }
}

/// Concept flashcards (FSRS review). The website dropped the Paper 1 MCQ deck,
/// so the app shows concept cards only; the MCQ code stays for older links.
class FlashcardsScreen extends StatefulWidget {
  const FlashcardsScreen({super.key});
  @override
  State<FlashcardsScreen> createState() => _FlashcardsScreenState();
}

class _FlashcardsScreenState extends State<FlashcardsScreen> {
  static const int _batchSize = 12;
  static final RegExp _imgTokenRe = RegExp(r'\[\[IMG:([^\]]+)\]\]');

  String deck = 'concept';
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
  int _slideDir = 1; // 1 = forward, -1 = backward for directional deck slide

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

  int _loadSeq = 0;

  Future<void> _loadMcq({int? toBatch, int startIdx = 0, bool resetSubjectFallback = false}) async {
    final mySeq = ++_loadSeq;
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
      if (!mounted || mySeq != _loadSeq || deck != 'mcq') return;
      _applyMcqResponse(r, startIdx: startIdx);
    } on ApiException catch (e) {
      if (!mounted || mySeq != _loadSeq || deck != 'mcq') return;
      if (e.offline) {
        final localCards = await s.store.queryOfflinePaper1(
          subject: subject,
          status: status,
          bookmarked: bookmarkedOnly,
          limit: 500,
        );
        if (!mounted || mySeq != _loadSeq || deck != 'mcq') return;
        if (localCards.isNotEmpty) {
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
      if (!mounted || mySeq != _loadSeq || deck != 'mcq') return;
      if (cached is Map) {
        _applyMcqResponse(asMap(cached), startIdx: startIdx);
        return;
      }
      setState(() {
        error = e.message;
        loading = false;
      });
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
    final dur = DateTime.now().difference(_p1ShownAt).inSeconds.clamp(1, 3600);
    final passId = 'p1fc-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${q.id}';
    setState(() => p1Busy = true);
    try {
      final errMsg = await submitP1FlashcardAttempt(
        app: s,
        question: q,
        letter: letter,
        durationSec: dur,
        passId: passId,
      );
      if (errMsg != null && mounted) toast(context, errMsg);
    } finally {
      if (mounted) setState(() => p1Busy = false);
    }
  }

  Future<void> _loadConcepts() async {
    final mySeq = ++_loadSeq;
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
      if (!mounted || mySeq != _loadSeq || deck != 'concept') return;
      setState(() {
        concepts = asList(r['cards']).map(asMap).toList();
        if (r['deck_sources'] != null) deckSources = asList(r['deck_sources']).map(asMap).toList();
        final avail = asList(r['available_subjects']).map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList();
        if (avail.isNotEmpty) {
          subjects = avail;
        } else if (subjects.isEmpty) {
          final fromCards = concepts.map((c) => asStr(c['subject_name'])).where((e) => e.isNotEmpty).toSet().toList()..sort();
          if (fromCards.isNotEmpty) subjects = fromCards;
        }
        cIndex = 0;
        flipped = false;
        cDone = false;
        loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted || mySeq != _loadSeq || deck != 'concept') return;
      if (e.offline || e.isRetryLater || e.status == 502 || e.status == 503 || e.status == 504) {
        final localCards = await s.store.queryOfflineConcepts(
          subject: subject,
          level: level,
          noteKey: noteKey,
          dueOnly: dueOnly,
        );
        final hasVault = (await s.store.readVaultMeta()).hasData;
        if (!mounted || mySeq != _loadSeq || deck != 'concept') return;
        if (localCards.isNotEmpty || hasVault) {
          final fromLocal = localCards.map((c) => asStr(c['subject_name'])).where((e) => e.isNotEmpty).toSet().toList()..sort();
          setState(() {
            concepts = localCards;
            if (subjects.isEmpty && fromLocal.isNotEmpty) subjects = fromLocal;
            cIndex = 0;
            flipped = false;
            cDone = false;
            loading = false;
          });
          return;
        }
      }
      final cached = await s.store.readJson(cacheKey);
      if (!mounted || mySeq != _loadSeq || deck != 'concept') return;
      if (cached is Map) {
        setState(() {
          concepts = asList(asMap(cached)['cards']).map(asMap).toList();
          cIndex = 0;
          flipped = false;
          cDone = false;
          loading = false;
        });
        return;
      }
      setState(() {
        error = e.message;
        loading = false;
      });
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
    final startSeq = _loadSeq;
    final startIdx = cIndex;
    _ratingBusy = true;
    final s = context.read<AppState>();
    final c = concepts[cIndex];
    final cardId = asStr(c['card_id']);
    final ratingNum = switch (rating.toLowerCase()) { 'again' => 1, 'hard' => 2, 'good' => 3, 'easy' => 4, _ => int.tryParse(rating) ?? 3 };
    unawaited(s.store.updateOfflineConceptReview(cardId, ratingNum));
    final idemKey = Api.newIdempotencyKey();
    try {
      await s.write(() => s.api.post('/api/concept-cards/${Uri.encodeComponent(cardId)}/review', {'rating': rating}, const Duration(seconds: 75), idemKey));
    } on ApiException catch (e) {
      if (e.shouldQueue) {
        await s.queueOfflineWrite(
          method: 'POST',
          path: '/api/concept-cards/${Uri.encodeComponent(cardId)}/review',
          body: {'rating': rating},
          dedupeKey: 'cc_rev:$cardId',
          idempotencyKey: idemKey,
        );
      } else {
        _ratingBusy = false;
        if (mounted) toast(context, e.message);
        return;
      }
    }
    _ratingBusy = false;
    if (!mounted || _loadSeq != startSeq || deck != 'concept' || cIndex != startIdx) return;
    setState(() {
      _slideDir = 1;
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

  /// Nothing due: the plane circles a holding pattern above the message.
  Widget _emptyConcepts(bool isAdmin, Widget message) {
    if (!dueOnly) return message;
    return SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const SizedBox(height: 12),
        const HoldingPattern(height: 120),
        message,
      ]),
    );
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
      sheetAnimationStyle: PPMotion.sheetStyle(context),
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
            Builder(builder: (_) {
              final mine = (context.read<AppState>().user?.subjects ?? [])
                  .map((e) => canonicalSubjectName(e.subject))
                  .where((e) => e.isNotEmpty)
                  .toList();
              final deduped = dedupeCanonicalSubjects(subjects, preferred: mine);
              final activeCanon = canonicalSubjectName(subject);
              final inline = deduped.take(6).toList();
              if (activeCanon.isNotEmpty && !inline.contains(activeCanon) && deduped.contains(activeCanon)) {
                inline.add(activeCanon);
              }
              return Wrap(spacing: 8, runSpacing: 8, children: [
                PPChip('My subjects', selected: activeCanon.isEmpty, onTap: () => setSt(() {
                      subject = '';
                      noteKey = '';
                    })),
                for (final sj in inline)
                  PPChip(shortSubject(sj), icon: subjectIconKey(sj), selected: activeCanon == sj, onTap: () => setSt(() {
                        subject = sj;
                        noteKey = '';
                      })),
                if (deduped.length > inline.length)
                  PPChip('More…', onTap: () async {
                    final picked = await showSearchablePickerSheet(
                      context: ctx,
                      title: 'Subject',
                      searchHint: 'Search subjects…',
                      multiSelect: false,
                      allOptionLabel: 'My subjects',
                      initialSelected: activeCanon.isEmpty ? {} : {activeCanon},
                      options: [
                        for (final sj in deduped)
                          PPPickerOption(id: sj, label: shortSubject(sj), icon: subjectIconKey(sj)),
                      ],
                    );
                    if (picked != null && ctx.mounted) {
                      setSt(() {
                        subject = picked.isEmpty ? '' : picked.first;
                        noteKey = '';
                      });
                    }
                  }),
              ]);
            }),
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
                Builder(builder: (_) {
                  final activeCanon = canonicalSubjectName(subject);
                  final filteredSources = activeCanon.isEmpty
                      ? deckSources
                      : deckSources
                          .where((ds) => canonicalSubjectName(asStr(ds['subject_name'])).toLowerCase() == activeCanon.toLowerCase())
                          .toList();
                  final pool = filteredSources.isNotEmpty ? filteredSources : deckSources;
                  String selectedTitle = '';
                  if (noteKey.isNotEmpty) {
                    for (final ds in deckSources) {
                      if (asStr(ds['note_key']) == noteKey) {
                        selectedTitle = asStr(ds['title'], asStr(ds['topic']));
                        break;
                      }
                    }
                  }
                  return PPPickerField(
                    label: selectedTitle.isNotEmpty ? selectedTitle : '1 topic selected',
                    placeholder: 'All topics (${pool.length}) · tap to search',
                    selectedCount: noteKey.isEmpty ? 0 : 1,
                    onClear: noteKey.isEmpty ? null : () => setSt(() => noteKey = ''),
                    onTap: () async {
                      final picked = await showSearchablePickerSheet(
                        context: ctx,
                        title: 'Concept topic',
                        searchHint: 'Search topics…',
                        multiSelect: false,
                        allOptionLabel: 'All topics',
                        initialSelected: noteKey.isEmpty ? {} : {noteKey},
                        options: [
                          for (final ds in pool)
                            PPPickerOption(
                              id: asStr(ds['note_key']),
                              label: asStr(ds['title'], asStr(ds['topic'])),
                              subtitle: shortSubject(asStr(ds['subject_name'])),
                              count: asInt(ds['card_count']) > 0 ? asInt(ds['card_count']) : null,
                            ),
                        ],
                      );
                      if (picked != null && ctx.mounted) {
                        setSt(() => noteKey = picked.isEmpty ? '' : picked.first);
                      }
                    },
                  );
                }),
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
      WidgetsBinding.instance.addPostFrameCallback((_) => _reload());
    }
    final mqSize = MediaQuery.sizeOf(context);
    final screenW = mqSize.width;
    final screenH = mqSize.height;
    final isShortLandscape = screenH < 500 && screenW > screenH;
    final isPhone = screenW < 600 || isShortLandscape;
    final wide = screenW >= 700 && !isShortLandscape;
    final hp = wide ? 36.0 : (isPhone ? 12.0 : 18.0);
    final count = deck == 'mcq'
        ? (card == null ? '' : '$_globalMcqIndex/${math.max(total, mcqBatch.length)}')
        : (concepts.isEmpty ? '' : (cDone ? 'Done' : '${cIndex + 1}/${concepts.length}'));
    final fCount = _activeFilterCount;

    final top = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: Padding(
          padding: EdgeInsets.fromLTRB(wide ? 32 : 10, isShortLandscape ? 3 : 6, wide ? 32 : 10, isShortLandscape ? 2 : 4),
          child: Row(children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text('Cards', style: PPType.display(context, size: 22, weight: FontWeight.w700)),
                    if (subject.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 110),
                        child: Text(
                          shortSubject(subject),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: PPType.mono(context, size: 11, color: c.muted),
                        ),
                      ),
                    ],
                    if (count.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: c.surface2,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: c.line),
                        ),
                        child: Text(
                          count,
                          maxLines: 1,
                          style: PPType.mono(context, size: 10.5, weight: FontWeight.w600, color: c.ink2),
                        ),
                      ),
                    ],
                    if (deck == 'concept') ...[
                      const SizedBox(width: 6),
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => dueOnly = !dueOnly);
                          _loadConcepts();
                        },
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 36),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: dueOnly ? c.primary : c.surface2,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: dueOnly ? c.primary : c.line),
                          ),
                          child: Text(
                            'Due only',
                            maxLines: 1,
                            style: PPType.mono(
                              context,
                              size: 10.5,
                              weight: FontWeight.w600,
                              color: dueOnly ? c.onPrimary : c.muted,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ]),
                ),
              ),
            ),
            if (deck == 'mcq') ...[
              const SizedBox(width: 6),
              PPIconButton(
                'shuffle',
                tooltip: 'Shuffle',
                size: isShortLandscape ? 40 : 44,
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
              size: isShortLandscape ? 40 : 44,
              onPressed: _openFilterSheet,
              badge: fCount > 0 ? CountBadge('$fCount') : null,
            ),
          ]),
        ),
      ),
    );

    Widget body;
    final activeDeckEmpty = deck == 'mcq' ? card == null : concepts.isEmpty;
    if (loading && activeDeckEmpty) {
      body = const LoadingView();
    } else if (error != null) {
      body = MessageView(title: 'Couldn\'t load cards', body: error, actionLabel: 'Try again', onAction: _reload);
    } else if (deck == 'mcq') {
      body = card == null
          ? MessageView(
              title: 'No matching cards',
              body: 'Try clearing a filter or turning off "Due today only".',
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
      final isAdmin = context.read<AppState>().user?.isAdmin == true;
      body = concepts.isEmpty
          ? _emptyConcepts(isAdmin, MessageView(
              title: dueOnly ? 'Nothing due today' : 'No cards for this filter',
              body: dueOnly
                  ? 'You\'re up to date. Review all cards, or read a note while you wait.'
                  : (isAdmin
                      ? 'Build cards from the revision notes.'
                      : 'Cards come from the revision notes. Try another subject, or read the note itself.'),
              actionLabel: dueOnly ? 'Show all cards' : (isAdmin ? 'Build cards' : 'Open revision notes'),
              onAction: dueOnly
                  ? () {
                      setState(() => dueOnly = false);
                      _loadConcepts();
                    }
                  : (isAdmin ? _generateConcepts : () => context.read<NavController>().go(2)),
            ))
          : Column(children: [
              // Slim deck progress indicator
              Padding(
                padding: EdgeInsets.symmetric(horizontal: wide ? 40 : 14, vertical: isShortLandscape ? 2 : 4),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: concepts.isEmpty ? 0 : (cIndex + 1) / concepts.length,
                        minHeight: 3,
                        color: c.accent,
                        backgroundColor: c.line,
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(wide ? 40 : 14, isShortLandscape ? 4 : 8, wide ? 40 : 14, isShortLandscape ? 4 : 8),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: _LayeredCardDeck(
                        cardKey: ValueKey('cc_${asStr(concepts[cIndex]['card_id'], '$cIndex')}'),
                        direction: _slideDir,
                        stackDepth: concepts.length > 2 ? 2 : (concepts.length > 1 ? 1 : 0),
                        radius: isPhone ? 16.0 : 20.0,
                        canSwipeNext: !_ratingBusy && cIndex < concepts.length - 1,
                        canSwipePrev: !_ratingBusy && cIndex > 0,
                        onSwipeNext: () => setState(() {
                          _slideDir = 1;
                          flipped = false;
                          cIndex++;
                        }),
                        onSwipePrev: () => setState(() {
                          _slideDir = -1;
                          flipped = false;
                          cIndex--;
                        }),
                        child: _conceptCard(context, c, concepts[cIndex], isPhone, isShortLandscape),
                      ),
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
                        PPIconButton(
                          'chev-left',
                          tooltip: 'Previous',
                          size: isPhone ? 36 : 40,
                          onPressed: cIndex > 0
                              ? () => setState(() {
                                    _slideDir = -1;
                                    flipped = false;
                                    cIndex--;
                                  })
                              : null,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: PPButton(
                            'Flip card',
                            kind: BtnKind.primary,
                            expand: true,
                            height: isPhone ? 36 : 40,
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              setState(() => flipped = true);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        PPIconButton(
                          'chev-right',
                          tooltip: 'Skip',
                          size: isPhone ? 36 : 40,
                          onPressed: cIndex < concepts.length - 1
                              ? () => setState(() {
                                    _slideDir = 1;
                                    flipped = false;
                                    cIndex++;
                                  })
                              : null,
                        ),
                      ],
              ),
            ]);
    }
    final mine = (context.read<AppState>().user?.subjects ?? const <SubjectPref>[]).map((e) => e.subject).toList();
    final showDecks = deck == 'concept' && mine.length > 1 && !isShortLandscape && screenH >= 700;
    return Column(key: AppTourTargets.flashcardsDeck, children: [
      top,
      if (showDecks) _deckStrip(context, c, mine, wide),
      Expanded(child: body),
    ]);
  }

  /// The website's decks: one per subject with its banner on top; the chosen one lifts.
  Widget _deckStrip(BuildContext context, PPColors c, List<String> subjects, bool wide) {
    final all = ['', ...subjects];
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: SizedBox(
          height: 112,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: EdgeInsets.fromLTRB(wide ? 32 : 12, 12, wide ? 32 : 12, 6),
            itemCount: all.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, i) {
              final subj = all[i];
              final on = canonicalSubjectName(subj).toLowerCase() == canonicalSubjectName(subject).toLowerCase();
              final tone = subj.isEmpty ? c.ink : subjectTone(subj, dark: c.dark);
              return Semantics(
                button: true,
                selected: on,
                label: subj.isEmpty ? 'All subjects deck' : '${shortSubject(subj)} deck',
                excludeSemantics: true,
                child: AnimatedSlide(
                  duration: PPMotion.of(context, PPMotion.short),
                  curve: PPMotion.easeOut,
                  offset: Offset(0, on ? -0.06 : 0),
                  child: Transform.rotate(
                    angle: on ? -0.025 : (i.isEven ? 0.02 : -0.012),
                    child: Material(
                      color: c.paper,
                      clipBehavior: Clip.antiAlias,
                      elevation: on ? 6 : 1,
                      shadowColor: Colors.black.withValues(alpha: .3),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: on ? tone : c.line, width: on ? 2.2 : 1)),
                      child: InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => subject = on ? '' : subj);
                          _loadConcepts();
                        },
                        child: SizedBox(
                          width: 112,
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            SizedBox(height: 50, child: SubjectBanner(subject: subj.isEmpty ? 'default' : subj, height: 50)),
                            Container(height: 3, color: tone),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(10, 6, 8, 0),
                              child: Text(subj.isEmpty ? 'All subjects' : shortSubject(subj),
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13.5, weight: FontWeight.w700, height: 1.2)),
                            ),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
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

    final sz = MediaQuery.sizeOf(context);
    final isShortLandscape = sz.height < 500 && sz.width > sz.height;
    final landscapeSplit = (sz.width >= 680 && sz.width > sz.height);
    final cardRadius = wide ? 18.0 : 15.0;

    Widget buildChoiceTile(String letter) => _HoverSelectChoiceTile(
          letter: letter,
          selected: p1Pick == letter,
          height: isShortLandscape ? 36 : 38,
          fontSize: isShortLandscape ? 14.5 : 15.5,
          radius: 10,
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
            child: MathText(q.text, style: PPType.serif(context, size: isPhone ? 18 : 19.5)),
          ),
        for (final u in q.questionImages)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: NetImage(u, bleed: true, smartTrim: true),
          ),
      ],
    );

    final frontFace = Material(
      color: c.paper,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
        side: BorderSide(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(isPhone ? 12 : 16, isShortLandscape ? 6 : 10, isPhone ? 12 : 16, 2),
            child: Row(children: [
              Expanded(
                child: Text(
                  sourceShort.isNotEmpty ? sourceShort : shortSubject(q.subject),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PPType.mono(context, size: 10.5, color: c.muted),
                ),
              ),
              if (q.marks > 0) ...[
                const SizedBox(width: 8),
                MonoLabel('[${q.marks}m]', color: c.ink, size: 10.5),
              ],
            ]),
          ),
          if (q.topic.isNotEmpty && !isShortLandscape)
            Padding(
              padding: EdgeInsets.fromLTRB(isPhone ? 12 : 16, 0, isPhone ? 12 : 16, 6),
              child: Text(
                q.topic,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PPType.body(context, size: 12, color: c.muted, height: 1.2),
              ),
            ),
          if (landscapeSplit)
            Padding(
              padding: EdgeInsets.fromLTRB(12, 4, 14, isShortLandscape ? 8 : 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(flex: 7, child: stemWidget),
                  const SizedBox(width: 14),
                  SizedBox(
                    width: isShortLandscape ? 148 : 176,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          Expanded(child: buildChoiceTile('A')),
                          const SizedBox(width: 7),
                          Expanded(child: buildChoiceTile('B')),
                        ]),
                        const SizedBox(height: 7),
                        Row(children: [
                          Expanded(child: buildChoiceTile('C')),
                          const SizedBox(width: 7),
                          Expanded(child: buildChoiceTile('D')),
                        ]),
                      ],
                    ),
                  ),
                ],
              ),
            )
          else ...[
            stemWidget,
            Padding(
              padding: EdgeInsets.fromLTRB(isPhone ? 12 : 16, 8, isPhone ? 12 : 16, isPhone ? 12 : 14),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Row(children: [
                    for (final letter in const ['A', 'B', 'C', 'D']) ...[
                      Expanded(child: buildChoiceTile(letter)),
                      if (letter != 'D') const SizedBox(width: 8),
                    ],
                  ]),
                ),
              ),
            ),
          ],
        ],
      ),
    );

    final backFace = Material(
      color: c.paper,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
        side: BorderSide(color: isCorrect ? c.ok.withValues(alpha: 0.55) : (isWrong ? c.bad.withValues(alpha: 0.55) : c.line2)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(isPhone ? 12 : 16, isShortLandscape ? 8 : 12, isPhone ? 12 : 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Expanded(
                child: Text(
                  sourceShort.isNotEmpty ? sourceShort : shortSubject(q.subject),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PPType.mono(context, size: 10.5, color: c.muted),
                ),
              ),
              if (q.marks > 0) MonoLabel('[${q.marks}m]', color: c.ink, size: 10.5),
            ]),
            const SizedBox(height: 8),
            Container(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: isShortLandscape ? 7 : 9),
              decoration: BoxDecoration(
                color: isCorrect ? okBg : (isWrong ? badBg : c.surface2),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: isCorrect ? c.ok : (isWrong ? c.bad : c.line2), width: 1.2),
              ),
              child: Row(children: [
                PPIcon(
                  isCorrect ? 'check' : (isWrong ? 'close' : 'eye'),
                  size: 16,
                  color: isCorrect ? okFg : (isWrong ? badFg : c.ink),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isCorrect
                        ? 'Correct · $official'
                        : isWrong
                            ? 'Picked $p1Pick · Answer $official'
                            : (hasOfficial ? 'Answer: $official' : 'Markscheme'),
                    style: PPType.body(
                      context,
                      size: 14,
                      weight: FontWeight.w700,
                      color: isCorrect ? okFg : (isWrong ? badFg : c.ink),
                    ),
                  ),
                ),
              ]),
            ),
            if (q.answer.isNotEmpty) ...[
              const SizedBox(height: 10),
              MathText(q.answer, style: PPType.body(context, size: isPhone ? 14.5 : 15.5, color: c.ink2, height: 1.5)),
            ],
            for (final u in q.markschemeImages) ...[
              const SizedBox(height: 8),
              NetImage(u, bleed: true, smartTrim: true),
            ],
          ],
        ),
      ),
    );

    final canPrev = mcqIdx > 0 || batchPage > 1;
    final hasNext = mcqIdx < mcqBatch.length - 1 || batchPage < totalBatches;
    final barH = isShortLandscape ? 32.0 : (isPhone ? 36.0 : 40.0);

    final globalPos = _globalMcqIndex;
    final totalCount = math.max(total, mcqBatch.length);
    return Column(children: [
      if (loading)
        LinearProgressIndicator(minHeight: 2, color: c.accent, backgroundColor: Colors.transparent)
      else if (totalCount > 1)
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hp, vertical: isShortLandscape ? 2 : 4),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 740),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: (globalPos / totalCount).clamp(0.0, 1.0),
                  minHeight: 3,
                  color: c.accent,
                  backgroundColor: c.line,
                ),
              ),
            ),
          ),
        ),
      Expanded(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(hp, isShortLandscape ? 4 : 8, hp, 16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 740),
              child: _LayeredCardDeck(
                cardKey: ValueKey('p1_${q.id}'),
                direction: _slideDir,
                stackDepth: totalCount > 2 ? 2 : (totalCount > 1 ? 1 : 0),
                radius: cardRadius,
                canSwipeNext: true,
                canSwipePrev: canPrev,
                onSwipeNext: () {
                  setState(() => _slideDir = 1);
                  _nextMcq();
                },
                onSwipePrev: () {
                  setState(() => _slideDir = -1);
                  _prevMcq();
                },
                child: _Flip3DCard(
                  flipped: p1Flipped,
                  front: frontFace,
                  back: backFace,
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
          onPressed: canPrev
              ? () {
                  setState(() => _slideDir = -1);
                  _prevMcq();
                }
              : null,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: PPButton(
            p1Flipped ? 'Question' : 'Flip',
            kind: BtnKind.outline,
            expand: true,
            height: barH,
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() => p1Flipped = !p1Flipped);
            },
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
            onPressed: () {
              setState(() => _slideDir = 1);
              _nextMcq();
            },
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
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: isPhone ? 38 : 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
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
      ),
    );
  }

  Widget _conceptFace({
    required BuildContext context,
    required PPColors c,
    required String meta,
    required String badgeLabel,
    required Color badgeColor,
    required String rawText,
    required bool isAnswer,
    required bool isCloze,
    required bool isPhone,
    required double minH,
    required double maxH,
    required double radius,
  }) {
    final imgs = _imgTokenRe.allMatches(rawText).map((m) => (m.group(1) ?? '').trim()).where((u) => u.isNotEmpty).toList();
    final cleanText = rawText.replaceAll(_imgTokenRe, '').trim();
    String? clozeKeyAnswer;
    String bodyText = cleanText;
    if (isAnswer && isCloze && cleanText.contains('\n\n')) {
      final splitIdx = cleanText.indexOf('\n\n');
      final head = cleanText.substring(0, splitIdx).trim();
      final tail = cleanText.substring(splitIdx + 2).trim();
      if (head.isNotEmpty && head.length <= 90 && !head.startsWith('•') && tail.isNotEmpty) {
        clozeKeyAnswer = head;
        bodyText = tail;
      }
    }

    return Container(
      width: double.infinity,
      constraints: BoxConstraints(minHeight: minH, maxHeight: maxH),
      padding: EdgeInsets.fromLTRB(isPhone ? 16 : 24, isPhone ? 14 : 20, isPhone ? 16 : 24, isPhone ? 12 : 16),
      decoration: BoxDecoration(
        color: isAnswer ? Color.lerp(c.paper, c.ok, c.dark ? 0.06 : 0.03) : c.paper,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: isAnswer ? c.ok.withValues(alpha: 0.45) : c.line),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: c.dark ? 0.30 : 0.08),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(6),
              ),
              child: MonoLabel(badgeLabel, size: 9.5, color: badgeColor),
            ),
          ]),
          const SizedBox(height: 14),
          Flexible(
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final u in imgs) ...[
                      GestureDetector(
                        onTap: () => _openDiagramZoom(context, u),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: NetImage(u, bleed: true, smartTrim: false),
                        ),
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
                          style: PPType.display(context, size: isPhone ? 17.5 : 19.5, weight: FontWeight.w600, color: c.ok),
                        ),
                      ),
                    ],
                    if (bodyText.isNotEmpty)
                      MathText(
                        bodyText,
                        style: isAnswer
                            ? PPType.body(context, size: isPhone ? 15.5 : 17, color: c.ink, height: 1.55)
                            : PPType.serif(context, size: isPhone ? 19.5 : 22),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.only(top: 10),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  isAnswer ? 'Tap card to flip back' : 'Tap card to flip',
                  style: PPType.body(context, size: 11.5, color: c.muted),
                ),
                Icon(Icons.flip_rounded, size: 15, color: c.muted),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _openDiagramZoom(BuildContext context, String url) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black87,
        insetPadding: const EdgeInsets.all(14),
        child: Stack(children: [
          InteractiveViewer(
            minScale: 1.0,
            maxScale: 4.0,
            child: Center(child: NetImage(url, bleed: false, smartTrim: false)),
          ),
          Positioned(
            top: 8,
            right: 8,
            child: IconButton(
              onPressed: () => Navigator.pop(ctx),
              icon: const Icon(Icons.close_rounded, color: Colors.white),
              tooltip: 'Close',
            ),
          ),
        ]),
      ),
    );
  }

  Widget _conceptCard(BuildContext context, PPColors c, Map<String, dynamic> card, bool isPhone, bool isShortLandscape) {
    final frontRaw = asStr(card['front_text']);
    final backRaw = asStr(card['back_text']);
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

    return LayoutBuilder(builder: (context, cons) {
      final availH = cons.maxHeight.isFinite ? cons.maxHeight : 480.0;
      final minH = math.min(isShortLandscape ? 160.0 : 210.0, availH * 0.85);
      final maxH = math.max(minH, math.min(540.0, availH * 0.90));
      final radius = isPhone ? 16.0 : 20.0;
      return Semantics(
        button: true,
        label: flipped ? 'Answer' : 'Knowledge Check',
        child: GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => flipped = !flipped);
          },
          child: _Flip3DCard(
            flipped: flipped,
            front: _conceptFace(
              context: context,
              c: c,
              meta: meta,
              badgeLabel: typeLabel,
              badgeColor: c.accent,
              rawText: frontRaw,
              isAnswer: false,
              isCloze: isCloze,
              isPhone: isPhone,
              minH: minH,
              maxH: maxH,
              radius: radius,
            ),
            back: _conceptFace(
              context: context,
              c: c,
              meta: meta,
              badgeLabel: 'Answer',
              badgeColor: c.ok,
              rawText: backRaw,
              isAnswer: true,
              isCloze: isCloze,
              isPhone: isPhone,
              minH: minH,
              maxH: maxH,
              radius: radius,
            ),
          ),
        ),
      );
    });
  }
}

/// Physical layered flashcard bundle with real Next/Prev card-stack choreography and live thumb-drag:
/// - Next: front card peels smoothly off the top while Layer 1 rises up into Front.
/// - Prev: front card sinks smoothly back to Layer 1 while the previous card swoops onto Front.
class _LayeredCardDeck extends StatefulWidget {
  final Key cardKey;
  final int direction;
  final int stackDepth;
  final double radius;
  final bool canSwipeNext;
  final bool canSwipePrev;
  final VoidCallback? onSwipeNext;
  final VoidCallback? onSwipePrev;
  final Widget child;

  const _LayeredCardDeck({
    required this.cardKey,
    required this.direction,
    required this.stackDepth,
    required this.radius,
    required this.canSwipeNext,
    required this.canSwipePrev,
    required this.onSwipeNext,
    required this.onSwipePrev,
    required this.child,
  });

  @override
  State<_LayeredCardDeck> createState() => _LayeredCardDeckState();
}

class _LayeredCardDeckState extends State<_LayeredCardDeck> {
  double _dragDx = 0.0;
  bool _dragging = false;

  @override
  void didUpdateWidget(covariant _LayeredCardDeck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cardKey != widget.cardKey && (_dragDx != 0.0 || _dragging)) {
      _dragDx = 0.0;
      _dragging = false;
    }
  }

  void _onDragUpdate(DragUpdateDetails d) {
    final next = _dragDx + d.delta.dx;
    final blockedRight = next > 0 && !widget.canSwipePrev;
    final blockedLeft = next < 0 && !widget.canSwipeNext;
    final damp = (blockedRight || blockedLeft) ? 0.22 : 1.0;
    setState(() {
      _dragging = true;
      _dragDx = (_dragDx + d.delta.dx * damp).clamp(-150.0, 150.0);
    });
  }

  void _onDragEnd(DragEndDetails d) {
    final vx = d.primaryVelocity ?? 0.0;
    final dx = _dragDx;
    setState(() {
      _dragging = false;
      _dragDx = 0.0;
    });
    if ((vx < -220 || dx < -72) && widget.canSwipeNext && widget.onSwipeNext != null) {
      HapticFeedback.selectionClick();
      widget.onSwipeNext!();
    } else if ((vx > 220 || dx > 72) && widget.canSwipePrev && widget.onSwipePrev != null) {
      HapticFeedback.selectionClick();
      widget.onSwipePrev!();
    }
  }

  void _onDragCancel() {
    if (_dragging || _dragDx != 0.0) {
      setState(() {
        _dragging = false;
        _dragDx = 0.0;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final dragLift = (_dragDx.abs() / 160.0).clamp(0.0, 1.0);
    final bottomPad = widget.stackDepth >= 2 ? 14.0 : (widget.stackDepth == 1 ? 8.0 : 0.0);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: reduceMotion ? null : _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: _onDragCancel,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (widget.stackDepth >= 2)
            Positioned(
              left: 16 - dragLift * 4,
              right: 16 - dragLift * 4,
              top: 12 - dragLift * 3,
              bottom: 0,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.surface2,
                    borderRadius: BorderRadius.circular(widget.radius),
                    border: Border.all(color: c.line.withValues(alpha: 0.72)),
                  ),
                ),
              ),
            ),
          if (widget.stackDepth >= 1)
            Positioned(
              left: 8 - dragLift * 5,
              right: 8 - dragLift * 5,
              top: 6 - dragLift * 4,
              bottom: bottomPad > 8 ? 6 : 0,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.bg,
                    borderRadius: BorderRadius.circular(widget.radius),
                    border: Border.all(color: c.line),
                  ),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.only(bottom: bottomPad),
            child: AnimatedContainer(
              duration: _dragging ? Duration.zero : PPMotion.of(context, PPMotion.short),
              curve: PPMotion.easeOut,
              transformAlignment: Alignment.bottomCenter,
              transform: Matrix4.identity()
                ..translateByDouble(_dragDx, -_dragDx.abs() * 0.06, 0.0, 1.0)
                ..rotateZ((_dragDx / 1100.0).clamp(-0.08, 0.08)),
              child: AnimatedSwitcher(
                duration: PPMotion.of(context, PPMotion.long),
                layoutBuilder: (currentChild, previousChildren) {
                  // Physical z-order:
                  // Forward (Next): departing front card peels ON TOP while next card rises from Layer 1 underneath.
                  // Backward (Prev): current card sinks underneath while returning card swoops onto Front on top.
                  final children = widget.direction >= 0
                      ? <Widget>[
                          if (currentChild != null) currentChild,
                          ...previousChildren,
                        ]
                      : <Widget>[
                          ...previousChildren,
                          if (currentChild != null) currentChild,
                        ];
                  return Stack(
                    alignment: Alignment.topCenter,
                    clipBehavior: Clip.none,
                    children: children,
                  );
                },
                transitionBuilder: (w, anim) {
                  if (reduceMotion) return w;
                  final isIncoming = w.key == widget.cardKey;
                  final forward = widget.direction >= 0;
                  final Animation<double> fadeAnim;
                  if (forward) {
                    fadeAnim = !isIncoming
                        ? Tween<double>(begin: 1.0, end: 0.0).animate(
                            CurvedAnimation(parent: ReverseAnimation(anim), curve: PPMotion.easeOut),
                          )
                        : Tween<double>(begin: 0.80, end: 1.0).animate(
                            CurvedAnimation(parent: anim, curve: PPMotion.easeOut),
                          );
                  } else {
                    fadeAnim = isIncoming
                        ? CurvedAnimation(parent: anim, curve: PPMotion.easeOut)
                        : Tween<double>(begin: 1.0, end: 0.15).animate(
                            CurvedAnimation(parent: ReverseAnimation(anim), curve: PPMotion.easeInOut),
                          );
                  }
                  return FadeTransition(
                    opacity: fadeAnim,
                    child: AnimatedBuilder(
                      animation: anim,
                      child: w,
                      builder: (_, child) {
                        if (forward) {
                          if (!isIncoming) {
                            // Outgoing front card peels up-and-left off the bundle
                            final p = PPMotion.easeOut.transform(1.0 - anim.value);
                            return Transform(
                              alignment: Alignment.bottomCenter,
                              transform: Matrix4.identity()
                                ..translateByDouble(-86.0 * p, -16.0 * p, 0.0, 1.0)
                                ..rotateZ(-0.072 * p),
                              child: child,
                            );
                          }
                          // Incoming next card promotes smoothly from Layer 1 -> Front
                          final t = PPMotion.easeOut.transform(anim.value);
                          final sc = 0.962 + 0.038 * t;
                          return Transform(
                            alignment: Alignment.bottomCenter,
                            transform: Matrix4.identity()
                              ..translateByDouble(0.0, 10.0 * (1.0 - t), 0.0, 1.0)
                              ..scaleByDouble(sc, sc, 1.0, 1.0),
                            child: child,
                          );
                        } else {
                          if (isIncoming) {
                            // Returning previous card swoops cleanly back onto Front of the bundle
                            final t = PPMotion.easeOut.transform(anim.value);
                            final u = 1.0 - t;
                            return Transform(
                              alignment: Alignment.bottomCenter,
                              transform: Matrix4.identity()
                                ..translateByDouble(-86.0 * u, -16.0 * u, 0.0, 1.0)
                                ..rotateZ(-0.072 * u),
                              child: child,
                            );
                          }
                          // Outgoing front card sinks smoothly back down into Layer 1
                          final p = PPMotion.easeInOut.transform(1.0 - anim.value);
                          final sc = 1.0 - 0.038 * p;
                          return Transform(
                            alignment: Alignment.bottomCenter,
                            transform: Matrix4.identity()
                              ..translateByDouble(0.0, 10.0 * p, 0.0, 1.0)
                              ..scaleByDouble(sc, sc, 1.0, 1.0),
                            child: child,
                          );
                        }
                      },
                    ),
                  );
                },
                child: KeyedSubtree(key: widget.cardKey, child: widget.child),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tactile 3D physical flashcard with smooth rotateY(pi) flip.
class _Flip3DCard extends StatefulWidget {
  final bool flipped;
  final Widget front;
  final Widget back;
  const _Flip3DCard({
    required this.flipped,
    required this.front,
    required this.back,
  });

  @override
  State<_Flip3DCard> createState() => _Flip3DCardState();
}

class _Flip3DCardState extends State<_Flip3DCard> with SingleTickerProviderStateMixin {
  late final AnimationController _ctl;

  @override
  void initState() {
    super.initState();
    _ctl = AnimationController(
      vsync: this,
      duration: PPMotion.long,
      value: widget.flipped ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant _Flip3DCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.flipped != widget.flipped) {
      if (PPMotion.reduced(context)) {
        _ctl.value = widget.flipped ? 1.0 : 0.0;
      } else if (widget.flipped) {
        _ctl.forward();
      } else {
        _ctl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctl,
      builder: (_, __) {
        final t = PPMotion.easeInOut.transform(_ctl.value);
        final angle = t * math.pi;
        final showBack = angle > math.pi / 2;
        final displayAngle = showBack ? angle - math.pi : angle;
        final lift = 1.0 + math.sin(angle) * 0.03;
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.0011)
            ..rotateY(displayAngle)
            ..scaleByDouble(lift, lift, 1.0, 1.0),
          child: showBack ? widget.back : widget.front,
        );
      },
    );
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
        duration: PPMotion.of(context, PPMotion.short),
        curve: PPMotion.easeOut,
        child: AnimatedContainer(
          duration: PPMotion.of(context, PPMotion.short),
          curve: PPMotion.easeOut,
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
