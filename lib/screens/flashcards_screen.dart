import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/exam_cards.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/subject_art.dart';
import '../widgets/web_ui.dart';
import 'settings_screen.dart';

/// Submits a Paper 1 MCQ flashcard attempt with optimistic local writes and
/// definitive-rejection rollback matching [QuestionCard]. Kept for regression tests.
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
    final r = asMap(await app.write(
        () => app.api.post('/api/bank/question/${question.id}/attempt', body, const Duration(seconds: 75), idemKey)));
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

/// A turned card follows the finger sideways: left for Again, right for Good. Short of the mark it springs back.
class SwipeToRate extends StatefulWidget {
  final bool enabled;
  final ValueChanged<String> onRate;
  final Widget child;
  const SwipeToRate({super.key, required this.enabled, required this.onRate, required this.child});
  @override
  State<SwipeToRate> createState() => _SwipeToRateState();
}

class _SwipeToRateState extends State<SwipeToRate> with SingleTickerProviderStateMixin {
  static const double _threshold = 90;
  late final AnimationController _back = AnimationController.unbounded(vsync: this);
  double get _dx => _back.value;

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  void _settle() {
    if (PPMotion.reduced(context)) {
      _back.value = 0;
    } else {
      _back.animateTo(0, duration: PPMotion.short, curve: PPMotion.easeOut);
    }
  }

  void _release() {
    final rating = _dx <= -_threshold ? 'again' : (_dx >= _threshold ? 'good' : '');
    if (rating.isEmpty) {
      _settle();
      return;
    }
    _back.value = 0;
    widget.onRate(rating);
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final on = widget.enabled;
    return GestureDetector(
      // sideways only, so the page still scrolls up and down
      onHorizontalDragStart: on ? (_) => _back.stop() : null,
      onHorizontalDragUpdate: on ? (d) => _back.value += d.delta.dx : null,
      onHorizontalDragEnd: on ? (_) => _release() : null,
      onHorizontalDragCancel: on ? _settle : null,
      child: AnimatedBuilder(
        animation: _back,
        child: widget.child,
        builder: (context, child) => Transform.translate(
          offset: Offset(_dx, 0),
          child: Stack(fit: StackFit.passthrough, children: [
            child!,
            if (_dx.abs() >= _threshold)
              Positioned(
                top: 12,
                left: _dx > 0 ? 12 : null,
                right: _dx < 0 ? 12 : null,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: _dx > 0 ? c.okSoft : c.badSoft,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: _dx > 0 ? c.ok : c.bad),
                  ),
                  child: Text(_dx > 0 ? 'Good' : 'Again', style: PPType.body(context, size: 15, weight: FontWeight.w700, color: _dx > 0 ? c.ok : c.bad)),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

enum _CardScreen { home, list, study }

class _CardSelection {
  final bool today;
  final String pile;
  final String cat;
  final String theme;
  final String deck;
  final bool all;

  const _CardSelection({
    this.today = false,
    this.pile = '',
    this.cat = '',
    this.theme = '',
    this.deck = '',
    this.all = false,
  });
}

class _StudySession {
  final List<String> ids;
  int i = 0;
  bool revealed = false;
  String typed = '';
  bool checked = false;
  final Map<String, int> rated = {'again': 0, 'hard': 0, 'good': 0, 'easy': 0};
  final List<String> missed = [];
  final _CardSelection? from;

  _StudySession({required this.ids, this.from});

  bool get done => i >= ids.length;
}

class _PileCounts {
  int due = 0;
  int fresh = 0;
  int learning = 0;
  int known = 0;

  int newLeft = 0;

  int get today => due + math.min(fresh, newLeft);
}

/// Exam essentials cards (same as the website and iOS Cards tab): markscheme wording
/// for definitions, laws, equations and command terms, reviewed with FSRS on the server.
/// Home (piles, kinds or topics, your decks) -> list -> study session (Flip / Write it).
class FlashcardsScreen extends StatefulWidget {
  const FlashcardsScreen({super.key});

  @override
  State<FlashcardsScreen> createState() => _FlashcardsScreenState();
}

class _FlashcardsScreenState extends State<FlashcardsScreen> {
  static const List<(String, String)> _ratings = [
    ('again', 'Again'),
    ('hard', 'Hard'),
    ('good', 'Good'),
    ('easy', 'Easy'),
  ];

  static const Map<String, String> _pileNames = {
    'today': 'Today',
    'learning': 'Learning',
    'known': 'Known',
  };

  List<ExamCardSubject> _subjects = const [];
  Map<String, ExamCardReview> _reviews = {};
  final Map<String, String> _newIntervals = Map<String, String>.from(ExamCards.defaultNewIntervals);
  bool _loading = true;
  String? _error;
  bool _reviewsFailed = false;

  String _subj = '';
  String _group = 'kind'; // 'kind' | 'topic'
  String _studyMode = 'flip'; // 'flip' | 'write'
  bool _allIb = false; // every deck on the shelf, or only my subjects
  String _tab = '';
  String _query = '';

  _CardScreen _screen = _CardScreen.home;
  _CardSelection _listSel = const _CardSelection();
  String _listFilter = '';
  bool _hideAnswers = false;
  final Set<String> _shown = {};
  final Set<String> _picks = {};
  List<ExamDeck> _decks = const [];
  _StudySession? _session;
  bool _heroFlipped = false;

  final TextEditingController _searchCtl = TextEditingController();
  final TextEditingController _typedCtl = TextEditingController();

  bool _liveCardsLoaded = false;
  bool _liveReviewsLoaded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_initPrefsAndDecks());
      unawaited(_load());
    });
  }

  @override
  void dispose() {
    _searchCtl.dispose();
    _typedCtl.dispose();
    super.dispose();
  }

  int get _userId => context.read<AppState>().user?.id ?? 0;

  Future<void> _initPrefsAndDecks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedSubj = prefs.getString('pp_ex_subj') ?? '';
      final savedGroup = prefs.getString('pp_ex_group') ?? 'kind';
      final savedMode = prefs.getString('pp_ex_mode') ?? 'flip';
      final savedAll = prefs.getString('pp_ex_all') ?? '';
      final decks = await ExamDecks.all(_userId);
      if (mounted) {
        setState(() {
          _allIb = savedAll == '1';
          if (savedSubj.isNotEmpty) _subj = savedSubj;
          _group = savedGroup == 'topic' ? 'topic' : 'kind';
          _studyMode = savedMode == 'write' ? 'write' : 'flip';
          _decks = decks;
          if (_subjects.isNotEmpty) _ensureValidSubject();
        });
      }
    } catch (_) {}
  }

