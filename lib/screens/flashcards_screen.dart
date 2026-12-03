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
import 'question_card.dart';

/// Flashcards: Paper 1 MCQs one card at a time, or concept cards to flip and rate.
class FlashcardsScreen extends StatefulWidget {
  const FlashcardsScreen({super.key});
  @override
  State<FlashcardsScreen> createState() => _FlashcardsScreenState();
}

class _FlashcardsScreenState extends State<FlashcardsScreen> {
  String deck = 'mcq';
  bool _started = false;

  // MCQ deck
  int page = 1;
  int totalPages = 1;
  int total = 0;
  Question? card;
  String subject = '';
  String status = '';
  int seed = math.Random().nextInt(1 << 30);
  List<String> subjects = [];
  bool loading = false;
  String? error;

  // Concept deck
  List<Map<String, dynamic>> concepts = [];
  int cIndex = 0;
  bool flipped = false;
  bool dueOnly = true;

  Future<void> _loadMcq({int? toPage}) async {
    final s = context.read<AppState>();
    setState(() {
      loading = true;
      error = null;
      if (toPage != null) page = toPage;
    });
    try {
      final q = <String, String>{'page': '$page', 'page_size': '1', 'seed': '$seed', 'sort': 'year_desc'};
      if (subject.isNotEmpty) q['subject'] = subject;
      if (subject.isEmpty && (s.user?.subjects ?? []).isNotEmpty) q['my_subjects_only'] = 'true';
      if (status.isNotEmpty) q['status'] = status;
      final r = asMap(await s.api.get('/api/paper1/flashcards', query: q));
      final cards = asList(r['cards']).map((e) => Question(asMap(e))).toList();
      final f = asMap(r['facets']);
      if (!mounted) return;
      setState(() {
        card = cards.isEmpty ? null : cards.first;
        total = asInt(r['total'], cards.length);
        totalPages = math.max(1, asInt(r['total_pages'], total));
        if (subjects.isEmpty) subjects = asList(f['subjects']).map((e) => asStr(asMap(e)['name'])).where((e) => e.isNotEmpty).toList();
        loading = false;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          error = e.message;
          loading = false;
        });
      }
    }
  }

  Future<void> _loadConcepts() async {
    final s = context.read<AppState>();
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final q = <String, String>{};
      if (dueOnly) q['due_only'] = 'true';
      if (subject.isNotEmpty) q['subject'] = subject;
      if (subject.isEmpty && (s.user?.subjects ?? []).isNotEmpty) q['my_subjects_only'] = 'true';
      final r = asMap(await s.api.get('/api/concept-cards', query: q));
      if (!mounted) return;
      setState(() {
        concepts = asList(r['cards']).map(asMap).toList();
        cIndex = 0;
        flipped = false;
        loading = false;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          error = e.message;
          loading = false;
        });
      }
    }
  }

  Future<void> _rate(String rating) async {
    final s = context.read<AppState>();
    final c = concepts[cIndex];
    try {
      await s.write(() => s.api.post('/api/concept-cards/${Uri.encodeComponent(asStr(c['card_id']))}/review', {'rating': rating}));
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
      return;
    }
    setState(() {
      flipped = false;
      if (cIndex < concepts.length - 1) {
        cIndex++;
      } else {
        toast(context, 'Deck done for now.');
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
    return v.isEmpty ? '' : 'next in $v';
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
    final hp = wide ? 40.0 : 20.0;
    final count = deck == 'mcq'
        ? (card == null ? '' : '$page / $totalPages')
        : (concepts.isEmpty ? '' : '${cIndex + 1} / ${concepts.length}');

    final top = Padding(
      padding: EdgeInsets.fromLTRB(hp, 16, hp, 6),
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
            const SizedBox(width: 12),
            if (deck == 'mcq') ...[
              for (final st in const [('', 'All'), ('unseen', 'Unseen'), ('mistakes', 'Mistakes')]) ...[
                PPChip(st.$2, selected: status == st.$1, onTap: () {
                  setState(() => status = st.$1);
                  _loadMcq(toPage: 1);
                }),
                const SizedBox(width: 6),
              ],
              IconButton(
                tooltip: 'Shuffle',
                onPressed: () {
                  seed = math.Random().nextInt(1 << 30);
                  _loadMcq(toPage: 1);
                },
                icon: PPIcon('shuffle', size: 18, color: c.ink),
              ),
            ] else
              PPChip('Due today', selected: dueOnly, onTap: () {
                setState(() => dueOnly = !dueOnly);
                _loadConcepts();
              }),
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
          : QuestionCard(
              key: ValueKey('fc${card!.id}'),
              q: card!,
              paged: true,
              nextLabel: page < totalPages ? 'Next card' : 'Start over',
              onNext: () => _loadMcq(toPage: page < totalPages ? page + 1 : 1),
            );
    } else {
      body = concepts.isEmpty
          ? MessageView(
              title: dueOnly ? 'Nothing due' : 'No concept cards yet',
              body: dueOnly ? 'Turn off "Due today" to review everything.' : 'Build a topic deck from a revision note on the website.')
          : Column(children: [
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(hp, 10, hp, 6),
                  child: Center(
                    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: _conceptCard(context, c, concepts[cIndex])),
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
                        Expanded(child: PPButton('Show answer', kind: BtnKind.primary, expand: true, height: 52, onPressed: () => setState(() => flipped = true))),
                      ],
              ),
            ]);
    }
    return Column(children: [top, Expanded(child: body)]);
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
          constraints: const BoxConstraints(maxHeight: 460),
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
            MonoLabel('${flipped ? 'Answer' : 'Question'} · ${shortSubject(asStr(card['subject_name']))}${asStr(card['topic']).isNotEmpty ? ' · ${asStr(card['topic'])}' : ''}'),
            if (type.isNotEmpty) Text(capitalize(type), style: PPType.body(context, size: 12, color: c.muted)),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  child: MathText(asStr(flipped ? card['back_text'] : card['front_text']), style: PPType.serif(context, size: flipped ? 18 : 23)),
                ),
              ),
            ),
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
