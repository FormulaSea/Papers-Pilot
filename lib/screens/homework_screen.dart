import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/class_room.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/math_text.dart';
import '../widgets/net_image.dart';
import '../widgets/rich_question.dart';
import '../widgets/web_ui.dart';

String questionName(Question q) {
  final u = asMap(q.raw['unit']);
  return asStr(u['sub'], asStr(u['topic'], q.topic.isEmpty ? (q.title.isEmpty ? 'Question' : q.title) : q.topic));
}

String timeText(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

Future<DateTime?> pickDueDay(BuildContext context, DateTime? now) {
  final today = DateUtils.dateOnly(DateTime.now());
  final first = now != null && now.isBefore(today) ? DateUtils.dateOnly(now) : today;
  return showDatePicker(context: context, initialDate: now ?? today.add(const Duration(days: 1)), firstDate: first, lastDate: today.add(const Duration(days: 365)));
}

Future<TimeOfDay?> pickDueTime(BuildContext context, TimeOfDay now) => showTimePicker(
      context: context,
      initialTime: now,
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true), child: child!),
    );

/// One homework: a student writes and hands in, a teacher sees the results and marks.
class HomeworkScreen extends StatefulWidget {
  final String cid;
  final String wid;
  final String className;

  /// A teacher lands on this question's answers.
  final int? question;
  const HomeworkScreen({super.key, required this.cid, required this.wid, required this.className, this.question});
  @override
  State<HomeworkScreen> createState() => _HomeworkScreenState();
}

class _HomeworkScreenState extends State<HomeworkScreen> with WidgetsBindingObserver {
  Map<String, dynamic>? _h;
  HomeworkWork? _work;
  int? _n; // the question a teacher marks
  bool _busy = false;
  bool _asking = false;
  String _error = '';
  final Map<int, TextEditingController> _texts = {};

