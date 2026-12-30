import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/brand_details.dart';
import '../widgets/common.dart';
import '../widgets/data_booklet_edge.dart';
import '../widgets/icons.dart';
import '../widgets/lanterns.dart';
import '../widgets/subject_art.dart';
import 'question_card.dart';

/// One question at a time: a top bar with previous / next and progress,
/// the question in the middle, its actions at the bottom.
class QuestionPager extends StatefulWidget {
  final List<Question> questions;
  final int initialIndex;
  final int? total;
  final String title;

  /// Loads the next batch when the student reaches the end of [questions].
  final Future<List<Question>> Function()? loadMore;
  final VoidCallback? onClose;
  final VoidCallback? onFinished;

  /// Timed paper: the countdown starts at once with this many minutes, and the
  /// last button reads "Hand in".
  final int? timedMinutes;

  const QuestionPager({
    super.key,
    required this.questions,
    this.initialIndex = 0,
    this.total,
    this.title = '',
    this.loadMore,
    this.onClose,
    this.onFinished,
    this.timedMinutes,
  });

  @override
  State<QuestionPager> createState() => QuestionPagerState();
}

class QuestionPagerState extends State<QuestionPager> {
  late final List<Question> _qs = List.of(widget.questions);
  late int index = widget.initialIndex.clamp(0, _qs.isEmpty ? 0 : _qs.length - 1).toInt();
  bool _loading = false;

  // Compact optional session timer (off -> stopwatch -> countdown at 1.2 min/mark).
  late int _timerMode = widget.timedMinutes != null ? 2 : 0; // 0 hidden/tap-to-start, 1 stopwatch, 2 countdown
  int _elapsedSec = 0;
  DateTime? _lastTick;
  Timer? _ticker;
  bool _sessionLogged = false;
  final Set<int> _sessionGradedIds = <int>{};
  final Map<int, PassState> _passes = {}; // answers given in this sitting: going back shows them, and they still count once
  bool get _timed => widget.timedMinutes != null;
  int _timerFrom = 0; // the stopwatch and the countdown start when they are switched on, not when the page was opened
  int get _shownSec => _timed ? _elapsedSec : _elapsedSec - _timerFrom;
  late final DateTime _startedAt = DateTime.now();
  AppState? _app;

