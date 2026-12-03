import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/ink.dart';
import '../widgets/math_text.dart';
import '../widgets/net_image.dart';

final String _passSeed = DateTime.now().millisecondsSinceEpoch.toRadixString(36);

/// One question: paper sheet, answer options, markscheme, scratchpad, notes and self-marking.
class QuestionCard extends StatefulWidget {
  final Question q;
  final VoidCallback? onChanged;

  /// Full-screen mode: the card scrolls and keeps its actions in a bottom bar.
  final bool paged;
  final VoidCallback? onNext;
  final String nextLabel;
  const QuestionCard({super.key, required this.q, this.onChanged, this.paged = false, this.onNext, this.nextLabel = 'Next question'});

  @override
  State<QuestionCard> createState() => _QuestionCardState();
}

class _QuestionCardState extends State<QuestionCard> {
  bool msOpen = false;
  bool spOpen = false;
  bool notesOpen = false;
  String? pick;
  bool busy = false;
  bool _markedHere = false;
  final DateTime _shownAt = DateTime.now();
  InkDoc? _sp;
  final InkTools _spTools = InkTools()..tool = InkTool.pen;
  Timer? _spTimer;
  String _spLabel = '';
  late final TextEditingController _notes = TextEditingController(text: widget.q.userNotes);
  Timer? _notesTimer;