  Future<void> _savePref(String key, String value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    } catch (_) {}
  }

  Future<void> _seedFromCache(AppState app) async {
    final cachedCards = await app.store.readJson('exam_cards');
    if (cachedCards is Map && mounted && !_liveCardsLoaded && _subjects.isEmpty) {
      final parsed = ExamCards.parse(asMap(cachedCards));
      if (parsed.isNotEmpty) {
        setState(() {
          _subjects = parsed;
          _ensureValidSubject();
        });
      }
    }
    final cachedRevs = await app.store.readJson('exam_cards_reviews');
    if (cachedRevs is Map && mounted && !_liveReviewsLoaded) {
      setState(() => _applyReviewsPayload(asMap(cachedRevs)));
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    final app = context.read<AppState>();
    unawaited(_loadBegun(app));
    // Seed immediately from offline SWR cache in parallel without blocking the live request.
    if (_subjects.isEmpty) {
      unawaited(_seedFromCache(app));
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = asMap(await app.api.get('/static/exam_cards.json'));
      final parsed = ExamCards.parse(raw);
      if (parsed.isNotEmpty) {
        _liveCardsLoaded = true;
        unawaited(app.store.writeJson('exam_cards', raw));
      }
      if (!mounted) return;
      setState(() {
        if (parsed.isNotEmpty) _subjects = parsed;
        _ensureValidSubject();
        _error = _subjects.isEmpty ? 'No cards yet.' : null;
      });
      try {
        if (app.outboxCount > 0) await app.drainOutbox().timeout(const Duration(seconds: 5), onTimeout: () => 0); // ratings given offline first, or their cards look due again
        final revRaw = asMap(await app.api.get('/api/exam-cards/reviews'));
        // Preserve any still-queued offline card reviews (e.g. if drainOutbox timed out on a slow server)
        if (app.outboxCount > 0) {
          try {
            final pendingRevs = (await app.store.readOutbox()).where((e) => e.dedupeKey.startsWith('ex_rev:')).toList();
            if (pendingRevs.isNotEmpty) {
              final merged = Map<String, dynamic>.from(asMap(revRaw['reviews']));
              for (final e in pendingRevs) {
                final cid = e.dedupeKey.substring('ex_rev:'.length);
                final local = _reviews[cid];
                if (local != null) merged[cid] = local.toJson();
              }
              revRaw['reviews'] = merged;
            }
          } catch (_) {}
        }
        _liveReviewsLoaded = true;
        unawaited(app.store.writeJson('exam_cards_reviews', revRaw));
        if (!mounted) return;
        setState(() {
          _applyReviewsPayload(revRaw);
          _reviewsFailed = false;
        });
      } catch (_) {
        if (mounted) setState(() => _reviewsFailed = true);
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          if (_subjects.isEmpty) _error = e.message;
          _reviewsFailed = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_subjects.isEmpty) _error = '$e';
          _reviewsFailed = true;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _applyReviewsPayload(Map<String, dynamic> r) {
    final out = <String, ExamCardReview>{};
    asMap(r['reviews']).forEach((k, v) {
      out[k] = ExamCardReview.fromJson(asMap(v));
    });
    _reviews = out;
    final ni = asMap(r['new_intervals']);
    for (final k in const ['again', 'hard', 'good', 'easy']) {
      final v = asStr(ni[k]);
      if (v.isNotEmpty) _newIntervals[k] = v;
    }
  }

  void _ensureValidSubject() {
    if (_subjects.any((s) => s.key == _subj)) return;
    final ordered = _orderedSubjects;
    if (ordered.isNotEmpty) {
      _subj = ordered.first.key;
      unawaited(_savePref('pp_ex_subj', _subj));
    }
  }

  Map<String, ExamCard> get _byId {
    final out = <String, ExamCard>{};
    for (final s in _subjects) {
      for (final card in s.cards) {
        out.putIfAbsent(card.id, () => card);
      }
    }
    return out;
  }

  /// User's subjects first, then the remaining decks.
  List<ExamCardSubject> get _orderedSubjects {
    final userSubjects = context.read<AppState>().user?.subjects ?? const <SubjectPref>[];
    final mine = userSubjects.map((s) => ExamCards.keyForSubject(s.subject)).whereType<String>().toList();
    final copy = List<ExamCardSubject>.from(_subjects);
    copy.sort((a, b) {
      final x = mine.indexOf(a.key);
      final y = mine.indexOf(b.key);
      final rx = x >= 0 ? x : 99;
      final ry = y >= 0 ? y : 99;
      return rx.compareTo(ry);
    });
    return copy;
  }

  /// The decks on the shelf: mine, or all of them.
  List<ExamCardSubject> get _shelf {
    final userSubjects = context.read<AppState>().user?.subjects ?? const <SubjectPref>[];
    final mine = userSubjects.map((s) => ExamCards.keyForSubject(s.subject)).whereType<String>().toSet();
    final own = _orderedSubjects.where((s) => mine.contains(s.key)).toList();
    return _allIb || own.isEmpty ? _orderedSubjects : own;
  }

  ExamCardSubject? get _current {
    for (final s in _subjects) {
      if (s.key == _subj) return s;
    }
    final ordered = _orderedSubjects;
    return ordered.isEmpty ? null : ordered.first;
  }

  List<ExamCard> get _cards => _current?.cards ?? const [];

  String get _nowIso => ExamCards.iso();

  ExamCardState _cardState(ExamCard card) => ExamCards.state(_reviews[card.id], _nowIso);

  _PileCounts _counts(List<ExamCard> list) {
    final o = _PileCounts()..newLeft = ExamCards.newLeft(list, _reviews, _begunToday);
    for (final card in list) {
      switch (_cardState(card)) {
        case ExamCardState.due:
          o.due++;
        case ExamCardState.fresh:
          o.fresh++;
        case ExamCardState.learning:
        case ExamCardState.known:
          if (ExamCards.pile(_reviews[card.id]) == 'known') {
            o.known++;
          } else {
            o.learning++;
          }
      }
    }
    return o;
  }

  List<ExamCard> _listCards(_CardSelection sel) {
    if (sel.deck.isNotEmpty) {
      ExamDeck? found;
      for (final d in _decks) {
        if (d.id == sel.deck) {
          found = d;
          break;
        }
      }
      final map = _byId;
      return (found?.ids ?? const <String>[]).map((id) => map[id]).whereType<ExamCard>().toList();
    }
    if (sel.today) {
      final ord = ExamCards.order(_cards, _reviews);
      final due = ord.where((c) => _cardState(c) == ExamCardState.due).toList();
      final fresh = ord.where((c) => _cardState(c) == ExamCardState.fresh).take(ExamCards.newLeft(_cards, _reviews, _begunToday)).toList();
      return [...due, ...fresh];
    }
    if (sel.pile.isNotEmpty) {
      return _cards
          .where((c) =>
              _cardState(c) != ExamCardState.fresh &&
              _cardState(c) != ExamCardState.due &&
              ExamCards.pile(_reviews[c.id]) == sel.pile)
          .toList();
    }
    return _cards
        .where((c) => (sel.cat.isEmpty || c.cat == sel.cat) && (sel.theme.isEmpty || c.theme == sel.theme))
        .toList();
  }

  String _listTitle(_CardSelection sel) {
    if (sel.deck.isNotEmpty) {
      for (final d in _decks) {
        if (d.id == sel.deck) return d.name;
      }
      return 'Deck';
    }
    if (sel.today) return "Today's cards";
    if (sel.pile.isNotEmpty) return _pileNames[sel.pile] ?? 'Cards';
    if (sel.cat.isNotEmpty) return _current?.catName(sel.cat) ?? sel.cat;
    if (sel.theme.isNotEmpty) return '${sel.theme} · ${_current?.themeName(sel.theme) ?? ''}';
    return 'All ${_current?.name ?? ''} cards';
  }

  _CardSelection _tabSel(String k) {
    if (k.isEmpty) return const _CardSelection(all: true);
    if (_group == 'topic') return _CardSelection(theme: k);
    return _CardSelection(cat: k);
  }

  void _openList(_CardSelection sel) {
    setState(() {
      _listSel = sel;
      _listFilter = '';
      _shown.clear();
      _screen = _CardScreen.list;
    });
  }

  void _startSession(List<ExamCard> list, {_CardSelection? from}) {
    final ids = list.map((c) => c.id).toList();
    if (ids.isEmpty) {
      toast(context, 'No cards to study here yet.');
      return;
    }
    _typedCtl.clear();
    setState(() {
      _session = _StudySession(ids: ids, from: from);
      _screen = _CardScreen.study;
    });
  }

  void _leaveStudy() {
    final from = _session?.from;
    _typedCtl.clear();
    setState(() {
      if (from != null) {
        _listSel = from;
        _screen = _CardScreen.list;
      } else {
        _screen = _CardScreen.home;
      }
      _session = null;
    });
  }

  void _flipStudyCard() {
    final s = _session;
    if (s == null) return;
    HapticFeedback.selectionClick();
    setState(() => s.revealed = !s.revealed);
  }

  String _interval(ExamCard card, String rating) {
    final v = _reviews[card.id]?.intervals[rating];
    if (v != null && v.isNotEmpty) return v;
    return _newIntervals[rating] ?? '';
  }

  /// The cards first answered on this phone today, and whether they were new then.
  Map<String, bool> _begun = {};
  String _begunDay = '';

  Map<String, bool> get _begunToday => _begunDay == ExamCards.day(DateTime.now()) ? _begun : const {};

  Future<void> _loadBegun(AppState app) async {
    final raw = await app.store.readJson('exam_cards_begun');
    if (raw is! Map || !mounted || raw['day'] != ExamCards.day(DateTime.now())) return;
    setState(() {
      _begunDay = '${raw['day']}';
      _begun = {for (final e in asMap(raw['ids']).entries) e.key: e.value == true, ..._begun};
    });
  }

  void _noteBegun(AppState app, ExamCard card) {
    final today = ExamCards.day(DateTime.now());
    if (_begunDay != today) _begun = {};
    _begunDay = today;
    _begun.putIfAbsent(card.id, () => _cardState(card) == ExamCardState.fresh);
    unawaited(app.store.writeJson('exam_cards_begun', {'day': today, 'ids': _begun}));
  }

  Future<void> _rate(ExamCard card, String rating) async {
    final s = _session;
    if (s == null || s.done || s.ids[s.i] != card.id) return;
    final app = context.read<AppState>();
    HapticFeedback.lightImpact();
    _noteBegun(app, card);

    setState(() {
      s.rated[rating] = (s.rated[rating] ?? 0) + 1;
      if (rating == 'again') s.missed.add(card.id);
      s.i += 1;
      s.revealed = false;
      s.checked = false;
      s.typed = '';
      _typedCtl.clear();
    });

    // Save in the background with a single idempotency key per rating; queue if offline.
    final path = '/api/exam-cards/${Uri.encodeComponent(card.id)}/review';
    final body = {'rating': rating};
    final idemKey = Api.newIdempotencyKey();
    try {
      final res = asMap(await app.write(() => app.api.post(path, body, const Duration(seconds: 75), idemKey)));
      final rev = asMap(res['review']);
      if (rev.isNotEmpty && mounted) {
        setState(() => _reviews[card.id] = ExamCardReview.fromJson(rev));
        _persistReviewsCache(app);
      }
    } on ApiException catch (e) {
      if (e.shouldQueue) {
        await app.queueOfflineWrite(
          method: 'POST',
          path: path,
          body: body,
          dedupeKey: 'ex_rev:${card.id}',
          idempotencyKey: idemKey,
        );
        // Keep it out of "due" on this device until the queued review syncs.
        final later = DateTime.now().toUtc().add(
              rating == 'again' ? const Duration(minutes: 15) : const Duration(hours: 24),
            );
        final prev = _reviews[card.id];
        if (mounted) {
          setState(() {
            _reviews[card.id] = ExamCardReview(
              dueAt: ExamCards.iso(later),
              reps: (prev?.reps ?? 0) + 1,
              lapses: prev?.lapses ?? 0,
              lastRating: rating,
              updatedAt: ExamCards.iso(),
              intervals: prev?.intervals ?? const {},
            );
          });
          _persistReviewsCache(app);
        }
      } else if (mounted) {
        toast(context, e.message);
      }
    } catch (_) {
      // Unexpected non-API error: still apply optimistic local state so UI stays consistent.
      final later = DateTime.now().toUtc().add(
            rating == 'again' ? const Duration(minutes: 15) : const Duration(hours: 24),
          );
      final prev = _reviews[card.id];
      if (mounted) {
        setState(() {
          _reviews[card.id] = ExamCardReview(
            dueAt: ExamCards.iso(later),
            reps: (prev?.reps ?? 0) + 1,
            lapses: prev?.lapses ?? 0,
            lastRating: rating,
            updatedAt: ExamCards.iso(),
            intervals: prev?.intervals ?? const {},
          );
        });
      }
    }
  }

  void _persistReviewsCache(AppState app) {
    final map = <String, dynamic>{};
    _reviews.forEach((k, v) => map[k] = v.toJson());
    unawaited(app.store.writeJson('exam_cards_reviews', {
      'reviews': map,
      'new_intervals': _newIntervals,
    }));
  }

  Future<void> _promptSaveDeck() async {
    if (_picks.isEmpty) return;
    final ctl = TextEditingController(text: 'Mock revision');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final c = PPColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.paper,
          title: Text('Name this deck', style: PPType.display(ctx, size: 20, weight: FontWeight.w600)),
          content: TextField(
            controller: ctl,
            autofocus: true,
            decoration: ppInput(ctx, hint: 'Deck name'),
            textInputAction: TextInputAction.done,
            onSubmitted: (v) => Navigator.of(ctx).pop(v),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.of(ctx).pop(ctl.text), child: const Text('Save deck')),
          ],
        );
      },
    );
    ctl.dispose();
    if (name == null || !mounted) return;
    final trimmed = name.trim();
    if (trimmed.isEmpty || _picks.isEmpty) return;
    final deck = ExamDeck(
      id: 'd${(DateTime.now().millisecondsSinceEpoch ~/ 1000).toRadixString(36)}',
      name: trimmed.length > 60 ? trimmed.substring(0, 60) : trimmed,
      subj: _current?.key ?? '',
      ids: _picks.toList(),
    );
    final updated = [deck, ..._decks];
    setState(() {
      _decks = updated;
      _picks.clear();
    });
    await ExamDecks.save(updated, _userId);
    if (mounted) toast(context, 'Saved “${deck.name}”');
  }

  Future<void> _deleteDeck(String id) async {
    final at = _decks.indexWhere((d) => d.id == id);
    if (at < 0) return;
    final gone = _decks[at];
    final updated = _decks.where((d) => d.id != id).toList();
    setState(() {
      _decks = updated;
      _screen = _CardScreen.home;
    });
    final owner = _userId;
    await ExamDecks.save(updated, owner);
    if (!mounted) return;
    toastUndo(context, 'Deck deleted', () {
      if (!mounted || _userId != owner || _decks.any((d) => d.id == id)) return;
      setState(() => _decks = [..._decks]..insert(at.clamp(0, _decks.length), gone));
      unawaited(ExamDecks.save(_decks, owner));
    });
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    if (_loading && _subjects.isEmpty) {
      return const LoadingView(label: 'Loading cards…');
    }
    if (_error != null && _subjects.isEmpty) {
      return MessageView(
        title: "Couldn't load cards",
        body: _error,
        actionLabel: 'Try again',
        onAction: _load,
      );
    }
    switch (_screen) {
      case _CardScreen.home:
        return _buildHome(context);
      case _CardScreen.list:
        return _buildList(context);
      case _CardScreen.study:
        return _buildStudy(context);
    }
  }

  // ---------------------------------------------------------------------------
  // Home
  // ---------------------------------------------------------------------------

  Widget _buildHome(BuildContext context) {
    final c = PPColors.of(context);
    final w = MediaQuery.sizeOf(context).width;
    final wide = w >= 760;
    final app = context.watch<AppState>();
    final qTrim = _query.trim();
    final qNorm = ExamCards.norm(qTrim);
    final hits = qTrim.isEmpty
        ? const <ExamCard>[]
        : _cards
            .where((card) => ExamCards.norm('${card.question} ${card.answer.replaceAll('**', '')} ${card.code}')
                .contains(qNorm))
            .toList();

    return PageBody(
      maxWidth: 1000,
      onRefresh: _load,
      padding: EdgeInsets.fromLTRB(wide ? 32 : 18, wide ? 24 : 12, wide ? 32 : 18, 28),
      children: [
        LargeTitle('Cards', trailing: [
          Semantics(
            button: true,
            label: 'Settings',
            excludeSemantics: true,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => openSettings(context),
              child: AvatarCircle(avatarId: app.avatar, photo: app.photo, initial: app.user?.initial ?? 'U', size: 40),
            ),
          ),
        ]),
        const SizedBox(height: 14),
        _buildSearchBar(context),
        const SizedBox(height: 12),
        if ((app.user?.subjects ?? []).isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: WideSegmented<bool>(
                options: const [(false, 'My subjects'), (true, 'All IB')],
                value: _allIb,
                onChanged: (v) {
                  setState(() => _allIb = v);
                  unawaited(_savePref('pp_ex_all', v ? '1' : ''));
                },
              ),
            ),
          ),
        _buildSubjectDecks(context),
        const SizedBox(height: 6),
        if (qTrim.isNotEmpty) ...[
          Text('${hits.length} card${hits.length == 1 ? '' : 's'} match',
              style: PPType.body(context, size: 13, color: c.muted)),
          const SizedBox(height: 10),
          _buildRows(context, hits),
        ] else ...[
          _buildPanel(context, wide),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.only(top: 10),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
            child: Text(
              'Wording follows IB markschemes. Highlighted words are the ones that earn the mark.',
              style: PPType.body(context, size: 13.5, color: c.muted, height: 1.4),
            ),
          ),
        ],
      ],
    );
  }

  static String _short(String name) => name.replaceAll('Business Management', 'Business');

  Color _tone(PPColors c) => subjectTone(_short(_current?.name ?? ''), dark: c.dark);

  /// The chosen deck's own sheet, in its colour, with the subject's name on the tab.
  Widget _buildPanel(BuildContext context, bool wide) {
    final c = PPColors.of(context);
    final tone = _tone(c);
    final tint = Color.alphaBlend(tone.withValues(alpha: c.dark ? .16 : .1), c.bg);
    final two = wide && MediaQuery.textScalerOf(context).scale(1) < 1.6;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Flexible(
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            decoration: BoxDecoration(color: tint, borderRadius: const BorderRadius.vertical(top: Radius.circular(14))),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 9, height: 9, decoration: BoxDecoration(color: tone, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Flexible(
                child: Text(_short(_current?.name ?? ''),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.2)),
              ),
            ]),
          ),
        ),
      ]),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
        decoration: BoxDecoration(
          color: tint,
          borderRadius: const BorderRadius.only(topRight: Radius.circular(20), bottomLeft: Radius.circular(20), bottomRight: Radius.circular(20)),
        ),
        child: two
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: _buildPiles(context)),
                const SizedBox(width: 24),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_buildKinds(context), const SizedBox(height: 20), _buildMyDecks(context)]),
                ),
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _buildPiles(context),
                const SizedBox(height: 24),
                _buildKinds(context),
                const SizedBox(height: 22),
                _buildMyDecks(context),
              ]),
      ),
    ]);
  }

  /// The shelf: one card per deck, with its drawing. The chosen one stands a little higher.
  Widget _buildSubjectDecks(BuildContext context) {
    final c = PPColors.of(context);
    final curKey = _current?.key;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: const EdgeInsets.only(top: 18, bottom: 14),
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, s) in _shelf.indexed) ...[
            if (i > 0) const SizedBox(width: 10),
            _deckCard(context, c, s, s.key == curKey),
          ],
        ]),
      ),
    );
  }

  Widget _deckCard(BuildContext context, PPColors c, ExamCardSubject s, bool on) {
    final name = _short(s.name);
    final tone = subjectTone(name, dark: c.dark);
    final pc = _counts(s.cards);
    final known = s.cards.isEmpty ? 0.0 : pc.known / s.cards.length;
    return Semantics(
      button: true,
      selected: on,
      label: '$name: ${s.cards.length} cards${pc.due > 0 ? ', ${pc.due} due' : ''}',
      excludeSemantics: true,
      child: Transform.translate(
        offset: Offset(0, on ? -8 : 0),
        child: PPPressable(
          child: Material(
            color: c.paper,
            elevation: on ? 6 : 1.5,
            shadowColor: Colors.black.withValues(alpha: c.dark ? .6 : .35),
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: on ? tone : c.line, width: on ? 2 : 1)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                setState(() {
                  _subj = s.key;
                  _tab = '';
                  _heroFlipped = false;
                });
                unawaited(_savePref('pp_ex_subj', s.key));
              },
              child: SizedBox(
                width: 142,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(
                    height: 100,
                    color: Color.alphaBlend(tone.withValues(alpha: c.dark ? .2 : .12), c.paper),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: WebPicture('deck_${s.key}'),
                  ),
                  Container(height: 4, color: tone),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.2)),
                      const SizedBox(height: 3),
                      Text('${s.cards.length} cards', style: PPType.body(context, size: 13.5, color: c.muted, height: 1.25)),
                      const SizedBox(height: 14),
                      Row(children: [
                        Expanded(child: SoftBar(known, tint: tone, height: 4)),
                        const SizedBox(width: 8),
                        Text(pc.due > 0 ? '${pc.due} due' : '${(known * 100).round()}% known',
                            textScaler: TextScaler.noScaling,
                            style: PPType.body(context, size: 11.5, weight: FontWeight.w600, color: pc.due > 0 ? c.accent : c.muted, height: 1.2)),
                      ]),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchBar(BuildContext context) {
    final c = PPColors.of(context);
    return TextField(
      controller: _searchCtl,
      textInputAction: TextInputAction.search,
      decoration: ppInput(
        context,
        hint: 'Search ${_current?.name ?? ''} cards',
        prefix: Padding(padding: const EdgeInsets.all(11), child: PPIcon('search', size: 17, color: c.muted)),
        suffix: _query.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                onPressed: () {
                  _searchCtl.clear();
                  setState(() => _query = '');
                },
                icon: PPIcon('close', size: 16, color: c.muted),
              ),
      ),
      onChanged: (v) => setState(() => _query = v),
    );
  }

  Widget _buildPiles(BuildContext context) {
    final c = PPColors.of(context);
    final pc = _counts(_cards);
    final today = _listCards(const _CardSelection(today: true));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (today.isNotEmpty) _topCard(context, c, today, pc.today),
      Semantics(header: true, child: Text('Today', style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3))),
      const SizedBox(height: 2),
      Text(pc.today > 0 ? '${pc.due} due · ${math.min(pc.fresh, pc.newLeft)} new' : 'All caught up',
          style: PPType.body(context, size: 13.5, color: c.muted, height: 1.3)),
      const SizedBox(height: 16),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: _pileBox(context, c, 'learning', 'Learning', pc.learning, 'Back within three weeks')),
        const SizedBox(width: 12),
        Expanded(child: _pileBox(context, c, 'known', 'Known', pc.known, 'Checked about monthly')),
      ]),
      const SizedBox(height: 16),
      PPButton(
        pc.today > 0 ? 'Study today\'s ${pc.today} card${pc.today == 1 ? '' : 's'}' : 'Nothing to study today',
        kind: BtnKind.primary,
        expand: true,
        height: 48,
        onPressed: pc.today == 0
            ? null
            : () {
                setState(() => _heroFlipped = false);
                _startSession(today);
              },
      ),
      if (_reviewsFailed) ...[
        const SizedBox(height: 10),
        Text(
          "You're offline: piles update when you reconnect.",
          style: PPType.body(context, size: 12.5, color: c.muted),
        ),
      ],
    ]);
  }

  Widget _paper(PPColors c, Color edge, {double radius = 14}) =>
      DecoratedBox(decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(radius), border: Border.all(color: edge)));

  /// The top card of today's pile, slightly turned, with how many are under it. Tap it to turn it over.
  Widget _topCard(BuildContext context, PPColors c, List<ExamCard> today, int count) {
    final card = today.first;
    final tone = _tone(c);
    Widget face(Widget child) => Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 128),
          padding: const EdgeInsets.all(16),
          alignment: Alignment.bottomLeft,
          decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(14), border: Border.all(color: tone, width: 2)),
          child: child,
        );
    Widget under(double angle, double dy, Color edge) => Positioned.fill(
          child: Transform.translate(offset: Offset(0, dy), child: Transform.rotate(angle: angle, child: _paper(c, edge))),
        );
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 20),
      child: Stack(clipBehavior: Clip.none, children: [
        if (today.length > 2) under(.031, 5, c.line),
        if (today.length > 1) under(.0105, 2, c.line2),
        Transform.rotate(
          angle: -.0175,
          child: GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _heroFlipped = !_heroFlipped);
            },
            child: Semantics(
              button: true,
              hint: _heroFlipped ? 'Shows the question' : 'Shows the answer',
              child: FlipPanel(
                flipped: _heroFlipped,
                front: face(Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(card.code.isEmpty ? (_current?.catName(card.cat) ?? '') : card.code,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13, weight: FontWeight.w500, color: c.muted, height: 1.2)),
                      const SizedBox(height: 6),
                      Text(card.question, maxLines: 4, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 16, height: 1.4)),
                    ]),
                  ),
                  const SizedBox(width: 14),
                  Semantics(label: '$count cards today', excludeSemantics: true, child: Text('$count', style: PPType.display(context, size: 36, weight: FontWeight.w700))),
                ])),
                back: face(Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Markscheme wording', style: PPType.body(context, size: 13, weight: FontWeight.w600, color: tone, height: 1.2)),
                  const SizedBox(height: 6),
                  Text.rich(_markedSpan(context, card.answer, size: 15), maxLines: 6, overflow: TextOverflow.ellipsis),
                ])),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  /// Learning and Known: a dashed place on the table until there is a pile on it.
  Widget _pileBox(BuildContext context, PPColors c, String pile, String title, int n, String sub) {
    return Semantics(
      button: true,
      enabled: n > 0,
      label: 'Browse $title: $n cards',
      child: PPPressable(
        enabled: n > 0,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: n == 0 ? null : () => _openList(_CardSelection(pile: pile)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              height: 88,
              child: n == 0
                  ? CustomPaint(painter: DashedBox(c.muted.withValues(alpha: .6), 12))
                  : Stack(fit: StackFit.expand, children: [
                      if (n > 1) Transform.rotate(angle: .035, child: _paper(c, c.line2, radius: 12)),
                      _paper(c, c.line2, radius: 12),
                      Align(
                        alignment: Alignment.bottomRight,
                        child: Padding(padding: const EdgeInsets.all(12), child: Text('$n', style: PPType.display(context, size: 28, weight: FontWeight.w700))),
                      ),
                    ]),
            ),
            const SizedBox(height: 8),
            Text(title, style: PPType.body(context, size: 15.5, weight: FontWeight.w600, color: n > 0 ? c.ink : c.muted, height: 1.25)),
            Text(sub, style: PPType.body(context, size: 13.5, color: c.muted, height: 1.3)),
          ]),
        ),
      ),
    );
  }

  /// Kinds (or topics) as folder tabs over a short list of the most examined cards.
  Widget _buildKinds(BuildContext context) {
    final c = PPColors.of(context);
    final all = _cards;
    final groups = _group == 'topic'
        ? (_current?.themes ?? const <ExamCardNamed>[])
            .map((t) => (key: t.key, name: t.key, n: all.where((card) => card.theme == t.key).length))
            .toList()
        : (_current?.cats ?? const <ExamCardNamed>[])
            .map((k) => (key: k.key, name: k.name, n: all.where((card) => card.cat == k.key).length))
            .toList();
    final tabs = [(key: '', name: 'All', n: all.length), ...groups.where((g) => g.n > 0)];
    final effectiveTab = tabs.any((t) => t.key == _tab) ? _tab : '';
    final sel = _tabSel(effectiveTab);
    final selCards = List<ExamCard>.from(_listCards(sel))..sort((a, b) => b.weight.compareTo(a.weight));

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 230),
          child: WideSegmented<String>(
            options: const [('kind', 'By kind'), ('topic', 'By topic')],
            value: _group,
            onChanged: (v) {
              setState(() {
                _group = v;
                _tab = '';
              });
              unawaited(_savePref('pp_ex_group', v));
            },
          ),
        ),
      ),
      const SizedBox(height: 12),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final (i, t) in tabs.indexed) ...[
            if (i > 0) const SizedBox(width: 5),
            Semantics(
              button: true,
              selected: t.key == effectiveTab,
              child: GestureDetector(
                onTap: () => setState(() => _tab = t.key),
                child: Container(
                  constraints: BoxConstraints(minHeight: t.key == effectiveTab ? 44 : 40),
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: t.key == effectiveTab ? c.paper : c.paper.withValues(alpha: .55),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
                  ),
                  child: Text.rich(TextSpan(children: [
                    TextSpan(text: t.name, style: PPType.body(context, size: 14, weight: t.key == effectiveTab ? FontWeight.w600 : FontWeight.w500, height: 1.2)),
                    TextSpan(text: '  ${t.n}', style: PPType.body(context, size: 12.5, color: c.muted, height: 1.2)),
                  ])),
                ),
              ),
            ),
          ],
        ]),
      ),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: c.paper,
          borderRadius: const BorderRadius.only(topRight: Radius.circular(12), bottomLeft: Radius.circular(12), bottomRight: Radius.circular(12)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final card in selCards.take(6)) _previewRow(context, c, card),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 8, children: [
              Text(
                selCards.length > 6 ? 'Most examined 6 of ${selCards.length}' : '${selCards.length} card${selCards.length == 1 ? '' : 's'}',
                style: PPType.body(context, size: 13.5, color: c.muted),
              ),
              PPButton('Browse all', height: 42, onPressed: () => _openList(sel)),
              PPButton(
                'Study these',
                kind: BtnKind.primary,
                height: 42,
                onPressed: selCards.isEmpty ? null : () => _startSession(ExamCards.order(selCards, _reviews).take(20).toList(), from: sel),
              ),
            ]),
          ),
        ]),
      ),
    ]);
  }

  Widget _previewRow(BuildContext context, PPColors c, ExamCard card) {
    return Container(
      constraints: const BoxConstraints(minHeight: 50),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
      // With very large text the labels go under the question, or they would not fit beside it.
      child: MediaQuery.textScalerOf(context).scale(1) > 1.5
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(card.question, maxLines: 3, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, height: 1.35)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 6, children: [if (card.hl) const LevelBadge('HL'), _pileChip(context, card)]),
            ])
          : Row(children: [
              Expanded(child: Text(card.question, maxLines: 3, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, height: 1.35))),
              if (card.hl) ...[const SizedBox(width: 8), const LevelBadge('HL')],
              const SizedBox(width: 10),
              _pileChip(context, card),
            ]),
    );
  }

  Widget _pileChip(BuildContext context, ExamCard card) {
    final c = PPColors.of(context);
    final st = _cardState(card);
    final pl = (st == ExamCardState.fresh || st == ExamCardState.due) ? 'today' : ExamCards.pile(_reviews[card.id]);
    final tint = pl == 'today' ? _tone(c) : (pl == 'known' ? c.ok : c.warn);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: tint.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(99)),
      child: Text(_pileNames[pl] ?? '',
          style: PPType.body(context, size: 12.5, weight: FontWeight.w600, color: pl == 'today' ? c.ink : tint, height: 1.2)),
    );
  }

  Widget _buildMyDecks(BuildContext context) {
    final c = PPColors.of(context);
    final curKey = _current?.key ?? '';
    final mine = _decks.where((d) => d.subj == curKey || d.subj.isEmpty).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('My decks', style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3)),
      const SizedBox(height: 10),
      if (mine.isEmpty)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.paper,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: c.line),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(10)),
              alignment: Alignment.center,
              child: PPIcon('cards', size: 18, color: c.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'While browsing, tap + on any card to collect it into a deck, for example before a mock.',
                style: PPType.body(context, size: 13.5, color: c.muted, height: 1.4),
              ),
            ),
          ]),
        )
      else
        Container(
          decoration: BoxDecoration(
            color: c.paper,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: c.line),
          ),
          child: Column(children: [
            for (var i = 0; i < mine.length; i++) ...[
              if (i > 0) Divider(height: 1, thickness: 1, indent: 14, color: c.line),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => _openList(_CardSelection(deck: mine[i].id)),
                      child: Row(children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(10)),
                          alignment: Alignment.center,
                          child: PPIcon('layers', size: 17, color: c.ink2),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(mine[i].name, style: PPType.body(context, size: 15, weight: FontWeight.w600)),
                            Text('${mine[i].ids.length} cards', style: PPType.body(context, size: 12.5, color: c.muted)),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                  const SizedBox(width: 8),
                  PPButton(
                    'Study',
                    height: 40,
                    onPressed: () => _startSession(_listCards(_CardSelection(deck: mine[i].id))),
                  ),
                ]),
              ),
            ],
          ]),
        ),
    ]);
  }

  // ---------------------------------------------------------------------------
  // List
  // ---------------------------------------------------------------------------

  Widget _buildList(BuildContext context) {
    final c = PPColors.of(context);
    var all = _listCards(_listSel);
    final chips = <(String, String)>[];
    final cur = _current;
    if (_listSel.cat.isNotEmpty && cur != null) {
      final ths = cur.themes.where((t) => all.any((card) => card.theme == t.key)).toList();
      if (ths.length > 1) {
        chips.add(('', 'All'));
        for (final t in ths) {
          chips.add((t.key, '${t.key} ${t.name}'));
        }
      }
      if (_listFilter.isNotEmpty) all = all.where((card) => card.theme == _listFilter).toList();
    } else if (_listSel.theme.isNotEmpty && cur != null) {
      final ks = cur.cats.where((k) => all.any((card) => card.cat == k.key)).toList();
      if (ks.length > 1) {
        chips.add(('', 'All'));
        for (final k in ks) {
          chips.add((k.key, k.name));
        }
      }
      if (_listFilter.isNotEmpty) all = all.where((card) => card.cat == _listFilter).toList();
    }

    final shownCards = _listSel.deck.isEmpty
        ? (List<ExamCard>.from(all)..sort((a, b) => b.weight.compareTo(a.weight)))
        : all;
    final known = shownCards.where((card) => _cardState(card) == ExamCardState.known).length;
    final due = shownCards.where((card) => _cardState(card) == ExamCardState.due).length;
    final pct = shownCards.isEmpty ? 0 : (known / shownCards.length * 100).round();
    final wide = MediaQuery.sizeOf(context).width >= 700;

    return Stack(children: [
      PageBody(
        maxWidth: 900,
        padding: EdgeInsets.fromLTRB(wide ? 32 : 16, 12, wide ? 32 : 16, _picks.isEmpty ? 28 : 112),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: _backPill(context, 'Cards', onTap: () => setState(() => _screen = _CardScreen.home)),
          ),
          const SizedBox(height: 14),
          Text(
            '${shownCards.length} cards · $pct% known${due > 0 ? ' · $due due' : ''}'.toUpperCase(),
            style: PPType.mono(context, size: 10.5, weight: FontWeight.w500, color: c.accent).copyWith(letterSpacing: 0.8),
          ),
          const SizedBox(height: 4),
          Text(_listTitle(_listSel), style: PPType.display(context, size: 26, weight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('Highlighted words are the ones that earn the mark.',
              style: PPType.body(context, size: 13, color: c.muted)),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              PPButton(
                'Study all ${shownCards.length}',
                kind: BtnKind.primary,
                trailingIcon: 'arrow-right',
                onPressed: shownCards.isEmpty
                    ? null
                    : () => _startSession(ExamCards.order(shownCards, _reviews), from: _listSel),
              ),
              if (_listSel.deck.isNotEmpty)
                PPButton('Delete deck', kind: BtnKind.danger, onPressed: () => _deleteDeck(_listSel.deck)),
              Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: Text('Hide answers', style: PPType.body(context, size: 13.5, weight: FontWeight.w500))),
                const SizedBox(width: 6),
                Switch(
                  value: _hideAnswers,
                  onChanged: (v) => setState(() {
                    _hideAnswers = v;
                    _shown.clear();
                  }),
                ),
              ]),
            ],
          ),
          if (chips.isNotEmpty) ...[
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (var i = 0; i < chips.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  PPChip(
                    chips[i].$2,
                    selected: _listFilter == chips[i].$1,
                    onTap: () => setState(() => _listFilter = chips[i].$1),
                  ),
                ],
              ]),
            ),
          ],
          const SizedBox(height: 14),
          _buildRows(context, shownCards),
        ],
      ),
      if (_picks.isNotEmpty)
        Positioned(
          left: 16,
          right: 16,
          bottom: 12,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: _buildPickBar(context),
            ),
          ),
        ),
    ]);
  }

  Widget _buildRows(BuildContext context, List<ExamCard> list) {
    final c = PPColors.of(context);
    if (list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Text('No cards here yet.', style: PPType.body(context, size: 14, color: c.muted)),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < list.length; i++) ...[
        if (i > 0) const SizedBox(height: 8),
        _buildCardRow(context, c, list[i]),
      ],
    ]);
  }

  Widget _buildCardRow(BuildContext context, PPColors c, ExamCard card) {
    final st = _cardState(card);
    final picked = _picks.contains(card.id);
    final open = !_hideAnswers || _shown.contains(card.id);
    final dotColor = st == ExamCardState.known
        ? c.ok
        : (st == ExamCardState.due ? c.accent : (st == ExamCardState.learning ? c.warn : c.line2));

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.paper,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: picked ? c.accent : c.line, width: picked ? 2 : 1),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle)),
                Text(
                  card.code.isEmpty ? '—' : card.code,
                  style: PPType.mono(context, size: 11, weight: FontWeight.w600, color: c.muted),
                ),
                if (card.hl) const LevelBadge('HL'),
                Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  for (var k = 0; k < 3; k++)
                    Container(
                      width: 3,
                      height: 8.0 + k * 2.0,
                      margin: const EdgeInsets.only(right: 2),
                      decoration: BoxDecoration(
                        color: k < (card.weight >= 2 ? 3 : 2) ? c.ink2 : c.line2,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  const SizedBox(width: 3),
                  Flexible(
                    child: Text(
                      card.weight >= 2 ? 'Often' : 'Sometimes',
                      style: PPType.body(context, size: 11, color: c.muted, height: 1.1),
                    ),
                  ),
                ]),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            button: true,
            label: picked ? 'Remove from deck picks' : 'Add to a deck',
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => setState(() {
                if (picked) {
                  _picks.remove(card.id);
                } else {
                  _picks.add(card.id);
                }
              }),
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: picked ? c.primary : c.paper,
                  shape: BoxShape.circle,
                  border: picked ? null : Border.all(color: c.line2),
                ),
                alignment: Alignment.center,
                child: PPIcon(picked ? 'check' : 'plus', size: 14, color: picked ? c.onPrimary : c.ink),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 6),
        Text(card.question, style: PPType.serif(context, size: 16, weight: FontWeight.w600)),
        const SizedBox(height: 8),
        if (_hideAnswers)
          GestureDetector(
            onTap: () => setState(() {
              if (open) {
                _shown.remove(card.id);
              } else {
                _shown.add(card.id);
              }
            }),
            child: FlipPanel(
              flipped: open,
              front: Container(
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(12)),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  PPIcon('flip', size: 13, color: c.accent),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text('Say it, then tap to flip',
                        style: PPType.body(context, size: 13.5, weight: FontWeight.w500, color: c.accent)),
                  ),
                ]),
              ),
              back: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(12)),
                child: Text.rich(_markedSpan(context, card.answer, size: 14.5, baseColor: c.ink2)),
              ),
            ),
          )
        else
          Text.rich(_markedSpan(context, card.answer, size: 14.5, baseColor: c.ink2)),
      ]),
    );
  }

  Widget _buildPickBar(BuildContext context) {
    final c = PPColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: c.paper,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: c.line2),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: c.dark ? 0.35 : 0.12), blurRadius: 16, offset: const Offset(0, 6)),
        ],
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          Text('${_picks.length} card${_picks.length == 1 ? '' : 's'} picked',
              style: PPType.body(context, size: 14, weight: FontWeight.w600)),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            PPButton('Save as deck', height: 40, onPressed: _promptSaveDeck),
            PPButton(
              'Study',
              kind: BtnKind.primary,
              height: 40,
              onPressed: () {
                final map = _byId;
                final pickedCards = _picks.map((id) => map[id]).whereType<ExamCard>().toList();
                _startSession(ExamCards.order(pickedCards, _reviews), from: _screen == _CardScreen.list ? _listSel : null);
              },
            ),
            IconButton(
              tooltip: 'Clear picks',
              onPressed: () => setState(() => _picks.clear()),
              icon: PPIcon('close', size: 15, color: c.ink),
            ),
          ]),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Study
  // ---------------------------------------------------------------------------

  Widget _buildStudy(BuildContext context) {
    final s = _session;
    if (s == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _screen = _CardScreen.home);
      });
      return const SizedBox.shrink();
    }
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final card = s.done ? null : _byId[s.ids[s.i]];

    return PageBody(
      maxWidth: 720,
      padding: EdgeInsets.fromLTRB(wide ? 32 : 16, 12, wide ? 32 : 16, 28),
      children: [
        if (s.done)
          _buildDone(context, s)
        else if (card != null) ...[
          _buildStudyTop(context, s),
          const SizedBox(height: 14),
          _buildStudyCard(context, card, s),
          const SizedBox(height: 14),
          _buildStudyControls(context, card, s),
        ],
      ],
    );
  }

  Widget _buildStudyTop(BuildContext context, _StudySession s) {
    final c = PPColors.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          _backPill(context, s.from != null ? _listTitle(s.from!) : 'Cards', onTap: _leaveStudy),
          _pillToggle(
            context,
            options: const [('flip', 'Flip'), ('write', 'Write it')],
            value: _studyMode,
            onChanged: (mode) {
              setState(() {
                _studyMode = mode;
                s.revealed = false;
                s.checked = false;
              });
              unawaited(_savePref('pp_ex_mode', mode));
            },
          ),
        ],
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: ThinBar(s.i / math.max(1, s.ids.length), color: c.accent)),
        const SizedBox(width: 10),
        Text('${s.i + 1} / ${s.ids.length}', style: PPType.mono(context, size: 11, color: c.muted)),
      ]),
      const SizedBox(height: 8),
      Wrap(spacing: 14, runSpacing: 4, children: [
        _sessionStat(context, '${s.ids.length - s.i}', 'left'),
        _sessionStat(context, '${s.rated['again'] ?? 0}', 'again'),
        _sessionStat(context, '${s.i}', 'done'),
      ]),
    ]);
  }

  Widget _sessionStat(BuildContext context, String n, String label) {
    final c = PPColors.of(context);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Text(n, style: PPType.body(context, size: 13, weight: FontWeight.w700)),
      const SizedBox(width: 4),
      Text(label, style: PPType.body(context, size: 12, color: c.muted)),
    ]);
  }

  Widget _buildStudyCard(BuildContext context, ExamCard card, _StudySession s) {
    final write = _studyMode == 'write' && card.write;
    final revealed = write ? s.checked : s.revealed;

    final panel = FlipPanel(
      key: ValueKey(card.id),
      flipped: revealed,
      front: _buildCardFront(context, card, s, write: write),
      back: _buildCardBack(context, card, s, write: write),
    );
    return SwipeToRate(
      key: ValueKey('swipe-${card.id}'),
      enabled: revealed,
      onRate: (r) => unawaited(_rate(card, r)),
      child: write
          ? panel
          : GestureDetector(
              onTap: _flipStudyCard,
              child: Semantics(
                button: true,
                hint: revealed ? 'Show question' : 'Show answer',
                child: panel,
              ),
            ),
    );
  }

  Widget _cardHeader(BuildContext context, ExamCard card) {
    final c = PPColors.of(context);
    ExamCardSubject? subject;
    for (final s in _subjects) {
      if (s.key == card.subjectKey) {
        subject = s;
        break;
      }
    }
    final subjName = (subject?.name ?? '').replaceAll('Business Management', 'Business');
    final tone = subjectTone(subject?.name ?? '', dark: c.dark);
    final codeTxt = '${subject?.codeLabel(card) ?? card.code}${card.hl ? ' · HL' : ''}';
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: tone, shape: BoxShape.circle)),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              '$subjName · ${subject?.catName(card.cat) ?? ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PPType.body(context, size: 12.5, weight: FontWeight.w600, color: c.ink2),
            ),
          ),
        ]),
        Text(codeTxt, style: PPType.mono(context, size: 11, color: c.muted)),
      ],
    );
  }

  Widget _cardFace(BuildContext context, {required bool back, required Widget child}) {
    final c = PPColors.of(context);
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 300),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: c.paper,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: back ? c.accent.withValues(alpha: 0.35) : c.line, width: back ? 1.5 : 1),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: c.dark ? 0.3 : 0.07), blurRadius: 14, offset: const Offset(0, 6)),
        ],
      ),
      child: child,
    );
  }

  Widget _buildCardFront(BuildContext context, ExamCard card, _StudySession s, {required bool write}) {
    final c = PPColors.of(context);
    return _cardFace(
      context,
      back: false,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _cardHeader(context, card),
        const SizedBox(height: 14),
        Text(card.question, style: PPType.serif(context, size: 22, weight: FontWeight.w600)),
        const SizedBox(height: 16),
        if (write)
          TextField(
            controller: _typedCtl,
            minLines: 3,
            maxLines: 8,
            decoration: ppInput(context, hint: 'Write your answer as you would in the exam').copyWith(
              fillColor: c.bg,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.line2)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.line2)),
            ),
            onChanged: (v) => s.typed = v,
          )
        else if (_studyMode == 'write')
          Text('This one is quicker to flip: just say it, then check.',
              style: PPType.body(context, size: 13, color: c.muted)),
        if (!write) ...[
          const SizedBox(height: 24),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            PPIcon('flip', size: 14, color: c.muted),
            const SizedBox(width: 6),
            Flexible(
              child: Text('Say the answer, then tap to flip',
                  style: PPType.body(context, size: 13, weight: FontWeight.w500, color: c.muted)),
            ),
          ]),
        ],
      ]),
    );
  }

  Widget _buildCardBack(BuildContext context, ExamCard card, _StudySession s, {required bool write}) {
    final c = PPColors.of(context);
    final hits = write && s.checked ? card.points.map((p) => ExamCards.hit(s.typed, p)).toList() : null;
    final nHit = hits == null ? 0 : hits.where((h) => h).length;

    return _cardFace(
      context,
      back: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _cardHeader(context, card),
        const SizedBox(height: 12),
        Text(
          card.question,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: PPType.body(context, size: 14, weight: FontWeight.w500, color: c.muted),
        ),
        if (write && s.typed.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(12)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('YOUR ANSWER',
                  style: PPType.mono(context, size: 10, weight: FontWeight.w600, color: c.muted).copyWith(letterSpacing: 0.8)),
              const SizedBox(height: 4),
              Text(s.typed, style: PPType.body(context, size: 15, color: c.ink2)),
            ]),
          ),
        ],
        const SizedBox(height: 12),
        Divider(height: 1, color: c.line),
        const SizedBox(height: 12),
        Text('MARKSCHEME WORDING',
            style: PPType.mono(context, size: 10, weight: FontWeight.w600, color: c.accent).copyWith(letterSpacing: 0.8)),
        const SizedBox(height: 6),
        Text.rich(_markedSpan(context, card.answer, size: 17)),
        if (card.points.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            hits != null ? '$nHit of ${card.points.length} mark points in your answer:' : 'Must include:',
            style: PPType.body(context, size: 12.5, weight: FontWeight.w500, color: c.muted),
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (var j = 0; j < card.points.length; j++)
              _pointChip(context, card.points[j], hits?[j]),
          ]),
        ],
        if (card.slip.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: c.badSoft, borderRadius: BorderRadius.circular(12)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('COMMON SLIP',
                  style: PPType.mono(context, size: 10, weight: FontWeight.w600, color: c.bad).copyWith(letterSpacing: 0.8)),
              const SizedBox(height: 4),
              Text(card.slip, style: PPType.body(context, size: 14, color: c.ink2)),
            ]),
          ),
        ],
        if (card.also.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'Also asked as: ${card.also}',
            style: PPType.body(context, size: 13, color: c.muted, fontStyle: FontStyle.italic),
          ),
        ],
      ]),
    );
  }

  Widget _pointChip(BuildContext context, ExamCardPoint p, bool? hit) {
    final c = PPColors.of(context);
    final fg = hit == null ? c.ink : (hit ? c.ok : c.bad);
    final bg = hit == null ? c.surface2 : (hit ? c.okSoft : c.badSoft);
    return Semantics(
      label: '${hit == null ? '' : (hit ? 'In your answer: ' : 'Missing: ')}${p.label}',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (hit != null) ...[
            PPIcon(hit ? 'check' : 'close', size: 11, color: fg),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(p.label, style: PPType.body(context, size: 12.5, weight: FontWeight.w500, color: fg, height: 1.2)),
          ),
        ]),
      ),
    );
  }

  Widget _buildStudyControls(BuildContext context, ExamCard card, _StudySession s) {
    final c = PPColors.of(context);
    final write = _studyMode == 'write' && card.write;
    final revealed = write ? s.checked : s.revealed;

    if (revealed) {
      final hits = write ? card.points.where((p) => ExamCards.hit(s.typed, p)).length : -1;
      final suggest = (!write || card.points.isEmpty)
          ? ''
          : (hits == card.points.length ? 'good' : (hits == 0 ? 'again' : 'hard'));
      final useGrid = MediaQuery.sizeOf(context).width < 440 && MediaQuery.textScalerOf(context).scale(1) >= 1.5;

      Widget ratingBtn((String, String) item) {
        final iv = _interval(card, item.$1);
        final sug = suggest == item.$1;
        return Semantics(
          button: true,
          label: '${item.$2}${iv.isEmpty ? '' : ', next in $iv'}${sug ? ', suggested' : ''}',
          child: PPPressable(
            child: Material(
              color: sug ? c.accent.withValues(alpha: 0.10) : c.paper,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: sug ? c.accent : c.line2, width: sug ? 2 : 1),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => unawaited(_rate(card, item.$1)),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 56),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  alignment: Alignment.center,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(item.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PPType.body(context, size: 14, weight: FontWeight.w600, height: 1.15)),
                    const SizedBox(height: 2),
                    Text(iv.isEmpty ? ' ' : iv,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PPType.mono(context, size: 10.5, color: c.muted)),
                  ]),
                ),
              ),
            ),
          ),
        );
      }

      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (useGrid) ...[
          Row(children: [
            Expanded(child: ratingBtn(_ratings[0])),
            const SizedBox(width: 8),
            Expanded(child: ratingBtn(_ratings[1])),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: ratingBtn(_ratings[2])),
            const SizedBox(width: 8),
            Expanded(child: ratingBtn(_ratings[3])),
          ]),
        ] else
          Row(children: [
            for (var i = 0; i < _ratings.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: ratingBtn(_ratings[i])),
            ],
          ]),
        const SizedBox(height: 10),
        Text('Swipe left for Again, right for Good',
            textAlign: TextAlign.center, style: PPType.body(context, size: 12.5, color: c.muted)),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            if (!write)
              TextButton(
                onPressed: _flipStudyCard,
                child: Text('Flip back', style: PPType.body(context, size: 13.5, weight: FontWeight.w500)),
              ),
            _pickInStudy(context, card),
          ],
        ),
      ]);
    }

    if (write) {
      return Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          _pickInStudy(context, card),
          PPButton(
            'Check my wording',
            kind: BtnKind.primary,
            onPressed: () {
              if (s.typed.trim().isEmpty) {
                toast(context, 'Write your answer first.');
              } else {
                HapticFeedback.selectionClick();
                setState(() => s.checked = true);
              }
            },
          ),
        ],
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PPButton('Show answer', kind: BtnKind.primary, icon: 'flip', expand: true, height: 52, onPressed: _flipStudyCard),
      const SizedBox(height: 6),
      Align(alignment: Alignment.centerRight, child: _pickInStudy(context, card)),
    ]);
  }

  Widget _pickInStudy(BuildContext context, ExamCard card) {
    final on = _picks.contains(card.id);
    return TextButton(
      onPressed: () => setState(() {
        if (on) {
          _picks.remove(card.id);
        } else {
          _picks.add(card.id);
        }
      }),
      child: Text(
        on ? '✓ Picked for a deck' : '+ Pick for a deck',
        style: PPType.body(context, size: 13, weight: FontWeight.w500),
      ),
    );
  }

  Widget _buildDone(BuildContext context, _StudySession s) {
    final c = PPColors.of(context);
    final uniqueMissed = <String>[];
    for (final id in s.missed) {
      if (!uniqueMissed.contains(id)) uniqueMissed.add(id);
    }
    final useGrid = MediaQuery.sizeOf(context).width < 440 && MediaQuery.textScalerOf(context).scale(1) >= 1.5;

    Widget statBox((String, String) item) => Container(
          constraints: const BoxConstraints(minHeight: 68),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          decoration: BoxDecoration(
            color: c.paper,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.line),
          ),
          alignment: Alignment.center,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('${s.rated[item.$1] ?? 0}', style: PPType.display(context, size: 22, weight: FontWeight.w700)),
            Text(item.$2,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PPType.body(context, size: 12, color: c.muted)),
          ]),
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _backPill(context, s.from != null ? _listTitle(s.from!) : 'Cards', onTap: _leaveStudy),
      const SizedBox(height: 16),
      const Kicker('Session complete'),
      const SizedBox(height: 4),
      Text('${s.ids.length} card${s.ids.length == 1 ? '' : 's'} done',
          style: PPType.display(context, size: 26, weight: FontWeight.w700)),
      const SizedBox(height: 14),
      if (useGrid) ...[
        Row(children: [
          Expanded(child: statBox(_ratings[0])),
          const SizedBox(width: 10),
          Expanded(child: statBox(_ratings[1])),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: statBox(_ratings[2])),
          const SizedBox(width: 10),
          Expanded(child: statBox(_ratings[3])),
        ]),
      ] else
        Row(children: [
          for (var i = 0; i < _ratings.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(child: statBox(_ratings[i])),
          ],
        ]),
      const SizedBox(height: 14),
      Text(
        'Cards you rated Again come back in a few minutes; the rest when they are due.',
        style: PPType.body(context, size: 13, color: c.muted),
      ),
      const SizedBox(height: 14),
      Wrap(spacing: 10, runSpacing: 8, children: [
        PPButton('Back to cards', kind: BtnKind.primary, onPressed: _leaveStudy),
        if (uniqueMissed.isNotEmpty)
          PPButton('Go over the ${uniqueMissed.length} again', onPressed: () {
            _typedCtl.clear();
            setState(() => _session = _StudySession(ids: uniqueMissed, from: s.from));
          }),
      ]),
    ]);
  }

  // ---------------------------------------------------------------------------
  // Shared small helpers
  // ---------------------------------------------------------------------------

  Widget _backPill(BuildContext context, String title, {required VoidCallback onTap}) {
    final c = PPColors.of(context);
    return Semantics(
      button: true,
      label: 'Back to $title',
      child: Material(
        color: c.paper,
        shape: StadiumBorder(side: BorderSide(color: c.line)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.fromLTRB(8, 6, 14, 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              PPIcon('chev-left', size: 18, color: c.ink),
              const SizedBox(width: 2),
              Flexible(
                child: Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PPType.body(context, size: 14.5, weight: FontWeight.w600, height: 1.1)),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _pillToggle(
    BuildContext context, {
    required List<(String, String)> options,
    required String value,
    required ValueChanged<String> onChanged,
  }) {
    final c = PPColors.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(99)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final item in options)
          Flexible(
            fit: FlexFit.loose,
            child: Semantics(
              button: true,
              selected: value == item.$1,
              child: GestureDetector(
                onTap: () => onChanged(item.$1),
                child: AnimatedContainer(
                  duration: PPMotion.of(context, PPMotion.short),
                  curve: PPMotion.easeOut,
                  constraints: const BoxConstraints(minHeight: 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: value == item.$1 ? c.paper : Colors.transparent,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  alignment: Alignment.center,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      item.$2,
                      maxLines: 1,
                      softWrap: false,
                      style: PPType.body(
                        context,
                        size: 12.5,
                        weight: value == item.$1 ? FontWeight.w600 : FontWeight.w500,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }

  /// `**words**` earn the mark: shown bold in the accent colour.
  TextSpan _markedSpan(BuildContext context, String text, {required double size, Color? baseColor}) {
    final c = PPColors.of(context);
    final parts = text.split('**');
    final base = PPType.body(context, size: size, color: baseColor ?? c.ink);
    final bold = PPType.body(context, size: size, weight: FontWeight.w700, color: c.accent);
    return TextSpan(
      style: base,
      children: [
        for (var i = 0; i < parts.length; i++)
          if (parts[i].isNotEmpty) TextSpan(text: parts[i], style: i.isOdd ? bold : null),
      ],
    );
  }
}