  int get _budgetSec {
    if (widget.timedMinutes != null && widget.timedMinutes! > 0) return widget.timedMinutes! * 60;
    final marks = _qs.fold<int>(0, (sum, q) => sum + math.max(1, q.marks));
    return math.max(300, (marks * 72).round());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = Provider.of<AppState>(context, listen: false);
  }

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      // A countdown runs by the clock: the seconds the phone slept count too. Practice counts time on the page.
      final now = (_app?.clock ?? DateTime.now)();
      final gap = _lastTick == null ? 1 : now.difference(_lastTick!).inSeconds;
      _lastTick = now;
      _elapsedSec += (_timed || _timerMode == 2) && gap > 1 ? gap : 1;
      if (_timerMode != 0) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _logSessionIfMeaningful();
    super.dispose();
  }

  void _logSessionIfMeaningful() {
    if (_sessionLogged || (_elapsedSec < 15 && !_timed) || _qs.isEmpty || _sessionGradedIds.isEmpty) return;
    _sessionLogged = true;
    final attempted = _qs.where((q) => _sessionGradedIds.contains(q.id) && q.status.isNotEmpty).toList();
    if (attempted.isEmpty) return;
    final correct = attempted.where((q) => q.status == 'correct').length;
    final partial = attempted.where((q) => q.status == 'partial').length;
    final wrong = attempted.where((q) => q.status == 'wrong').length;
    final marksPoss = attempted.fold<int>(0, (a, q) => a + math.max(1, q.marks));
    final marksEarn = attempted.fold<int>(
      0,
      (a, q) => a + (q.status == 'correct' ? math.max(1, q.marks) : (q.status == 'partial' ? q.partMarks ?? (math.max(1, q.marks) / 2).ceil() : 0)),
    );
    final timed = _timed || _timerMode == 2;
    final payload = {
      'title': widget.title.isNotEmpty ? widget.title : _qs.first.subject,
      'subject_name': _qs.first.subject,
      'mode': timed ? 'timed' : 'practice',
      'duration_sec': timed ? math.min(_elapsedSec, _budgetSec * 2) : _elapsedSec, // not the hours it was left open
      'target_sec': timed ? _budgetSec : 0,
      'question_count': attempted.length,
      'correct_count': correct,
      'partial_count': partial,
      'wrong_count': wrong,
      'marks_earned': marksEarn,
      'marks_possible': marksPoss,
      'total_marks': marksPoss,
      'started_at': _startedAt.toUtc().toIso8601String(),
    };
    try {
      final app = _app;
      if (app == null || app.auth != AuthStatus.signedIn) return;
      final uid = app.user?.id;
      final epoch = app.api.sessionEpoch;
      if (timed) unawaited(app.store.recordLocalSet(attempted.length));
      final idemKey = Api.newIdempotencyKey();
      unawaited(app.api.post('/api/sessions', payload, const Duration(seconds: 75), idemKey).catchError((Object e) async {
        if (e is ApiException && e.shouldQueue && app.auth == AuthStatus.signedIn && app.user?.id == uid && app.api.sessionEpoch == epoch) {
          await app.queueOfflineWrite(
            method: 'POST',
            path: '/api/sessions',
            body: payload,
            dedupeKey: 'sess:${_startedAt.millisecondsSinceEpoch}',
            idempotencyKey: idemKey,
          );
        }
        return null;
      }));
    } catch (_) {}
  }

  String _fmtSec(int sec) {
    final s = sec.abs();
    final m = s ~/ 60;
    final r = s % 60;
    return '${sec < 0 ? '-' : ''}${m.toString().padLeft(2, '0')}:${r.toString().padLeft(2, '0')}';
  }

  int get _total {
    final t = widget.total ?? _qs.length;
    return t < _qs.length ? _qs.length : t;
  }

  Future<void> go(int delta) async {
    final i = index + delta;
    if (i < 0) return;
    if (i >= _qs.length) {
      if (widget.loadMore != null && _qs.length < _total && !_loading) {
        setState(() => _loading = true);
        try {
          final more = await widget.loadMore!();
          if (!mounted) return;
          setState(() {
            _qs.addAll(more.where((m) => !_qs.any((q) => q.id == m.id)));
            _loading = false;
          });
          if (i < _qs.length) {
            setState(() => index = i);
          } else {
            toast(context, 'Couldn\'t load more questions');
          }
        } catch (_) {
          if (mounted) {
            setState(() => _loading = false);
            toast(context, 'Couldn\'t load more questions');
          }
        }
        return;
      }
      if (widget.onFinished != null) {
        widget.onFinished!();
      } else {
        toast(context, 'That was the last one.');
      }
      return;
    }
    setState(() => index = i);
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final n = _qs.length;
    if (n == 0) return const PPEmptyState(title: 'No questions here', body: 'Try different filters.');
    final q = _qs[index];
    final last = index == n - 1 && !(widget.loadMore != null && n < _total);
    final title = widget.title.isNotEmpty ? widget.title : (q.topicName.isNotEmpty ? q.topicName : q.subject);

    return Stack(children: [
      // The subject's colours sit behind the header and fade into the page.
      Positioned(left: 0, right: 0, top: 0, height: 150, child: SubjectWash(subject: q.subject, fadeTo: c.bg)),
      Column(children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 8, 0),
                child: Row(children: [
                  if (widget.onClose != null)
                    IconButton(
                      tooltip: 'Back',
                      onPressed: widget.onClose,
                      style: IconButton.styleFrom(backgroundColor: c.paper.withValues(alpha: 0.85)),
                      icon: PPIcon('arrow-left', size: 22, color: c.ink),
                    ),
                  if (widget.onClose == null) const SizedBox(width: 12),
                  Expanded(
                    child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.2)),
                  ),
                  // Tap to cycle timer: Off -> Stopwatch -> Exam Countdown
                  GestureDetector(
                    onTap: _timed
                        ? null // the paper has its own time
                        : () => setState(() {
                              if (_timerMode == 0) _timerFrom = _elapsedSec;
                              _timerMode = (_timerMode + 1) % 3;
                            }),
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 36, minWidth: 48),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      margin: const EdgeInsets.only(right: 6),
                      decoration: BoxDecoration(
                        color: _timerMode == 0 ? c.paper.withValues(alpha: 0.85) : (_timerMode == 2 && _shownSec > _budgetSec ? c.badSoft : c.surface2),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: _timerMode == 0 ? c.line2 : Colors.transparent),
                      ),
                      child: Text(
                        _timerMode == 0
                            ? 'Timer'
                            : (_timerMode == 1 ? _fmtSec(_shownSec) : _fmtSec(_budgetSec - _shownSec)),
                        textScaler: TextScaler.linear(MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.35)),
                        style: PPType.mono(
                          context,
                          size: 11,
                          color: _timerMode == 2 && _shownSec > _budgetSec ? c.bad : (_timerMode == 0 ? c.ink2 : c.ink),
                          weight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: c.paper.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: c.line),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        tooltip: 'Previous question',
                        visualDensity: VisualDensity.compact,
                        onPressed: index > 0 ? () => go(-1) : null,
                        icon: PPIcon('chev-left', size: 20, color: index > 0 ? c.ink : c.muted.withValues(alpha: 0.45)),
                      ),
                      Text(
                        '${index + 1} / $_total',
                        textScaler: TextScaler.linear(MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.35)),
                        style: PPType.mono(context, size: 12, color: c.ink),
                      ),
                      IconButton(
                        tooltip: 'Next question',
                        visualDensity: VisualDensity.compact,
                        onPressed: _loading ? null : () => go(1),
                        icon: _loading
                            ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent))
                            : PPIcon('chev-right', size: 20, color: c.ink),
                      ),
                    ]),
                  ),
                ]),
              ),
              if (widget.timedMinutes != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 20, 4),
                  child: IncenseClock(
                    started: _startedAt,
                    length: Duration(seconds: _budgetSec),
                    elapsed: Duration(seconds: _elapsedSec),
                  ),
                ),
              Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 2), child: _Progress(count: _total, index: index, statuses: [for (final x in _qs) x.status])),
            ]),
          ),
        ),
        Expanded(
          child: QuestionCard(
            key: ValueKey('pq${q.id}'),
            q: q,
            pass: _passes.putIfAbsent(q.id, PassState.new),
            number: index + 1,
            paged: true,
            onChanged: () => _sessionGradedIds.add(q.id),
            nextLabel: last ? (widget.timedMinutes != null ? 'Hand in' : (widget.onFinished != null ? 'Finish' : 'Done')) : 'Next question',
            onNext: () => go(1),
          ),
        ),
      ]),
      DataBookletEdge(subject: q.subject, paper: q.paper, year: q.year),
    ]);
  }
}

