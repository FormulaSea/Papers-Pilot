import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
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

/// Practice pack in three steps: choose questions → review → make the PDF.
class PacksScreen extends StatefulWidget {
  const PacksScreen({super.key});
  @override
  State<PacksScreen> createState() => _PacksScreenState();
}

class _PacksScreenState extends State<PacksScreen> {
  int step = 1;
  int _seenVisit = -1;

  // Step 1: auto-fill
  String subject = '';
  List<String> subjects = [];
  List<String> topicOptions = [];
  final Set<String> topics = {};
  String level = '';
  String paper = '';
  String difficulty = '';
  String status = 'unseen';
  int count = 10;
  bool randomize = true;
  bool moreFilters = false;
  bool filling = false;

  // Step 3: PDF
  final _title = TextEditingController(text: 'Practice pack');
  final _subtitle = TextEditingController(text: 'Past-Paper Practice Pack');
  final _student = TextEditingController();
  String palette = 'classic';
  String dotStyle = 'grid_5mm';
  bool workingSpace = true;
  bool links = true;
  bool coverOptions = false;
  bool building = false;

  List<Pack> saved = [];

  @override
  void dispose() {
    _title.dispose();
    _subtitle.dispose();
    _student.dispose();
    super.dispose();
  }

  Future<void> _loadBasics() async {
    final s = context.read<AppState>();
    try {
      final b = asMap(await s.api.get('/api/bootstrap'));
      if (!mounted) return;
      setState(() {
        subjects = asList(asMap(b['facets'])['subjects']).map((e) => asStr(asMap(e)['name'])).where((e) => e.isNotEmpty).toList();
        if (subjects.isEmpty) subjects = asList(b['subject_choices']).map((e) => '$e').toList();
        saved = asList(b['packs']).map((e) => Pack(asMap(e))).toList();
      });
    } catch (_) {}
    s.refreshPdfQueue();
  }

  Future<void> _loadTopics() async {
    final s = context.read<AppState>();
    topicOptions = [];
    if (subject.isEmpty) {
      setState(() {});
      return;
    }
    try {
      final r = asMap(await s.api.get('/api/topics', query: {'subject': subject}));
      if (mounted) setState(() => topicOptions = asList(r['topics']).map((e) => e is Map ? asStr(e['name']) : '$e').where((e) => e.isNotEmpty).toList());
    } catch (_) {}
  }

  Future<void> _fill() async {
    final s = context.read<AppState>();
    setState(() => filling = true);
    try {
      final useMy = subject.isEmpty && (s.user?.subjects ?? []).isNotEmpty;
      final r = asMap(await s.api.post('/api/packs/autofill', {
        'subject': useMy ? '' : subject,
        'my_subjects_only': useMy,
        'topic': topics.length == 1 ? topics.first : '',
        'topics': topics.toList(),
        'paper': paper,
        'level': level,
        'difficulty': difficulty,
        'year_min': null,
        'year_max': null,
        'marks_min': null,
        'marks_max': null,
        'status': status,
        'extension_filter': '',
        'max_marks': 0,
        'max_questions': count,
        'randomize': randomize,
      }));
      final qs = asList(r['questions']).map((e) => Question(asMap(e))).toList();
      if (!mounted) return;
      if (qs.isEmpty) {
        toast(context, 'No questions match — try fewer filters.');
      } else {
        s.setPack(qs);
        setState(() => step = 2);
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => filling = false);
    }
  }

  Map<String, dynamic> _meta() => {
        'pack_title': _title.text.trim().isEmpty ? 'IB Practice Pack' : _title.text.trim(),
        'pack_subtitle': _subtitle.text.trim().isEmpty ? 'Past-Paper Practice Pack' : _subtitle.text.trim(),
        'subject_header': subject.isNotEmpty ? subject : (context.read<AppState>().packItems.isNotEmpty ? context.read<AppState>().packItems.first.subject : 'IB Practice Pack'),
        'student_name': _student.text.trim(),
        'theme': palette,
        'dot_style': dotStyle,
        'include_working_space': workingSpace,
        'link_continuation_pages': links,
      };