  Question get q => widget.q;
  late AppState _app;
  AppState get s => _app;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = Provider.of<AppState>(context, listen: false);
  }

  @override
  void dispose() {
    if (_spTimer?.isActive ?? false) {
      _spTimer!.cancel();
      _saveSp();
    }
    _notesTimer?.cancel();
    _notes.dispose();
    _sp?.dispose();
    _spTools.dispose();
    super.dispose();
  }

  int get _duration => DateTime.now().difference(_shownAt).inSeconds.clamp(1, 7200).toInt();
  String get _passId => 'app-$_passSeed-${q.id}';

  Future<void> _attempt(Map<String, dynamic> body, {String? newStatus}) async {
    final prev = q.status;
    if (newStatus != null) setState(() => q.status = newStatus);
    try {
      final r = asMap(await s.write(() => s.api.post('/api/bank/question/${q.id}/attempt', body)));
      if (r['question'] != null) q.raw.addAll(asMap(r['question']));
      widget.onChanged?.call();
    } on ApiException catch (e) {
      setState(() => q.status = prev);
      if (mounted) toast(context, e.offline ? 'Offline — mark not saved. Try again when connected.' : e.message);
    }
    if (mounted) setState(() {});
  }

  Future<void> _pickMcq(String letter) async {
    if (busy) return;
    final official = q.mcqAnswer;
    setState(() => pick = letter);
    if (!RegExp(r'^[ABCD]$').hasMatch(official)) {
      toast(context, 'No official answer stored for this one — open the markscheme and mark yourself.');
      setState(() => msOpen = true);
      return;
    }
    final ok = letter == official;
    busy = true;
    _markedHere = true;
    await _attempt({
      'status': ok ? 'correct' : 'wrong',
      'marks_earned': ok ? q.marks : 0,
      'duration_sec': _duration,
      'notes': 'MCQ:$letter',
      'pass_id': _passId,
    }, newStatus: ok ? 'correct' : 'wrong');
    busy = false;
  }

  Future<void> _mark(String status) async {
    if (q.status == status) {
      // tap again = undo
      final prev = q.status;
      setState(() {
        q.status = '';
        _markedHere = false;
      });
      try {
        final r = asMap(await s.write(() => s.api.delete('/api/bank/question/${q.id}/attempt')));
        if (r['question'] != null) q.raw.addAll(asMap(r['question']));
      } on ApiException catch (e) {
        setState(() => q.status = prev);
        if (mounted) toast(context, e.message);
      }
      return;
    }
    _markedHere = true;
    final earned = status == 'correct' ? q.marks : status == 'partial' ? (q.marks / 2).ceil() : 0;
    final tag = q.errorTags.isNotEmpty ? q.errorTags.first : '';
    await _attempt({
      'status': status,
      'error_tag': status == 'correct' ? '' : tag,
      'marks_earned': earned,
      'duration_sec': _duration,
      'pass_id': _passId,
      'update_latest': q.status == 'wrong' || q.status == 'partial',
    }, newStatus: status);
  }

  Future<void> _setTag(String tag) async {
    final next = q.errorTags.contains(tag) ? <String>[] : [tag];
    setState(() => q.errorTags = next);
    await _attempt({
      'status': q.status,
      'error_tag': next.isEmpty ? '' : tag,
      'marks_earned': q.status == 'partial' ? (q.marks / 2).ceil() : 0,
      'duration_sec': 0,
      'pass_id': _passId,
      'update_latest': true,
    });
  }

  Future<void> _saveState() async {
    try {
      await s.write(() => s.api.post('/api/bank/question/${q.id}/user-state', {'is_bookmarked': q.bookmarked, 'user_notes': q.userNotes}));
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _openScratchpad() async {
    setState(() => spOpen = !spOpen);
    if (!spOpen || _sp != null) return;
    final doc = InkDoc();
    _sp = doc;
    doc.addListener(_onSpChange);
    try {
      final r = asMap(await s.api.get('/api/bank/question/${q.id}/scratchpad'));
      doc.objects = asList(r['objects']).map((e) => Map<String, dynamic>.from(asMap(e))).toList();
      doc.baseUpdatedAt = asStr(r['updated_at']);
      doc.dirty = false;
      if (mounted) setState(() {});
    } catch (_) {}
  }

  void _onSpChange() {
    if (!(_sp?.dirty ?? false)) return;
    _spTimer?.cancel();
    setState(() => _spLabel = 'Saving…');
    _spTimer = Timer(const Duration(milliseconds: 1500), _saveSp);
  }

  Future<void> _saveSp() async {
    final doc = _sp;
    if (doc == null) return;
    final body = doc.payload()..['clear_all'] = doc.objects.isEmpty;
    try {
      final r = asMap(await s.api.put('/api/bank/question/${q.id}/scratchpad', body));
      doc.baseUpdatedAt = asStr(r['updated_at'], doc.baseUpdatedAt);
      doc.deletedIds.clear();
      doc.dirty = false;
      if (mounted) setState(() => _spLabel = 'Saved');
    } on ApiException catch (e) {
      if (mounted) setState(() => _spLabel = e.offline ? 'Offline — not saved' : 'Not saved');
    }
  }

  void _openMore(AppState app) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) {
        final c = PPColors.of(ctx);
        final inPack = app.inPack(q.id);
        Widget row(String icon, String label, String trailing, VoidCallback onTap) => InkWell(
              onTap: () {
                Navigator.pop(ctx);
                onTap();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
                child: Row(children: [
                  PPIcon(icon, size: 22, color: c.ink),
                  const SizedBox(width: 14),
                  Expanded(child: Text(label, style: PPType.body(ctx, size: 16, height: 1.2))),
                  if (trailing.isNotEmpty) Text(trailing, style: PPType.body(ctx, size: 13, color: c.muted)),
                ]),
              ),
            );
        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SheetHandle(),
            row('pack', inPack ? 'Remove from pack' : 'Add to pack', '${app.packItems.length} in pack', () => app.togglePack(q)),
            row('star', q.bookmarked ? 'Unsave question' : 'Save question', '', () {
              setState(() => q.bookmarked = !q.bookmarked);
              _saveState();
            }),
            row('note', q.userNotes.isNotEmpty ? 'Edit your note' : 'Add a note', '', () => setState(() => notesOpen = true)),
            const SizedBox(height: 10),
          ]),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final app = context.watch<AppState>();
    final content = _content(context, c, app);
    if (!widget.paged) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ...content,
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: PPButton(msOpen ? 'Hide markscheme' : 'Markscheme',
                icon: 'eye', kind: msOpen ? BtnKind.outline : BtnKind.primary, expand: true, height: 46, onPressed: () => setState(() => msOpen = !msOpen)),
          ),
          const SizedBox(width: 8),
          PPIconButton('pen', tooltip: 'Scratchpad', size: 46, active: spOpen, onPressed: _openScratchpad),
          const SizedBox(width: 8),
          PPIconButton('more', tooltip: 'More', size: 46, onPressed: () => _openMore(app)),
        ]),
      ]);
    }
    final wide = MediaQuery.of(context).size.width >= 700;
    return Column(children: [
      Expanded(
        child: ListView(
          padding: EdgeInsets.fromLTRB(wide ? 40 : 16, 14, wide ? 40 : 16, 24),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: content),
              ),
            ),
          ],
        ),
      ),
      Container(
        decoration: BoxDecoration(color: c.bg, border: Border(top: BorderSide(color: c.line))),
        padding: EdgeInsets.fromLTRB(wide ? 40 : 16, 12, wide ? 40 : 16, 12),
        child: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Row(children: [
                Expanded(
                  child: _markedHere && widget.onNext != null
                      ? PPButton(widget.nextLabel, kind: BtnKind.primary, trailingIcon: 'arrow-right', expand: true, height: 52, onPressed: widget.onNext)
                      : PPButton(msOpen ? 'Hide markscheme' : 'Markscheme',
                          icon: 'eye',
                          kind: msOpen ? BtnKind.outline : BtnKind.primary,
                          expand: true,
                          height: 52,
                          onPressed: () => setState(() => msOpen = !msOpen)),
                ),
                const SizedBox(width: 10),
                PPIconButton('pen', tooltip: 'Scratchpad', size: 52, active: spOpen, onPressed: _openScratchpad),
                const SizedBox(width: 10),
                PPIconButton('more', tooltip: 'More actions', size: 52, onPressed: () => _openMore(app)),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }

  List<Widget> _content(BuildContext context, PPColors c, AppState app) {
    final serif = PPType.serif(context, size: 18);
    final metaParts = [q.sourceLine, q.level].where((x) => x.isNotEmpty).join(' · ');
    final showMarking = !q.isMcq && (msOpen || q.status.isNotEmpty);
    return [
      Row(children: [
        Expanded(child: MonoLabel(metaParts.isEmpty ? q.topic : metaParts)),
        if (q.marks > 0) MonoLabel('[${q.marks} mark${q.marks == 1 ? '' : 's'}]', color: c.ink),
      ]),
      if (!widget.paged) ...[
        const SizedBox(height: 4),
        Row(children: [
          Expanded(child: Text(q.topic, style: PPType.body(context, size: 13, color: c.muted, height: 1.3))),
          if (q.status.isNotEmpty) Text(_statusLabel(q.status), style: PPType.body(context, size: 13, weight: FontWeight.w600, color: _statusColor(c, q.status), height: 1.3)),
        ]),
      ],
      const SizedBox(height: 12),
      // The paper sheet
      Container(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
        decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(18), border: Border.all(color: c.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (q.text.isNotEmpty) MathText(q.text, style: serif),
          for (final u in q.questionImages) ...[const SizedBox(height: 12), NetImage(u)],
        ]),
      ),
      if (q.isMcq) ...[
        const SizedBox(height: 12),
        _mcqOptions(context, c),
      ],
      if (msOpen) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(18)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const MonoLabel('Markscheme'),
            const SizedBox(height: 8),
            if (q.isMcq && q.mcqAnswer.isNotEmpty) Text('Answer: ${q.mcqAnswer}', style: PPType.body(context, size: 15, weight: FontWeight.w600)),
            if (q.answer.isNotEmpty) MathText(q.answer, style: PPType.body(context, size: 15, color: c.ink2)),
            if (q.answer.isEmpty && q.markschemeImages.isEmpty && !(q.isMcq && q.mcqAnswer.isNotEmpty))
              Text('No markscheme stored for this question.', style: PPType.body(context, size: 14, color: c.muted)),
            for (final u in q.markschemeImages) ...[const SizedBox(height: 10), NetImage(u)],
          ]),
        ),
      ],
      if (showMarking) ...[
        const SizedBox(height: 14),
        const MonoLabel('How did it go?'),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: _markBtn(context, c, 'Got it', 'correct', c.ok, c.okSoft)),
          const SizedBox(width: 8),
          Expanded(child: _markBtn(context, c, 'Partly', 'partial', c.warn, c.warnSoft)),
          const SizedBox(width: 8),
          Expanded(child: _markBtn(context, c, 'Review again', 'wrong', c.bad, c.badSoft)),
        ]),
      ],
      if (!q.isMcq && (q.status == 'partial' || q.status == 'wrong')) ...[
        const SizedBox(height: 14),
        const MonoLabel('What went wrong? (optional)'),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final t in kErrorTags) PPChip(t, selected: q.errorTags.contains(t), onTap: () => _setTag(t)),
        ]),
      ],
      if (notesOpen || q.userNotes.isNotEmpty) ...[
        const SizedBox(height: 14),
        TextField(
          controller: _notes,
          minLines: 2,
          maxLines: 6,
          decoration: ppInput(context, label: 'Your note', hint: 'A trick, a mistake to avoid…'),
          onChanged: (v) {
            q.userNotes = v;
            _notesTimer?.cancel();
            _notesTimer = Timer(const Duration(milliseconds: 900), _saveState);
          },
        ),
      ],
      if (spOpen) ...[
        const SizedBox(height: 14),
        _scratchpad(context, c),
      ],
    ];
  }

  String _statusLabel(String st) {
    switch (st) {
      case 'correct':
        return 'Got it';
      case 'partial':
        return 'Partly';
      case 'wrong':
        return 'Review again';
      default:
        return st;
    }
  }

  Color _statusColor(PPColors c, String st) => st == 'correct' ? c.ok : (st == 'partial' ? c.warn : c.bad);

  Widget _markBtn(BuildContext context, PPColors c, String label, String status, Color col, Color soft) {
    final on = q.status == status;
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: on ? col : soft,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: col, width: 1.5)),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _mark(status),
          child: SizedBox(
            height: 48,
            child: Center(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PPType.body(context, size: 14, weight: FontWeight.w600, color: on ? (c.dark ? c.bg : Colors.white) : col, height: 1.1)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _mcqOptions(BuildContext context, PPColors c) {
    final official = q.mcqAnswer;
    final answered = pick != null && (q.status == 'correct' || q.status == 'wrong');
    return Column(children: [
      for (final l in const ['A', 'B', 'C', 'D'])
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Builder(builder: (context) {
            final isPick = pick == l;
            final isRight = (answered || msOpen) && l == official;
            final isWrong = answered && isPick && l != official;
            final border = isRight ? c.ok : isWrong ? c.bad : isPick ? c.ink : c.line;
            final bg = isRight ? c.okSoft : isWrong ? c.badSoft : c.paper;
            final dotBg = isRight ? c.ok : isWrong ? c.bad : c.surface2;
            return Semantics(
              button: true,
              selected: isPick,
              label: 'Answer $l',
              child: Material(
                color: bg,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: border, width: 1.5)),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => _pickMcq(l),
                  child: Container(
                    height: 54,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(color: dotBg, shape: BoxShape.circle),
                        alignment: Alignment.center,
                        child: Text(l, style: PPType.body(context, size: 14, weight: FontWeight.w600, color: isRight || isWrong ? Colors.white : c.ink, height: 1)),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(isRight ? 'Correct answer' : (isWrong ? 'Your answer' : ''),
                            style: PPType.body(context, size: 14, color: isRight ? c.ok : c.bad)),
                      ),
                      if (isRight) PPIcon('check', size: 18, color: c.ok),
                      if (isWrong) PPIcon('close', size: 18, color: c.bad),
                    ]),
                  ),
                ),
              ),
            );
          }),
        ),
    ]);
  }

  Widget _scratchpad(BuildContext context, PPColors c) {
    final doc = _sp;
    return Container(
      decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.line2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
          child: AnimatedBuilder(
            animation: _spTools,
            builder: (context, _) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final t in const [InkTool.pen, InkTool.highlighter, InkTool.text, InkTool.arrow, InkTool.rect, InkTool.eraser])
                  IconButton(
                    tooltip: kToolLabels[t],
                    onPressed: () => _spTools.setTool(t),
                    style: IconButton.styleFrom(backgroundColor: _spTools.tool == t ? c.primary : Colors.transparent),
                    icon: PPIcon(kToolIcons[t]!, size: 18, color: _spTools.tool == t ? c.onPrimary : c.ink),
                  ),
                for (final col in kInkColors.take(4))
                  GestureDetector(
                    onTap: () => _spTools.setColor(col),
                    child: Container(
                      width: 22,
                      height: 22,
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: col,
                        shape: BoxShape.circle,
                        border: Border.all(color: _spTools.color == col ? c.ink : c.line2, width: _spTools.color == col ? 2.5 : 1),
                      ),
                    ),
                  ),
                IconButton(tooltip: 'Undo', onPressed: doc?.undo, icon: PPIcon('undo', size: 18, color: c.ink)),
                IconButton(
                  tooltip: 'Clear',
                  onPressed: doc == null
                      ? null
                      : () {
                          doc.checkpoint();
                          for (final o in doc.objects) {
                            doc.deletedIds.add('${o['id']}');
                          }
                          doc.objects = [];
                          doc.changed();
                        },
                  icon: PPIcon('trash', size: 18, color: c.ink),
                ),
                const SizedBox(width: 8),
                Text(_spLabel, style: PPType.body(context, size: 12, color: c.muted)),
              ]),
            ),
          ),
        ),
        SizedBox(
          height: 300,
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
            child: doc == null
                ? const LoadingView()
                : InkLayer(
                    doc: doc,
                    tools: _spTools,
                    textScaleBase: 700,
                    child: CustomPaint(painter: _DotGrid(c.line2), size: Size.infinite),
                  ),
          ),
        ),
      ]),
    );
  }
}

class _DotGrid extends CustomPainter {
  final Color color;
  _DotGrid(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    for (double y = 12; y < size.height; y += 18) {
      for (double x = 12; x < size.width; x += 18) {
        canvas.drawCircle(Offset(x, y), 1, p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotGrid old) => old.color != color;
}