  Api get api => context.read<AppState>().api;
  String get _path => '/api/classes/${widget.cid}/homework/${widget.wid}';
  List<Map<String, dynamic>> get _questions => asList(_h!['questions']).map(asMap).toList();
  List<Map<String, dynamic>> get _people => asList(_h!['people']).map(asMap).toList();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _n = widget.question;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _work?.close();
    for (final t in _texts.values) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final w = _work;
    if (w != null && w.dirty && (state == AppLifecycleState.paused || state == AppLifecycleState.resumed)) unawaited(w.save());
  }

  void _clearTexts() {
    final old = _texts.values.toList();
    _texts.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final t in old) {
        t.dispose();
      }
    });
  }

  Future<void> _load() async {
    try {
      final h = asMap(await api.get(_path));
      if (!mounted) return;
      setState(() {
        _h = h;
        _error = '';
      });
      if (h['role'] == 'student' && asStr(h['handed']).isEmpty) await _start(h);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  // ---- writing ----
  Future<void> _start(Map<String, dynamic> h) async {
    final app = context.read<AppState>();
    final user = app.user?.id ?? 0;
    final kept = await HomeworkDrafts.read(user, widget.wid);
    if (!mounted) return;
    final theirs = readAnswers(h['answers']);
    final w = HomeworkWork(api: app.api, user: user, cid: widget.cid, wid: widget.wid, version: asInt(h['version']), answers: theirs, onChangedElsewhere: _elsewhere);
    _work?.close();
    setState(() => _work = w);
    if (kept == null) return;
    final mine = readAnswers(kept['answers']);
    if (sameAnswers(mine, theirs)) {
      unawaited(HomeworkDrafts.drop(user, widget.wid));
    } else if (asInt(kept['version']) == w.version) {
      _clearTexts();
      w.answers = mine;
      w.changed();
      setState(() {});
    } else {
      await _choose(w, mine);
    }
  }

  /// Answered on another device in the meantime, or an earlier save arrived whose answer got lost.
  Future<void> _elsewhere(HomeworkWork w) async {
    if (_asking) return;
    _asking = true;
    try {
      final h = asMap(await api.get(_path));
      if (!mounted || w != _work) return;
      final theirs = readAnswers(h['answers']);
      final same = sameAnswers(theirs, w.answers);
      if (asStr(h['handed']).isNotEmpty) {
        _work = null;
        w.dirty = false;
        w.close();
        await HomeworkDrafts.drop(w.user, w.wid);
        if (!mounted) return;
        setState(() => _h = h);
        toast(context, same ? 'Handed in' : 'This homework was handed in on another device.');
        return;
      }
      w.version = asInt(h['version']);
      setState(() => _h = h);
      if (same) {
        w.changed();
        return;
      }
      final mine = {...w.answers};
      await _choose(w, mine, theirs: theirs);
    } on ApiException catch (_) {
      if (w == _work) w.changed(); // asked again with the next save
    } finally {
      _asking = false;
    }
  }

  Future<void> _choose(HomeworkWork w, Answers mine, {Answers? theirs}) async {
    final use = await ppAsk(context,
        title: 'This homework was changed on another device', text: 'Choose which answers to keep.', yes: 'Use what I wrote here', no: 'Use the other device', mustChoose: true);
    if (!mounted || w != _work) return;
    _clearTexts();
    if (use) {
      w.answers = mine;
      w.changed();
    } else {
      w.answers = theirs ?? readAnswers(_h!['answers']);
      w.dirty = false;
      w.state = '';
      await HomeworkDrafts.drop(w.user, w.wid);
    }
    if (mounted) setState(() {});
  }

  Future<void> _handIn() async {
    final w = _work!;
    final open = _questions.length - w.answers.length;
    final over = classDue(asStr(_h!['due']));
    if (!await ppAsk(context,
        title: 'Hand in this homework?',
        text: '${open > 0 ? '${many(open, 'question is', 'questions are')} not answered. ' : ''}${over ? 'You cannot change it afterwards.' : 'You can still change it until it is due.'}',
        yes: 'Hand in')) {
      return;
    }
    if (!mounted || w != _work || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      final nextVersion = await w.handIn();
      if (!mounted) return;
      _work = null;
      w.close();
      setState(() => _h = {
            ..._h!,
            'version': nextVersion,
            'answers': w.answers,
            'handed': DateTime.now().toUtc().toIso8601String(),
          });
      toast(context, 'Handed in');
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.status == 409) {
        await _elsewhere(w);
      } else {
        toast(context, e.offline ? 'Not handed in: no connection. Your answers are kept on this phone.' : e.message);
        w.changed();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _takeBack() => _run(() async {
        await api.put('$_path/answers', {'version': asInt(_h!['version']), 'take_back': true});
        if (!mounted) return;
        _clearTexts();
        await _load();
        if (mounted) toast(context, 'Not handed in any more. Hand it in again when you are done.');
      });

  // ---- drawing ----
  TextStyle _dim() => PPType.body(context, size: 14, color: PPColors.of(context).muted, height: 1.4);
  Widget _h2(String t) => Semantics(header: true, child: Text(t, style: PPType.display(context, size: 21, weight: FontWeight.w600)));

  @override
  Widget build(BuildContext context) {
    final h = _h;
    final teacher = h?['role'] == 'teacher';
    final marking = teacher && _n != null;
    final w = _work;
    return PopScope(
      canPop: !marking,
      onPopInvokedWithResult: (did, _) {
        if (!did) setState(() => _n = null);
      },
      child: SettingsFrame(
        back: marking ? asStr(h!['title']) : widget.className,
        child: Column(children: [
          Expanded(
            child: SingleChildScrollView(
              key: ValueKey('${_n ?? -1}'),
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 40),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_error.isNotEmpty && h == null)
                  MessageView(title: "Couldn't open the homework", body: _error, actionLabel: 'Try again', onAction: _load)
                else if (h == null)
                  const LoadingView()
                else if (marking && _questions.isNotEmpty)
                  ..._markView(_n!.clamp(0, _questions.length - 1))
                else if (teacher)
                  ..._resultView()
                else
                  ..._writeView(),
              ]),
            ),
          ),
          if (w != null)
            ListenableBuilder(
              listenable: w,
              builder: (context, _) => ActionBar(border: true, children: [
                Expanded(
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${w.answers.length} of ${_questions.length} answered', style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.3)),
                    if (w.state.isNotEmpty) Semantics(liveRegion: true, child: Text(w.state, style: _dim())),
                  ]),
                ),
                const SizedBox(width: 10),
                PPButton('Hand in', kind: BtnKind.primary, busy: _busy, onPressed: _handIn),
              ]),
            ),
        ]),
      ),
    );
  }

  Widget _question(Map<String, dynamic> item) {
    final c = PPColors.of(context);
    if (item['q'] is! Map) return Text('This question is not on the site any more.', style: _dim());
    final q = Question(asMap(item['q']));
    if (q.hasRich) return RichQuestionBody(q);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (q.questionImages.isEmpty) MathText(q.text.isEmpty ? q.title : q.text, style: PPType.serif(context, size: 17).copyWith(color: c.ink, height: 1.6)),
      for (final u in q.questionImages) Padding(padding: const EdgeInsets.only(bottom: 8), child: NetImage(u, bleed: true)),
    ]);
  }

  Widget _markscheme(Map<String, dynamic> item) {
    final q = Question(asMap(item['q']));
    if (q.hasRich) return RichMarkscheme(q);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (q.answer.isNotEmpty) MathText(q.answer, style: PPType.serif(context, size: 16).copyWith(color: PPColors.of(context).ink, height: 1.6)),
      for (final u in q.markschemeImages) Padding(padding: const EdgeInsets.only(top: 8), child: NetImage(u, bleed: true)),
      if (q.answer.isEmpty && q.markschemeImages.isEmpty) Text('The site has no markscheme for this question.', style: _dim()),
    ]);
  }

  /// A, B, C, D; with the key known, what was right and what was picked.
  Widget _letters(Map<String, dynamic> item, String pick, void Function(String)? onPick) {
    final c = PPColors.of(context);
    final key = asStr(item['key']);
    return Row(children: [
      for (final l in const ['A', 'B', 'C', 'D']) ...[
        if (l != 'A') const SizedBox(width: 8),
        Expanded(
          child: Builder(builder: (context) {
            final right = l == key, wrong = key.isNotEmpty && l == pick && !right, on = key.isEmpty && l == pick;
            final edge = right ? c.ok : wrong ? c.bad : on ? c.primary : c.line2;
            return Semantics(
              button: true,
              selected: l == pick,
              enabled: onPick != null,
              label: 'Answer $l${right ? ', right' : wrong ? ', your answer, wrong' : ''}',
              excludeSemantics: true,
              onTap: onPick == null ? null : () => onPick(l),
              child: Material(
                color: right ? c.okSoft : wrong ? c.badSoft : on ? c.primary : c.paper,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: edge, width: 1.4)),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: onPick == null ? null : () => onPick(l),
                  child: SizedBox(
                    height: 50,
                    child: Center(child: Text(l, style: PPType.body(context, size: 16, weight: FontWeight.w700, color: right ? c.ok : wrong ? c.bad : on ? c.onPrimary : c.ink))),
                  ),
                ),
              ),
            );
          }),
        ),
      ],
    ]);
  }

  Widget _questionCard(int n, Map<String, dynamic> item, String right, List<Widget> below) {
    final c = PPColors.of(context);
    final name = item['q'] is Map ? questionName(Question(asMap(item['q']))) : '';
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: PPCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text('${n + 1}', style: PPType.mono(context, size: 15, weight: FontWeight.w700, color: c.accent)),
            const SizedBox(width: 10),
            Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: _dim())),
            const SizedBox(width: 10),
            Text(right, style: PPType.body(context, size: 14, weight: FontWeight.w600)),
          ]),
          const SizedBox(height: 10),
          _question(item),
          const SizedBox(height: 12),
          ...below,
        ]),
      ),
    );
  }

  List<Widget> _writeView() {
    final h = _h!;
    final w = _work;
    final qs = _questions;
    final total = qs.fold(0, (a, q) => a + asInt(q['marks']));
    final answers = w?.answers ?? readAnswers(h['answers']);
    final marks = h['marks'] is List ? asList(h['marks']) : null;
    final seen = asBool(h['seen']);
    final due = asStr(h['due']);
    final handed = asStr(h['handed']).isNotEmpty;
    final line = handed
        ? (seen
            ? (asInt(h['left']) > 0 ? 'Your teacher is still marking this homework.' : 'You got ${asInt(h['score'])} of $total marks.')
            : 'Handed in. The answers open after ${classDayTime(due)}.')
        : classDue(due)
            ? 'It was due ${classDayTime(due)}. You can still hand it in, and it is marked as late.'
            : 'Due ${classDayTime(due)}';
    return [
      SettingsTitle(asStr(h['title']), note: line),
      if (handed && !classDue(due)) ...[
        const SizedBox(height: 10),
        Align(alignment: Alignment.centerLeft, child: PPButton('Change my answers', busy: _busy, onPressed: _takeBack)),
      ],
      for (var n = 0; n < qs.length; n++)
        _questionCard(
          n,
          qs[n],
          marks != null && n < marks.length && marks[n] != null
              ? '${asInt(marks[n])} of ${asInt(qs[n]['marks'])}'
              : seen
                  ? 'Not marked yet'
                  : many(asInt(qs[n]['marks']), 'mark'),
          [
            if (asBool(qs[n]['mcq']))
              _letters(qs[n], asStr(answers['$n']?['pick']), w == null
                  ? null
                  : (l) => setState(() => w.set(n, w.answers['$n']?['pick'] == l ? null : {'pick': l})))
            else if (w == null) ...[
              Text('Your answer', style: PPType.body(context, size: 14, weight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(asStr(answers['$n']?['text']).isNotEmpty ? asStr(answers['$n']!['text']) : (asBool(answers['$n']?['paper']) ? 'On paper' : 'Nothing written'),
                  style: PPType.body(context, size: 16, height: 1.5)),
            ] else
              ..._writeBox(w, n),
            if (seen && qs[n]['q'] is Map && !asBool(qs[n]['mcq'])) _Fold(title: 'Markscheme', child: _markscheme(qs[n])),
          ],
        ),
    ];
  }

  List<Widget> _writeBox(HomeworkWork w, int n) {
    final text = _texts.putIfAbsent(n, () => TextEditingController(text: asStr(w.answers['$n']?['text'])));
    void put({required bool paper}) => w.set(n, text.text.trim().isEmpty && !paper ? null : {'text': text.text, if (paper) 'paper': true});
    final paper = asBool(w.answers['$n']?['paper']);
    return [
      TextField(
        controller: text,
        minLines: 3,
        maxLines: 12,
        inputFormatters: [LengthLimitingTextInputFormatter(4000)],
        keyboardType: TextInputType.multiline,
        textCapitalization: TextCapitalization.sentences,
        decoration: ppInput(context, label: 'Your answer'),
        onChanged: (_) => put(paper: asBool(w.answers['$n']?['paper'])),
      ),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: paper,
        title: Text('I answered on paper', style: PPType.body(context, size: 15)),
        onChanged: (v) => setState(() => put(paper: v ?? false)),
      ),
    ];
  }

  // ---- the teacher ----
  static String _one(double x) => x == x.roundToDouble() ? '${x.round()}' : x.toStringAsFixed(1);

  List<Widget> _resultView() {
    final c = PPColors.of(context);
    final h = _h!;
    final qs = _questions;
    final people = _people;
    final handed = people.where((p) => asStr(p['handed']).isNotEmpty).toList();
    final total = qs.fold(0, (a, q) => a + asInt(q['marks']));
    final averages = [for (var n = 0; n < qs.length; n++) averageMarks(people, n)];
    bool complete(int n) => handed.every((p) => asList(p['marks']).length > n && asList(p['marks'])[n] != null);
    var worst = -1;
    for (var n = 0; n < qs.length; n++) {
      final a = averages[n], of = asInt(qs[n]['marks']);
      if (a == null || a >= of || !complete(n)) continue;
      if (worst < 0 || a / of < averages[worst]! / asInt(qs[worst]['marks'])) worst = n;
    }
    final next = [for (var n = 0; n < qs.length; n++) if (!complete(n)) n].firstOrNull;
    Widget cell(String t, {double w = 52, bool bold = false, Color? color, VoidCallback? onTap, String? label}) => Semantics(
          label: label,
          button: onTap != null,
          excludeSemantics: label != null,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              width: w,
              height: 48,
              child: Center(child: Text(t, maxLines: 1, style: PPType.body(context, size: 14.5, weight: bold ? FontWeight.w700 : FontWeight.w400, color: color ?? c.ink, height: 1.2))),
            ),
          ),
        );
    Widget name(String t, {bool bold = false}) => SizedBox(
        width: 128, height: 48, child: Align(alignment: Alignment.centerLeft, child: Text(t, maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 14.5, weight: bold ? FontWeight.w700 : FontWeight.w500, height: 1.2))));
    void open(int n) => setState(() => _n = n);
    return [
      SettingsTitle(asStr(h['title']), note: '${dueLine(asStr(h['due']))} · ${handed.length} of ${people.length} handed in'),
      const SizedBox(height: 12),
      Wrap(spacing: 10, runSpacing: 8, children: [
        if (next != null && handed.isNotEmpty) PPButton('Mark answers', kind: BtnKind.primary, onPressed: () => open(next)),
        PPButton('Change name or date', onPressed: _edit),
        PPButton('Delete homework', onPressed: _delete),
      ]),
      const SizedBox(height: 14),
      PPCard(
        padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
        child: people.isEmpty
            ? Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text('No student has joined this class yet.', style: _dim()))
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Column(children: [
                  name('Student', bold: true),
                  for (final p in people) name('${asStr(p['name'])}${asBool(p['late']) ? ' (late)' : ''}'),
                  if (handed.isNotEmpty) name('Average', bold: true),
                ]),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        cell('Total /$total', w: 92, bold: true),
                        for (var n = 0; n < qs.length; n++)
                          cell('Q${n + 1} /${asInt(qs[n]['marks'])}', w: 64, bold: true, color: n == worst ? c.bad : c.accent, onTap: () => open(n), label: 'Question ${n + 1}, ${many(asInt(qs[n]['marks']), 'mark')}'),
                      ]),
                      for (final p in people)
                        Row(children: [
                          if (asStr(p['handed']).isEmpty)
                            cell(asInt(p['done']) > 0 ? '${asInt(p['done'])} of ${qs.length} done' : 'Not started', w: 92, color: c.muted)
                          else
                            cell(asInt(p['left']) > 0 ? '${asInt(p['score'])} so far' : '${asInt(p['score'])}', w: 92, bold: asInt(p['left']) == 0),
                          if (asStr(p['handed']).isNotEmpty)
                            for (var n = 0; n < qs.length; n++)
                              asList(p['marks'])[n] == null
                                  ? cell('Mark', w: 64, bold: true, color: c.accent, onTap: () => open(n), label: 'Mark question ${n + 1} of ${asStr(p['name'])}')
                                  : cell('${asInt(asList(p['marks'])[n])}', w: 64),
                        ]),
                      if (handed.isNotEmpty)
                        Row(children: [
                          cell(
                              () {
                                final full = handed.where((p) => asInt(p['left']) == 0).toList();
                                return full.isEmpty ? '' : _one(full.fold(0, (a, p) => a + asInt(p['score'])) / full.length);
                              }(),
                              w: 92,
                              bold: true),
                          for (final a in averages) cell(a == null ? '' : _one(a), w: 64),
                        ]),
                    ]),
                  ),
                ),
              ]),
      ),
      if (worst >= 0) ...[
        const SizedBox(height: 14),
        PPCard(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _h2('Went worst'),
            const SizedBox(height: 4),
            Text('Question ${worst + 1}: ${_one(averages[worst]!)} of ${many(asInt(qs[worst]['marks']), 'mark')} on average', style: PPType.body(context, size: 15)),
            const SizedBox(height: 10),
            PPButton('Look at the answers', onPressed: () => open(worst)),
          ]),
        ),
      ],
      const SizedBox(height: 12),
      Text('The site checked the multiple choice. Press a question to see it with every answer.', style: _dim()),
    ];
  }

  List<Widget> _markView(int n) {
    final c = PPColors.of(context);
    final qs = _questions;
    final item = qs[n];
    final handed = _people.where((p) => asStr(p['handed']).isNotEmpty).toList();
    final of = asInt(item['marks']);
    final mcq = asBool(item['mcq']);
    return [
      Row(children: [
        Expanded(child: Semantics(header: true, child: Text('Question ${n + 1} of ${qs.length}', style: PPType.display(context, size: 24, weight: FontWeight.w600)))),
        PPIconButton('chev-left', tooltip: 'Previous question', onPressed: n > 0 ? () => setState(() => _n = n - 1) : null),
        const SizedBox(width: 8),
        PPIconButton('chev-right', tooltip: 'Next question', onPressed: n + 1 < qs.length ? () => setState(() => _n = n + 1) : null),
      ]),
      _questionCard(n, item, many(of, 'mark'), [
        if (mcq) _letters(item, '', null),
        if (!mcq && item['q'] is Map) _Fold(title: 'Markscheme', open: true, child: _markscheme(item)),
      ]),
      const SizedBox(height: 14),
      PPCard(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _h2(many(handed.length, 'answer')),
          if (handed.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('Nobody has handed in this homework yet.', style: _dim())),
          for (var i = 0; i < handed.length; i++) ...[
            if (i > 0) Divider(height: 1, color: c.line),
            _answer(handed[i], n, of, mcq),
          ],
        ]),
      ),
    ];
  }

  Widget _answer(Map<String, dynamic> p, int n, int of, bool mcq) {
    final c = PPColors.of(context);
    final a = asMap(asMap(p['answers'])['$n']);
    final m = asList(p['marks'])[n];
    final text = asStr(a['pick'], asStr(a['text']));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(asStr(p['name']), style: PPType.body(context, size: 15, weight: FontWeight.w600))),
          if (mcq) Text(asInt(m) > 0 ? 'Right' : 'Wrong', style: PPType.body(context, size: 14, weight: FontWeight.w600, color: asInt(m) > 0 ? c.ok : c.bad)),
        ]),
        const SizedBox(height: 4),
        if (text.isNotEmpty) SelectableText(text, style: PPType.body(context, size: 16, height: 1.5)),
        if (asBool(a['paper'])) Text('On paper', style: _dim()),
        if (text.isEmpty && !asBool(a['paper'])) Text('Nothing written', style: _dim()),
        if (!mcq) ...[
          const SizedBox(height: 8),
          Semantics(
            label: 'Marks for ${asStr(p['name'])}',
            container: true,
            explicitChildNodes: true,
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (var x = 0; x <= of; x++)
                Semantics(
                  button: true,
                  selected: m == x,
                  child: Material(
                    color: m == x ? c.primary : c.paper,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: m == x ? c.primary : c.line2)),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _give(asStr(p['id']), n, m == x ? null : x),
                      child: SizedBox(width: 44, height: 44, child: Center(child: Text('$x', style: PPType.body(context, size: 15, weight: FontWeight.w600, color: m == x ? c.onPrimary : c.ink)))),
                    ),
                  ),
                ),
            ]),
          ),
        ],
      ]),
    );
  }

  void _setPerson(String id, Map<String, dynamic> Function(Map<String, dynamic>) change) =>
      setState(() => _h = {..._h!, 'people': [for (final p in _people) asStr(p['id']) == id ? {...p, ...change(p)} : p]});

  List<dynamic> _with(Map<String, dynamic> p, int n, int? v) => [...asList(p['marks'])]..[n] = v;

  Future<void> _give(String id, int n, int? marks) async {
    final was = asList(_people.firstWhere((p) => asStr(p['id']) == id)['marks'])[n] as int?;
    _setPerson(id, (p) => {'marks': _with(p, n, marks)});
    try {
      final r = asMap(await api.post('$_path/marks', {'student': id, 'n': n, 'marks': marks}));
      // only this question: another mark for the same student may be on its way
      if (mounted) _setPerson(id, (p) => {'marks': _with(p, n, asList(r['marks'])[n] as int?), 'score': r['score'], 'left': r['left']});
    } on ApiException catch (e) {
      if (!mounted) return;
      _setPerson(id, (p) => {'marks': _with(p, n, was)});
      toast(context, 'Mark not saved. ${e.message}');
    }
  }

  Future<void> _edit() async {
    final h = _h!;
    final at = DateTime.tryParse(asStr(h['due']))?.toLocal() ?? DateTime.now();
    var title = asStr(h['title']);
    var day = at;
    var time = TimeOfDay.fromDateTime(at);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: PPColors.of(ctx).bg,
          surfaceTintColor: Colors.transparent,
          title: Text('Change homework', style: PPType.display(ctx, size: 20, weight: FontWeight.w600)),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextFormField(initialValue: title, maxLength: 80, onChanged: (v) => title = v, decoration: ppInput(ctx, label: 'Name')),
            Wrap(spacing: 10, runSpacing: 8, children: [
              PPButton(classDay(day.toIso8601String()), icon: 'calendar', onPressed: () async {
                final d = await pickDueDay(ctx, day);
                if (d != null && ctx.mounted) setSt(() => day = d);
              }),
              PPButton(timeText(time), icon: 'timer', onPressed: () async {
                final t = await pickDueTime(ctx, time);
                if (t != null && ctx.mounted) setSt(() => time = t);
              }),
            ]),
          ]),
          actions: [
            PPButton('Cancel', kind: BtnKind.ghost, onPressed: () => Navigator.pop(ctx, false)),
            PPButton('Save changes', kind: BtnKind.primary, onPressed: () => Navigator.pop(ctx, true)),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final due = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    final moved = due != DateTime(at.year, at.month, at.day, at.hour, at.minute);
    await _run(() async {
      final r = asMap(await api.patch(_path, {'title': title.trim(), if (moved) 'due': due.toUtc().toIso8601String()}));
      if (!mounted) return;
      setState(() => _h = r);
      toast(context, 'Changed');
    });
  }

  Future<void> _delete() async {
    if (!await ppAsk(context, title: 'Delete ${asStr(_h!['title'])}?', text: 'It disappears for the whole class, with all answers and marks.', yes: 'Delete', danger: true)) return;
    await _run(() async {
      await api.delete(_path);
      if (!mounted) return;
      toast(context, 'Homework deleted');
      Navigator.of(context).pop();
    });
  }
}

/// A heading that opens and closes what is under it.
class _Fold extends StatefulWidget {
  final String title;
  final Widget child;
  final bool open;
  const _Fold({required this.title, required this.child, this.open = false});
  @override
  State<_Fold> createState() => _FoldState();
}

class _FoldState extends State<_Fold> {
  late bool _open = widget.open;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 8),
        Align(alignment: Alignment.centerLeft, child: LinkText(_open ? 'Hide ${widget.title.toLowerCase()}' : widget.title, onTap: () => setState(() => _open = !_open))),
        if (_open) ...[const SizedBox(height: 8), widget.child],
      ]);
}