class _Progress extends StatelessWidget {
  final int count;
  final int index;
  final List<String> statuses;
  const _Progress({required this.count, required this.index, this.statuses = const []});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    if (count > 30) return ThinBar((index + 1) / count, color: c.accent);
    Color fill(int i) {
      final st = i < statuses.length ? statuses[i] : '';
      if (st == 'correct') return c.ok;
      if (st == 'partial') return c.warn;
      if (st == 'wrong') return c.bad;
      return c.line;
    }

    Widget key(Color col, String t, {bool border = false}) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: col,
              borderRadius: BorderRadius.circular(3),
              border: border ? Border.all(color: c.muted.withValues(alpha: 0.45)) : null,
            ),
          ),
          const SizedBox(width: 4),
          Text(t, style: PPType.body(context, size: 11, color: c.muted, height: 1.1)),
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        for (var i = 0; i < count; i++)
          Expanded(
            child: Container(
              height: 7,
              margin: EdgeInsets.only(right: i == count - 1 ? 0 : 4),
              decoration: BoxDecoration(
                color: i == index ? c.paper : fill(i),
                borderRadius: BorderRadius.circular(4),
                border: i == index ? Border.all(color: c.ink, width: 2) : null,
              ),
            ),
          ),
      ]),
      const SizedBox(height: 6),
      ExcludeSemantics(
        child: Wrap(spacing: 12, runSpacing: 4, children: [
          key(c.ok, 'Full marks'),
          key(c.warn, 'Partly'),
          key(c.bad, 'Missed it'),
          key(c.line, 'Not yet', border: true),
        ]),
      ),
    ]);
  }
}