  Future<void> _buildPdf() async {
    final s = context.read<AppState>();
    if (s.packItems.isEmpty) return;
    setState(() => building = true);
    try {
      final job = asMap(await s.api.post('/api/export/pdf-job', {
        'question_ids': s.packItems.map((q) => q.id).toList(),
        'meta': _meta(),
      }));
      if (!mounted) return;
      if (asStr(job['status']) == 'done' || asBool(job['cache_hit'])) {
        toast(context, 'Ready instantly from your saved PDFs');
        await _download(asStr(job['job_id']), asStr(job['filename'], 'Practice_Pack.pdf'));
      } else {
        toast(context, 'Building your PDF — you can keep studying. The Packs icon shows a badge when it\'s ready.');
      }
      await s.refreshPdfQueue();
      _pollUntilReady(asStr(job['job_id']));
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => building = false);
    }
  }

  void _pollUntilReady(String jobId) {
    final s = context.read<AppState>();
    var tries = 0;
    Timer.periodic(const Duration(seconds: 4), (t) async {
      tries++;
      final d = await s.refreshPdfQueue();
      final ready = asList(d['my_ready_pdfs']).map(asMap).any((r) => asStr(r['job_id']) == jobId);
      if (ready || tries > 60 || !mounted) {
        t.cancel();
        if (ready && mounted) setState(() {});
      }
    });
  }

  Future<void> _download(String jobId, String filename) async {
    final s = context.read<AppState>();
    try {
      final bytes = await s.api.bytes('/api/export/pdf-job/${Uri.encodeComponent(jobId)}/download');
      final dir = await getApplicationDocumentsDirectory();
      final safe = filename.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final f = File('${dir.path}/$safe');
      await f.writeAsBytes(bytes, flush: true);
      await OpenFilex.open(f.path, type: 'application/pdf');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t open the PDF: $e');
    }
  }

  Future<void> _deletePdf(String jobId) async {
    final s = context.read<AppState>();
    try {
      await s.api.delete('/api/export/pdf-job/${Uri.encodeComponent(jobId)}');
      await s.refreshPdfQueue();
      if (mounted) setState(() {});
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _savePack() async {
    final s = context.read<AppState>();
    final name = _title.text.trim().isEmpty ? 'Practice pack' : _title.text.trim();
    try {
      final r = asMap(await s.write(() => s.api.post('/api/packs/save', {'name': name, 'question_ids': s.packItems.map((q) => q.id).toList(), 'meta': _meta()})));
      if (mounted) {
        setState(() => saved = asList(r['packs']).map((e) => Pack(asMap(e))).toList());
        toast(context, 'Saved "$name"');
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _openSaved(Pack p) async {
    final s = context.read<AppState>();
    try {
      final r = asMap(await s.api.get('/api/packs/${p.id}'));
      final qs = asList(r['questions']).map((e) => Question(asMap(e))).toList();
      final meta = asMap(r['meta'] ?? r['pack']);
      s.setPack(qs);
      setState(() {
        _title.text = asStr(meta['pack_title'], p.name);
        if (asStr(meta['pack_subtitle']).isNotEmpty) _subtitle.text = asStr(meta['pack_subtitle']);
        step = 2;
      });
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _deleteSaved(Pack p) async {
    final s = context.read<AppState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: PPColors.of(ctx).paper,
        title: const Text('Delete saved pack?'),
        content: Text('"${p.name}" will be removed. The questions stay in the bank.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final r = asMap(await s.api.delete('/api/packs/${p.id}'));
      if (mounted) setState(() => saved = asList(r['packs']).map((e) => Pack(asMap(e))).toList());
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final s = context.watch<AppState>();
    final nav = context.watch<NavController>();
    if (nav.index == 1 && nav.practiceTab == 2 && nav.visit != _seenVisit) {
      final first = _seenVisit == -1;
      _seenVisit = nav.visit;
      final requested = nav.packStep;
      nav.packStep = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (first) _loadBasics();
        if (mounted) setState(() => step = requested > 0 ? requested : step);
      });
    }
    final wide = MediaQuery.of(context).size.width >= 700;
    final hp = wide ? 40.0 : 20.0;
    final q = asMap(s.pdfQueue['queue']);
    final myPos = asInt(q['my_position']);

    String ctaLabel;
    VoidCallback? cta;
    var busy = false;
    if (step == 1) {
      ctaLabel = s.packItems.isEmpty ? 'Pack is empty' : 'Review ${s.packItems.length} question${s.packItems.length == 1 ? '' : 's'}';
      cta = s.packItems.isEmpty ? null : () => setState(() => step = 2);
    } else if (step == 2) {
      ctaLabel = 'Make the PDF';
      cta = s.packItems.isEmpty ? null : () => setState(() => step = 3);
    } else {
      ctaLabel = myPos > 0 ? 'Building… ${asInt(q['my_pct'])}%' : 'Build PDF';
      busy = building || myPos > 0;
      cta = s.packItems.isEmpty ? null : _buildPdf;
    }

    return Column(children: [
      Expanded(
        child: ListView(
          padding: EdgeInsets.fromLTRB(hp, 16, hp, 20),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _steps(context, c, s),
                  const SizedBox(height: 18),
                  if (step == 1) ..._step1(context, c, s),
                  if (step == 2) ..._step2(context, c, s),
                  if (step == 3) ..._step3(context, c, s),
                ]),
              ),
            ),
          ],
        ),
      ),
      ActionBar(children: [
        if (step > 1) ...[
          PPIconButton('chev-left', tooltip: 'Back a step', size: 52, onPressed: () => setState(() => step--)),
          const SizedBox(width: 10),
        ],
        Expanded(child: PPButton(ctaLabel, kind: BtnKind.primary, trailingIcon: step < 3 ? 'arrow-right' : null, expand: true, height: 52, busy: busy, onPressed: cta)),
      ]),
    ]);
  }

  Widget _steps(BuildContext context, PPColors c, AppState s) {
    const labels = ['1 · Pick', '2 · Review', '3 · Make PDF'];
    return Row(children: [
      for (var i = 0; i < 3; i++) ...[
        Expanded(
          child: Semantics(
            button: true,
            selected: step == i + 1,
            child: InkWell(
              onTap: () => setState(() => step = i + 1),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(height: 4, decoration: BoxDecoration(color: i + 1 <= step ? c.ink : c.line, borderRadius: BorderRadius.circular(2))),
                  const SizedBox(height: 6),
                  Text(i == 1 ? '2 · Review (${s.packItems.length})' : labels[i],
                      style: PPType.body(context, size: 12, weight: step == i + 1 ? FontWeight.w600 : FontWeight.w400, color: i + 1 <= step ? c.ink : c.muted, height: 1.2)),
                ]),
              ),
            ),
          ),
        ),
        if (i < 2) const SizedBox(width: 6),
      ],
    ]);
  }

  Widget _label(BuildContext context, String t) => Padding(padding: const EdgeInsets.only(top: 16, bottom: 8), child: MonoLabel(t));

  List<Widget> _step1(BuildContext context, PPColors c, AppState s) {
    final mine = (s.user?.subjects ?? []).map((e) => e.subject).toList();
    final subjOptions = {...mine, ...subjects}.toList();
    final ready = asList(s.pdfQueue['my_ready_pdfs']).map(asMap).toList();
    return [
      PPCard(
        radius: 20,
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Quick fill', style: PPType.display(context, size: 18, weight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text('Adds questions you haven\'t mastered yet.', style: PPType.body(context, size: 14, color: c.muted)),
          _label(context, 'Subject'),
          Wrap(spacing: 8, runSpacing: 8, children: [
            PPChip('My subjects', selected: subject.isEmpty, onTap: () {
              setState(() {
                subject = '';
                topics.clear();
              });
              _loadTopics();
            }),
            for (final sj in subjOptions)
              PPChip(shortSubject(sj), selected: subject == sj, onTap: () {
                setState(() {
                  subject = sj;
                  topics.clear();
                });
                _loadTopics();
              }),
          ]),
          if (topicOptions.isNotEmpty) ...[
            _label(context, 'Topics'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final t in topicOptions)
                PPChip(t, selected: topics.contains(t), onTap: () => setState(() => topics.contains(t) ? topics.remove(t) : topics.add(t))),
            ]),
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: PPButton(moreFilters ? 'Fewer options' : 'More options',
                kind: BtnKind.ghost, trailingIcon: moreFilters ? 'chev-down' : 'chev-right', onPressed: () => setState(() => moreFilters = !moreFilters)),
          ),
          if (moreFilters) ...[
            _label(context, 'Level'),
            WideSegmented<String>(options: const [('', 'HL + SL'), ('HL', 'HL'), ('SL', 'SL')], value: level, onChanged: (v) => setState(() => level = v)),
            _label(context, 'Paper'),
            WideSegmented<String>(
                options: const [('', 'Any'), ('Paper 1', 'P1'), ('Paper 2', 'P2'), ('Paper 3', 'P3')], value: paper, onChanged: (v) => setState(() => paper = v)),
            _label(context, 'Difficulty'),
            WideSegmented<String>(
                options: const [('', 'Any'), ('easy', 'Easy'), ('medium', 'Med'), ('hard', 'Hard')], value: difficulty, onChanged: (v) => setState(() => difficulty = v)),
            _label(context, 'Study status'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final st in const [('', 'Any'), ('unseen', 'Unseen first'), ('mistakes', 'My mistakes'), ('correct', 'Mastered')])
                PPChip(st.$2, selected: status == st.$1, onTap: () => setState(() => status = st.$1)),
            ]),
          ],
          const SizedBox(height: 14),
          Row(children: [
            Container(
              height: 48,
              decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(14)),
              child: Row(children: [
                IconButton(tooltip: 'Fewer questions', onPressed: count > 1 ? () => setState(() => count--) : null, icon: Text('−', style: PPType.body(context, size: 20))),
                SizedBox(width: 28, child: Text('$count', textAlign: TextAlign.center, style: PPType.body(context, size: 15, weight: FontWeight.w600))),
                IconButton(tooltip: 'More questions', onPressed: count < 40 ? () => setState(() => count++) : null, icon: Text('+', style: PPType.body(context, size: 20))),
              ]),
            ),
            const SizedBox(width: 10),
            Expanded(child: PPButton('Fill with $count', expand: true, height: 48, busy: filling, onPressed: _fill)),
          ]),
        ]),
      ),
      const SizedBox(height: 22),
      const MonoLabel('Your PDFs'),
      const SizedBox(height: 4),
      if (ready.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text('Nothing ready yet. PDFs are kept for 24 hours.', style: PPType.body(context, size: 14, color: c.muted)),
        ),
      for (final r in ready) _pdfRow(context, c, r),
      if (saved.isNotEmpty) ...[
        const SizedBox(height: 22),
        const MonoLabel('Saved packs'),
        const SizedBox(height: 4),
        for (final p in saved)
          Container(
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
            child: Row(children: [
              Expanded(
                child: InkWell(
                  onTap: () => _openSaved(p),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(children: [
                      PPIcon('pack', size: 22, color: c.ink),
                      const SizedBox(width: 12),
                      Expanded(child: Text(p.name, style: PPType.body(context, size: 15, height: 1.3))),
                      Text('${p.count} questions', style: PPType.body(context, size: 13, color: c.muted)),
                    ]),
                  ),
                ),
              ),
              IconButton(tooltip: 'Delete pack', onPressed: () => _deleteSaved(p), icon: PPIcon('trash', size: 17, color: c.muted)),
            ]),
          ),
      ],
    ];
  }

  Widget _pdfRow(BuildContext context, PPColors c, Map<String, dynamic> r) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(10)),
          alignment: Alignment.center,
          child: Text('PDF', style: PPType.body(context, size: 10, weight: FontWeight.w700, color: c.accent, height: 1)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(asStr(r['pack_title'], asStr(r['filename'])), style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.3)),
            Text('Ready · ${asInt(r['question_count'])} questions · ${(asInt(r['size_bytes']) / 1048576).toStringAsFixed(1)} MB',
                style: PPType.body(context, size: 13, color: c.accent, height: 1.3)),
          ]),
        ),
        PPIconButton('download', tooltip: 'Open PDF', onPressed: () => _download(asStr(r['job_id']), asStr(r['filename'], 'Practice_Pack.pdf'))),
        IconButton(tooltip: 'Delete PDF', onPressed: () => _deletePdf(asStr(r['job_id'])), icon: PPIcon('trash', size: 17, color: c.muted)),
      ]),
    );
  }

  List<Widget> _step2(BuildContext context, PPColors c, AppState s) {
    final items = s.packItems;
    final marks = items.fold<int>(0, (a, q) => a + q.marks);
    return [
      Row(children: [
        Expanded(child: Text('${items.length} questions · $marks marks', style: PPType.display(context, size: 18, weight: FontWeight.w600))),
        if (items.isNotEmpty) PPButton('Clear', kind: BtnKind.ghost, color: c.bad, onPressed: () => s.setPack([])),
      ]),
      const SizedBox(height: 2),
      Text(items.isEmpty ? 'Your pack is empty. Fill it in step 1, or tap + on any question.' : 'Drag to reorder · practise them here or make a PDF',
          style: PPType.body(context, size: 13, color: c.muted)),
      const SizedBox(height: 12),
      if (items.isNotEmpty)
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorder: (a, b) {
            final list = List<Question>.from(items);
            final q = list.removeAt(a);
            list.insert(b > a ? b - 1 : b, q);
            s.setPack(list);
          },
          children: [
            for (var i = 0; i < items.length; i++)
              Padding(
                key: ValueKey(items[i].id),
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
                  decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(14), border: Border.all(color: c.line)),
                  child: Row(children: [
                    ReorderableDragStartListener(
                      index: i,
                      child: Padding(padding: const EdgeInsets.all(8), child: PPIcon('grip', size: 18, color: c.muted, stroke: 2.4)),
                    ),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        MonoLabel(items[i].sourceLine, size: 10),
                        Text(items[i].shortTitle.isNotEmpty ? items[i].shortTitle : items[i].topic,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 14, height: 1.3)),
                      ]),
                    ),
                    IconButton(tooltip: 'Remove from pack', onPressed: () => s.removeFromPack(items[i].id), icon: PPIcon('close', size: 17, color: c.muted)),
                  ]),
                ),
              ),
          ],
        ),
      if (items.isNotEmpty) ...[
        const SizedBox(height: 8),
        PPButton('Practise these in the app',
            icon: 'bank',
            expand: true,
            height: 48,
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => PracticeSession(title: _title.text.trim().isEmpty ? 'Practice pack' : _title.text.trim(), questions: List.of(items))))),
      ],
    ];
  }

  List<Widget> _step3(BuildContext context, PPColors c, AppState s) {
    final q = asMap(s.pdfQueue['queue']);
    final myPos = asInt(q['my_position']);
    final night = palette == 'midnight';
    final cream = palette == 'warm_ivory';
    final coverBg = night ? const Color(0xFF141414) : (cream ? const Color(0xFFF6EEDC) : Colors.white);
    final coverFg = night ? const Color(0xFFFAF9F7) : const Color(0xFF141414);
    return [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 118,
          height: 160,
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
          decoration: BoxDecoration(
            color: coverBg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: c.line),
            boxShadow: [BoxShadow(color: c.line, offset: const Offset(4, 4))],
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            BrandMark(size: 24, tile: Colors.transparent, plane: coverFg, fold: c.accent),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_title.text.isEmpty ? 'Practice pack' : _title.text,
                  maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: coverFg, height: 1.2)),
              const SizedBox(height: 4),
              Text('${s.packItems.length} questions${_student.text.trim().isNotEmpty ? ' · ${_student.text.trim()}' : ''}',
                  style: const TextStyle(fontSize: 9, color: Color(0xFFA19C92))),
            ]),
          ]),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: _title, decoration: ppInput(context, label: 'Title'), onChanged: (_) => setState(() {})),
            const SizedBox(height: 10),
            PPButton('Customize cover',
                trailingIcon: coverOptions ? 'chev-down' : 'chev-right', expand: true, onPressed: () => setState(() => coverOptions = !coverOptions)),
          ]),
        ),
      ]),
      if (coverOptions) ...[
        const SizedBox(height: 14),
        PPCard(
          radius: 16,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: _subtitle, decoration: ppInput(context, label: 'Subtitle')),
            const SizedBox(height: 10),
            TextField(controller: _student, decoration: ppInput(context, label: 'Student name (optional)'), onChanged: (_) => setState(() {})),
            _label(context, 'Paper colour'),
            WideSegmented<String>(
                options: const [('classic', 'White'), ('warm_ivory', 'Cream'), ('midnight', 'Night')], value: palette, onChanged: (v) => setState(() => palette = v)),
            _label(context, 'Working space'),
            WideSegmented<String>(
              options: const [('grid_5mm', 'Dotted'), ('squared_5mm', 'Squared'), ('lined', 'Lined'), ('blank', 'Blank')],
              value: dotStyle,
              onChanged: (v) => setState(() => dotStyle = v),
            ),
            const SizedBox(height: 10),
            SwitchRow('Tablet working space', value: workingSpace, onChanged: (v) => setState(() => workingSpace = v)),
            SwitchRow('Jump links to markschemes', value: links, onChanged: (v) => setState(() => links = v)),
          ]),
        ),
      ],
      const SizedBox(height: 14),
      PPButton('Save pack for later', expand: true, height: 48, onPressed: s.packItems.isEmpty ? null : _savePack),
      const SizedBox(height: 10),
      Text(
        myPos > 0
            ? '${asStr(q['my_state']) == 'building' ? 'Building' : 'Queued'} · ${asInt(q['my_pct'])}% ${asStr(q['my_stage'])}'
            : 'Builds in the background — you can keep studying. Practice shows a dot when it\'s ready.',
        style: PPType.body(context, size: 13, color: c.muted),
      ),
    ];
  }
}
