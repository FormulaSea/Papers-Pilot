import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/ink.dart';
import '../widgets/math_text.dart';
import '../widgets/net_image.dart';
import '../widgets/rich_question.dart';
import '../widgets/subject_art.dart';

/// One question's answer in one sitting. The id makes the server count it once, however often the card is built again.
class PassState {
  String id = '';
  String? pick;
  String grade = '';
}

/// One question: paper sheet (with optional direct drawing overlay), answer options,
/// markscheme, expandable scratchpad, notes, 409 sync conflict handling, and self-marking.
class QuestionCard extends StatefulWidget {
  final Question q;

  /// What was answered in this sitting, kept by the page that shows the card, so that it is still there on the way back.
  final PassState? pass;
  final VoidCallback? onChanged;

  /// Full-screen mode: the card scrolls and keeps its actions in a bottom bar.
  final bool paged;
  final VoidCallback? onNext;
  final String nextLabel;

  /// Position in a set (1-based), shown as "Q3" in the subject's colour.
  final int? number;

  /// Optional hooks for feed-mode parent list scroll-lock & 2-finger scrolling while drawing.
  final ValueChanged<bool>? onDrawingActiveChanged;
  final ValueChanged<double>? onParentTwoFingerScroll;

  const QuestionCard({
    super.key,
    required this.q,
    this.pass,
    this.onChanged,
    this.paged = false,
    this.onNext,
    this.nextLabel = 'Next question',
    this.number,
    this.onDrawingActiveChanged,
    this.onParentTwoFingerScroll,
  });

  @override
  State<QuestionCard> createState() => _QuestionCardState();
}

class _QuestionCardState extends State<QuestionCard> {
  bool msOpen = false;
  bool spOpen = false;
  bool drawOnQuestion = false;
  bool spExpanded = false;
  bool notesOpen = false;
  bool recoveringMs = false;
  String? pick;
  bool busy = false;
  bool _markedHere = false;
  String _sessionGrade = '';
  double? _dragMarks; // the Partly slider while it is being moved
  bool _disposed = false;
  DateTime _shownAt = DateTime.now();
  String _passId = '';
  PassState _pass = PassState();

  void _startPass() {
    _pass = widget.pass ?? PassState();
    if (_pass.id.isEmpty) _pass.id = _mintPassId(widget.q.id);
    _passId = _pass.id;
    pick = _pass.pick;
    _sessionGrade = _pass.grade;
    _markedHere = _sessionGrade.isNotEmpty;
  }

  final ScrollController _listScroll = ScrollController();
  bool _lastReportedLock = false;

  static String _mintPassId(int qid) =>
      'app-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-$qid';

  InkDoc? _sp;
  @visibleForTesting
  InkDoc? get scratchpadForTest => _sp;
  final InkTools _spTools = InkTools()..tool = InkTool.pen;
  final InkTools _readOnlyTools = InkTools()..tool = InkTool.read;
  Timer? _spTimer;
  bool _spSaving = false;
  bool _spSaveQueued = false;
  String _spLabel = '';
  bool _conflictOpen = false;

  late final TextEditingController _notes = TextEditingController(text: widget.q.userNotes);
  Timer? _notesTimer;
  bool _notesDirty = false;
  int _stateSaves = 0; // saves on their way: a list read meanwhile can still hold the old note
  int _stateSaveId = 0; // the question those saves belong to
  String _serverNote = ''; // the note the server had last, as far as this card knows
  final Set<String> _replacedNotes = {}; // notes saved over here: a list asked for before the save can still bring them

  Question get q => widget.q;
  late AppState _app;
  AppState get s => _app;

  // The ink surfaces claim their own touches (eager recognizer in InkLayer), so the
  // list around them can keep scrolling. Locking the whole feed while a scratchpad was
  // open left students unable to scroll at all.
  bool get _lockFingerScroll => false;

  void _syncDrawLock() {
    final locked = _lockFingerScroll;
    if (locked != _lastReportedLock) {
      _lastReportedLock = locked;
      widget.onDrawingActiveChanged?.call(locked);
    }
  }

  void _scrollBy(double dy) {
    if (widget.paged) {
      if (!_listScroll.hasClients) return;
      final pos = _listScroll.position;
      final target = (pos.pixels - dy).clamp(pos.minScrollExtent, pos.maxScrollExtent);
      _listScroll.jumpTo(target);
    } else {
      widget.onParentTwoFingerScroll?.call(dy);
    }
  }

  @override
  void initState() {
    super.initState();
    _startPass();
    _serverNote = widget.q.userNotes;
    _spTools.addListener(_onToolsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_disposed) unawaited(_showQueuedState());
    });
    if (asBool(q.raw['has_scratchpad'])) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_disposed) unawaited(_ensureScratchpadLoaded());
      });
    }
  }

  /// A note or star saved offline is newer than the copy this list was drawn from.
  Future<void> _showQueuedState() async {
    final target = widget.q;
    bool saving() => _stateSaves > 0 && _stateSaveId == target.id; // newer text than the waiting one is on its way
    if (saving()) return;
    final body = await _app.queuedBody('qstate:${target.id}');
    if (saving()) return;
    if (body == null || !mounted || _notesDirty || !identical(target, widget.q)) return;
    final note = asStr(body['user_notes']);
    setState(() {
      target.userNotes = note;
      target.bookmarked = asBool(body['is_bookmarked']);
      if (_notes.text != note) _notes.text = note;
    });
  }

  void _onToolsChanged() {
    if (_disposed || !mounted) return;
    _syncDrawLock();
    setState(() {});
  }

  @override
  void didUpdateWidget(covariant QuestionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.q.id == widget.q.id && !identical(oldWidget.pass, widget.pass)) {
      // The list was read again: a new sitting
      _startPass();
      _dragMarks = null;
      msOpen = false;
      _shownAt = DateTime.now();
    }
    if (oldWidget.q.id != widget.q.id) {
      _startPass();
      _dragMarks = null;
      msOpen = false;
      _shownAt = DateTime.now();
      _notes.text = widget.q.userNotes;
      _notesDirty = false;
      _serverNote = widget.q.userNotes;
      _replacedNotes.clear();
      _starredAt = null;
      unawaited(_showQueuedState());
    } else if (!identical(oldWidget.q, widget.q)) {
      // A list asked for before the star was saved still has the old one
      if (_starredAt != null && DateTime.now().difference(_starredAt!) < const Duration(seconds: 30)) {
        widget.q.bookmarked = oldWidget.q.bookmarked;
      }
      // The list was read again. Text still being typed goes with the new copy; otherwise the field shows its note.
      if (_notesDirty || _stateSaves > 0) {
        widget.q.userNotes = _notes.text;
      } else if (_replacedNotes.contains(widget.q.userNotes)) {
        widget.q.userNotes = _notes.text; // this list was read before the last save
      } else {
        if (widget.q.userNotes == _serverNote) _replacedNotes.clear(); // the list has caught up
        _serverNote = widget.q.userNotes;
        if (_notes.text != widget.q.userNotes) _notes.text = widget.q.userNotes;
      }
      unawaited(_showQueuedState());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = Provider.of<AppState>(context, listen: false);
  }

  @override
  void dispose() {
    _disposed = true;
    final doc = _sp;
    final hasPendingSp = (_spTimer?.isActive ?? false) || (doc != null && doc.dirty);
    _spTimer?.cancel();
    if (hasPendingSp && doc != null && doc.dirty) {
      if (_spSaving) {
        // An in-flight PUT is already running; let its completion chain flush the final state
        // with the updated base_updated_at instead of firing a racing duplicate PUT!
        _spSaveQueued = true;
      } else {
        final body = doc.payload()..['clear_all'] = doc.sendClearAll;
        final qId = q.id;
        final stableK = q.stableKey;
        final appRef = s;
        unawaited(
          appRef.api.put('/api/bank/question/$qId/scratchpad', body).then((r) {
            final res = asMap(r);
            final upd = asStr(res['updated_at'], doc.baseUpdatedAt);
            unawaited(appRef.store.writeJson('sp2:$stableK', {'objects': body['objects'], 'updated_at': upd}));
            unawaited(appRef.removeOutboxKey('sp2:$stableK'));
          }).catchError((err) async {
            if (err is ApiException && err.status != 409 && (err.isDefinitiveRejection || err.isPageFull)) return;
            await appRef.queueOfflineWrite(
              method: 'PUT',
              path: '/api/bank/question/$qId/scratchpad',
              body: body,
              dedupeKey: 'sp2:$stableK',
            );
          }),
        );
      }
    }
    if ((_notesTimer?.isActive ?? false) || _notesDirty) {
      _notesTimer?.cancel();
      final notePayload = {'is_bookmarked': q.bookmarked, 'user_notes': q.userNotes};
      unawaited(
        s.api.post('/api/bank/question/${q.id}/user-state', notePayload).then<dynamic>((_) => s.removeOutboxKey('qstate:${q.id}')).catchError((_) async {
          await s.queueOfflineWrite(
            method: 'POST',
            path: '/api/bank/question/${q.id}/user-state',
            body: notePayload,
            dedupeKey: 'qstate:${q.id}',
          );
          return null;
        }),
      );
    }
    if (_lastReportedLock) {
      _lastReportedLock = false;
      widget.onDrawingActiveChanged?.call(false);
    }
    _listScroll.dispose();
    _notes.dispose();
    _sp?.dispose();
    _spTools.removeListener(_onToolsChanged);
    _spTools.dispose();
    _readOnlyTools.dispose();
    super.dispose();
  }

  int get _duration => DateTime.now().difference(_shownAt).inSeconds.clamp(1, 7200).toInt();

  Future<bool> _attempt(Map<String, dynamic> body, {String? newStatus}) async {
    final prev = q.status;
    final isUpdateLatest = body['update_latest'] == true;
    // Snapshot of what the optimistic local writes below overwrite, so a definitive rejection can undo them.
    final prevVault = <String, dynamic>{
      'mastery_status': prev,
      'error_tags': List<String>.from(q.errorTags),
      'attempts_count': q.attempts,
      'wrong_count': q.wrongCount,
    };
    String? localAttemptAt;
    var touchedVault = false;
    if (newStatus != null) setState(() => q.status = newStatus);
    final effectiveStatus = newStatus ?? q.status;
    if (effectiveStatus.isNotEmpty) {
      touchedVault = true;
      await s.store.updateOfflineQuestion(q.id, {
        'mastery_status': effectiveStatus,
        'error_tags': q.errorTags,
        if (!isUpdateLatest) 'attempts_count': q.attempts + 1,
        if (!isUpdateLatest && (effectiveStatus == 'wrong' || effectiveStatus == 'partial')) 'wrong_count': q.wrongCount + 1,
      });
      if (!isUpdateLatest) {
        localAttemptAt = await s.store.recordLocalAttempt(
          qid: q.id,
          subject: q.subject,
          topic: q.topic,
          status: effectiveStatus,
          paper: q.paper,
          marksAwarded: asInt(body['marks_earned']),
          maxMarks: q.marks,
        );
      }
    }
    final idemKey = Api.newIdempotencyKey();
    // A change to an attempt that is still waiting on this device goes behind it, not ahead of it.
    if (isUpdateLatest && await s.queuedBody('attempt:${q.id}:$_passId') != null) {
      await s.queueOfflineWrite(
        method: 'POST',
        path: '/api/bank/question/${q.id}/attempt',
        body: body,
        dedupeKey: 'attempt:${q.id}:$_passId',
        idempotencyKey: idemKey,
      );
      unawaited(s.drainOutbox());
      widget.onChanged?.call();
      if (mounted) setState(() {});
      return true;
    }
    try {
      final r = asMap(await s.write(() => s.api.post('/api/bank/question/${q.id}/attempt', body, const Duration(seconds: 75), idemKey)));
      if (r['question'] != null) {
        final merged = asMap(r['question']);
        q.raw.addAll(merged);
        unawaited(s.store.updateOfflineQuestion(q.id, merged));
      }
      widget.onChanged?.call();
      if (mounted) setState(() {});
      return true;
    } on ApiException catch (e) {
      if (e.shouldQueue) {
        await s.queueOfflineWrite(
          method: 'POST',
          path: '/api/bank/question/${q.id}/attempt',
          body: body,
          dedupeKey: 'attempt:${q.id}:$_passId',
          idempotencyKey: idemKey,
        );
        widget.onChanged?.call();
        if (mounted) {
          setState(() {});
          toast(context, 'Saved offline. Will sync automatically.');
        }
        return true;
      }
      if (e.isDefinitiveRejection && touchedVault) {
        // Server refused the attempt for good: do not keep it in local analytics / the offline vault.
        unawaited(s.store.rollbackLocalAttempt(
          qid: q.id,
          attemptAt: localAttemptAt,
          previousVaultFields: prevVault,
        ));
      }
      if (mounted) {
        setState(() => q.status = prev);
        toast(context, e.message);
      }
      return false;
    }
  }

  Future<void> _pickMcq(String letter) async {
    if (busy || _markedHere || pick != null) return;
    final pass = _pass;
    setState(() {
      pick = letter;
      busy = true;
    });
    try {
      var official = q.mcqAnswer;
      if (!RegExp(r'^[ABCD]$').hasMatch(official)) {
        await _recoverMarkscheme(silent: true);
        official = q.mcqAnswer;
      }
      if (!RegExp(r'^[ABCD]$').hasMatch(official)) {
        if (mounted) {
          setState(() => msOpen = true);
          toast(context, 'No official answer stored yet. Check the markscheme.');
        }
        return;
      }
      final ok = letter == official;
      final nextSt = ok ? 'correct' : 'wrong';
      final saved = await _attempt({
        'status': nextSt,
        'marks_earned': ok ? q.marks : 0,
        'duration_sec': _duration,
        'notes': 'MCQ:$letter',
        'pass_id': _passId,
      }, newStatus: nextSt);
      if (saved) {
        // also when the student went on before the answer was saved
        pass
          ..pick = letter
          ..grade = nextSt;
      }
      if (saved && mounted) {
        setState(() {
          _markedHere = true;
          _sessionGrade = nextSt;
        });
        toast(context, ok ? 'Correct!' : 'Recorded. Official answer: $official');
      } else if (mounted) {
        setState(() => pick = null);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _mark(String status) async {
    if (busy) return;
    if (_markedHere) {
      if (_sessionGrade == status) return;
      if ((_sessionGrade == 'wrong' || _sessionGrade == 'partial') && status == 'correct') {
        toast(context, 'Already marked in this pass. Retry next time to mark Full marks.');
        return;
      }
      if (_sessionGrade == 'correct') return;
    }
    final isFreshPass = !_markedHere;
    final pass = _pass;
    if (isFreshPass) q.partMarks = null;
    final earned = status == 'correct' ? q.marks : status == 'partial' ? _partly : 0;
    final tag = _markedHere && q.errorTags.isNotEmpty ? q.errorTags.first : '';
    setState(() => busy = true);
    try {
      final saved = await _attempt({
        'status': status,
        'error_tag': status == 'correct' ? '' : tag,
        'marks_earned': earned,
        'duration_sec': _duration,
        'pass_id': _passId,
        'update_latest': !isFreshPass,
      }, newStatus: status);
      if (saved) pass.grade = status;
      if (saved && mounted) {
        if (status == 'partial') q.partMarks = earned;
        setState(() {
          _markedHere = true;
          _sessionGrade = status;
        });
        if (isFreshPass) toast(context, 'Saved (${_statusLabel(status)})');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Marks a Partly is worth: the student's own number, else half.
  int get _partly => _markedHere && q.partMarks != null ? q.partMarks! : (q.marks / 2).ceil();

  /// Sends the same pass again with the marks chosen on the slider.
  Future<void> _setPartMarks(int v) async {
    if (busy || v == _partly) {
      setState(() => _dragMarks = null);
      return;
    }
    final target = q;
    final before = target.partMarks;
    target.partMarks = v;
    setState(() {
      busy = true;
      _dragMarks = null;
    });
    try {
      final saved = await _attempt({
        'status': 'partial',
        'error_tag': target.errorTags.isEmpty ? '' : target.errorTags.first,
        'marks_earned': v,
        'duration_sec': 0,
        'pass_id': _passId,
        'update_latest': true,
      });
      if (!saved) target.partMarks = before;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _setTag(String tag) async {
    final target = q;
    final before = List<String>.from(q.errorTags);
    final next = q.errorTags.contains(tag) ? <String>[] : [tag];
    setState(() => q.errorTags = next);
    final saved = await _attempt({
      'status': q.status,
      'error_tag': next.isEmpty ? '' : tag,
      if (next.isEmpty) 'clear_error_tag': true, // without it the server keeps the tag it has
      'marks_earned': q.status == 'partial' ? _partly : 0,
      'duration_sec': 0,
      'pass_id': _passId,
      'update_latest': true,
    });
    if (saved) return;
    target.errorTags = before;
    unawaited(s.store.updateOfflineQuestion(target.id, {'error_tags': before}));
    if (mounted) setState(() {});
  }

  DateTime? _starredAt;

  Future<void> _saveState() async {
    _notesTimer?.cancel();
    _notesDirty = false;
    final payload = {'is_bookmarked': q.bookmarked, 'user_notes': q.userNotes};
    unawaited(s.store.updateOfflineQuestion(q.id, payload));
    _stateSaves++;
    final id = _stateSaveId = q.id;
    final note = q.userNotes;
    try {
      await s.write(() => s.api.post('/api/bank/question/$id/user-state', payload));
      if (id == q.id && note != _serverNote) {
        _replacedNotes
          ..add(_serverNote)
          ..remove(note);
        _serverNote = note;
      }
      if (_stateSaves == 1) unawaited(s.removeOutboxKey('qstate:$id')); // an older one that waited is out of date now
    } on ApiException catch (e) {
      if (e.shouldQueue) {
        await s.queueOfflineWrite(
          method: 'POST',
          path: '/api/bank/question/$id/user-state',
          body: payload,
          dedupeKey: 'qstate:$id',
        );
      } else if (mounted) {
        toast(context, e.message);
      }
    } finally {
      _stateSaves--;
    }
  }

  Future<void> _recoverMarkscheme({bool silent = false}) async {
    if (recoveringMs) return;
    setState(() => recoveringMs = true);
    try {
      final r = asMap(await s.api.post('/api/bank/question/${q.id}/recover-markscheme'));
      if (r['question'] != null) {
        q.raw.addAll(asMap(r['question']));
      } else {
        if (r['answer_text'] != null) q.raw['answer_text'] = r['answer_text'];
        if (r['markscheme_urls'] != null) q.raw['markscheme_urls'] = r['markscheme_urls'];
        if (r['mcq_answer'] != null) q.raw['mcq_answer'] = r['mcq_answer'];
      }
      if (!silent && mounted) toast(context, 'Checked server for markscheme');
    } on ApiException catch (e) {
      if (!silent && mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => recoveringMs = false);
    }
  }

  Future<void> _ensureScratchpadLoaded() async {
    if (_sp != null) return;
    final doc = InkDoc();
    _sp = doc;
    doc.addListener(_onSpChange);
    final cacheKey = 'sp2:${q.stableKey}';
    var loadedVersion = 0;
    // 1. Pre-hydrate local cache immediately so baseUpdatedAt is available even if user draws before GET finishes!
    // Strokes still waiting to be sent are newer than that cache and come first.
    try {
      final queued = await s.queuedBody(cacheKey);
      if (queued != null && !_disposed && !doc.dirty && doc.version == 0) {
        doc.restoreQueued(queued);
        loadedVersion = doc.version;
        if (mounted) setState(() {});
        await s.drainOutbox();
        if (_disposed || await s.queuedBody(cacheKey) != null) return; // still offline: keep what this device has
      }
    } catch (_) {}
    try {
      final cached = await s.store.readJson(cacheKey);
      if (cached is Map && !_disposed && !doc.dirty && doc.version == 0) {
        final cm = asMap(cached);
        doc.replaceFromCloud(
          asList(cm['objects']).map((e) => Map<String, dynamic>.from(asMap(e))).toList(),
          asStr(cm['updated_at']),
        );
        loadedVersion = doc.version;
        if (mounted) setState(() {});
      }
    } catch (_) {}
    // 2. Fetch authoritative server version
    try {
      final r = asMap(await s.api.get('/api/bank/question/${q.id}/scratchpad'));
      if (_disposed) return;
      final cloudObjs = asList(r['objects']).map((e) => Map<String, dynamic>.from(asMap(e))).toList();
      final cloudUpd = asStr(r['updated_at']);
      if (doc.dirty || doc.version != loadedVersion) {
        // User already started drawing while GET was in flight: preserve local edits & union cloud-only IDs!
        doc.adoptServerExtras(cloudObjs);
        if (doc.baseUpdatedAt.isEmpty) doc.baseUpdatedAt = cloudUpd;
      } else {
        doc.replaceFromCloud(cloudObjs, cloudUpd);
      }
      unawaited(s.store.writeJson(cacheKey, r));
      if (mounted) setState(() {});
    } catch (_) {
      // Offline: already hydrated from local cache above
    }
  }

  Future<void> _toggleDrawing() async {
    final next = !spOpen && !drawOnQuestion;
    setState(() {
      if (next) {
        // Default to drawing directly on the visible question sheet so the student
        // can write immediately without having to scroll past a tall question first!
        drawOnQuestion = true;
        spOpen = false;
        if (_spTools.tool == InkTool.read) _spTools.setTool(InkTool.pen);
      } else {
        drawOnQuestion = false;
        spOpen = false;
      }
    });
    if (next) await _ensureScratchpadLoaded();
    _syncDrawLock();
  }

  void _scrollToScratchpad() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_listScroll.hasClients) return;
      _listScroll.animateTo(
        _listScroll.position.maxScrollExtent,
        duration: PPMotion.of(context, PPMotion.medium),
        curve: PPMotion.easeOut,
      );
    });
  }

  void _onSpChange() {
    if (_disposed || !(_sp?.dirty ?? false)) return;
    _spTimer?.cancel();
    if (mounted && _spLabel != 'Saving…') setState(() => _spLabel = 'Saving…');
    _spTimer = Timer(const Duration(milliseconds: 1400), _saveSp);
  }

  Future<void> _saveSp({bool forceOverwrite = false}) async {
    final doc = _sp;
    if (doc == null) return;
    if (_spSaving) {
      _spSaveQueued = true;
      return;
    }
    // Never flush a half-drawn stroke while the stylus/finger is still on the glass
    if (doc.activeStroke && !_disposed) {
      _spTimer?.cancel();
      _spTimer = Timer(const Duration(milliseconds: 500), () => _saveSp(forceOverwrite: forceOverwrite));
      return;
    }
    _spSaving = true;
    _spSaveQueued = false;
    final sentVersion = doc.version;
    final sentDeletedIds = Set<String>.from(doc.deletedIds);
    final body = doc.payload()..['clear_all'] = doc.sendClearAll;
    if (forceOverwrite) {
      body['force_resolution'] = 'local';
      body['force_overwrite'] = true;
    }
    final qId = q.id;
    final stableK = q.stableKey;
    final appRef = s;
    var hadConflict = false;
    var kept = <String, dynamic>{};
    Map<String, dynamic>? pendingConflictBody;
    try {
      final r = asMap(await appRef.api.put('/api/bank/question/$qId/scratchpad', body));
      kept = r;
      final serverUpd = asStr(r['updated_at'], doc.baseUpdatedAt);
      doc.baseUpdatedAt = serverUpd;
      unawaited(appRef.store.writeJson('sp2:$stableK', {'objects': doc.objects, 'updated_at': doc.baseUpdatedAt}));
      if (_disposed) {
        doc.deletedIds.removeAll(sentDeletedIds);
        if (doc.version == sentVersion) {
          doc.dirty = false; // nothing was drawn since
          unawaited(appRef.removeOutboxKey('sp2:$stableK'));
        }
      } else if (doc.version == sentVersion) {
        if (asBool(r['merged']) && r['objects'] is List) {
          doc.replaceFromCloud(
            asList(r['objects']).map((e) => Map<String, dynamic>.from(asMap(e))).toList(),
            serverUpd,
          );
        } else {
          doc.deletedIds.clear();
          doc.clearRequested = false;
          doc.dirty = false;
        }
        unawaited(appRef.removeOutboxKey('sp2:$stableK'));
        if (mounted) setState(() => _spLabel = asBool(r['merged']) ? 'Merged & saved' : 'Saved');
      } else {
        // Newer local edit arrived while PUT was in flight: advance baseUpdatedAt and flush next sequentially!
        doc.deletedIds.removeAll(sentDeletedIds);
        if (asBool(r['merged']) && r['objects'] is List) {
          doc.adoptServerExtras(asList(r['objects']).map((e) => Map<String, dynamic>.from(asMap(e))).toList());
        }
        doc.dirty = true;
        _spSaveQueued = true;
      }
    } on ApiException catch (e) {
      if (_disposed) {
        // A 409 too: the sheet is closed, nobody can answer a question any more, and the queue merges.
        // With what was drawn since, so nothing is left to send after it.
        _spSaveQueued = false;
        if (e.shouldQueue || e.status == 409) {
          unawaited(appRef.queueOfflineWrite(
            method: 'PUT',
            path: '/api/bank/question/$qId/scratchpad',
            body: doc.payload()..['clear_all'] = doc.sendClearAll,
            dedupeKey: 'sp2:$stableK',
          ));
        }
      } else if (e.status == 409 && e.body != null && asBool(e.body!['conflict'])) {
        hadConflict = true;
        pendingConflictBody = e.body!;
      } else if (e.shouldQueue) {
        await appRef.queueOfflineWrite(
          method: 'PUT',
          path: '/api/bank/question/$qId/scratchpad',
          body: body,
          dedupeKey: 'sp2:$stableK',
        );
        if (mounted) setState(() => _spLabel = 'Saved offline');
      } else if (mounted) {
        setState(() => _spLabel = e.isPageFull ? 'Page full' : 'Not saved');
        if (e.isPageFull) toast(context, kPageFullMessage);
      }
    } finally {
      _spSaving = false;
    }
    if (pendingConflictBody != null) {
      // Run conflict modal AFTER releasing `_spSaving` so choosing "Keep my device version"
      // or "Merge both" can immediately execute `_saveSp(forceOverwrite: true)` without deadlocking!
      await _handleConflict(pendingConflictBody);
      return;
    }
    if (!hadConflict && _spSaveQueued && doc.dirty) {
      _spSaveQueued = false;
      if (_disposed) {
        // Flush final post-dispose snapshot once with the fresh baseUpdatedAt
        final finalBody = doc.payloadAfter(kept)..['clear_all'] = doc.sendClearAll;
        unawaited(
          appRef.api.put('/api/bank/question/$qId/scratchpad', finalBody).then((r) {
            final res = asMap(r);
            final upd = asStr(res['updated_at'], doc.baseUpdatedAt);
            unawaited(appRef.store.writeJson('sp2:$stableK', {'objects': finalBody['objects'], 'updated_at': upd}));
            unawaited(appRef.removeOutboxKey('sp2:$stableK'));
          }).catchError((err) async {
            if (err is ApiException && err.status != 409 && (err.isDefinitiveRejection || err.isPageFull)) return;
            await appRef.queueOfflineWrite(
              method: 'PUT',
              path: '/api/bank/question/$qId/scratchpad',
              body: finalBody,
              dedupeKey: 'sp2:$stableK',
            );
          }),
        );
      } else {
        _spTimer?.cancel();
        _spTimer = Timer(const Duration(milliseconds: 350), _saveSp);
      }
    }
  }

  Future<void> _handleConflict(Map<String, dynamic> conflictBody) async {
    if (_conflictOpen || !mounted || _sp == null) return;
    _conflictOpen = true;
    final cloud = asMap(conflictBody['cloud']);
    final cloudObjs = asList(cloud['objects']).map((e) => Map<String, dynamic>.from(asMap(e))).toList();
    final cloudUpdated = asStr(cloud['updated_at']);
    final mergedCount = asInt(conflictBody['merged_count']);

    try {
      final choice = await PPSheet.show<String>(
        context,
        showDragHandle: true,
        builder: (ctx) {
          final c = PPColors.of(ctx);
          return SafeArea(
            child: SingleChildScrollView(
              child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Scratchpad changed on another device', style: PPType.display(ctx, size: 20, weight: FontWeight.w600)),
                const SizedBox(height: 6),
                Text(
                  'Cloud has ${cloudObjs.length} strokes and this device has ${_sp!.objects.length}. Choose how to sync:',
                  style: PPType.body(ctx, size: 14, color: c.muted),
                ),
                const SizedBox(height: 16),
                PPButton(
                  'Merge both${mergedCount > 0 ? ' ($mergedCount strokes)' : ''}',
                  kind: BtnKind.primary,
                  expand: true,
                  height: 46,
                  onPressed: () => Navigator.pop(ctx, 'merge'),
                ),
                const SizedBox(height: 8),
                PPButton('Keep cloud version', expand: true, height: 46, onPressed: () => Navigator.pop(ctx, 'cloud')),
                const SizedBox(height: 8),
                PPButton('Keep my device version', kind: BtnKind.outline, expand: true, height: 46, onPressed: () => Navigator.pop(ctx, 'local')),
              ]),
            ),
            ),
          );
        },
      );
      if (!mounted || _sp == null || choice == null) return;
      if (choice == 'cloud') {
        _sp!.replaceFromCloud(cloudObjs, cloudUpdated);
        unawaited(s.store.writeJson('sp2:${q.stableKey}', {'objects': cloudObjs, 'updated_at': cloudUpdated}));
        unawaited(s.removeOutboxKey('sp2:${q.stableKey}'));
        setState(() => _spLabel = 'Synced cloud');
      } else if (choice == 'local') {
        _sp!.baseUpdatedAt = cloudUpdated;
        await _saveSp(forceOverwrite: true);
      } else if (choice == 'merge') {
        final byId = <String, Map<String, dynamic>>{};
        for (final o in cloudObjs) {
          byId['${o['id']}'] = o;
        }
        for (final o in _sp!.objects) {
          byId['${o['id']}'] = o;
        }
        for (final del in _sp!.deletedIds) {
          byId.remove(del);
        }
        _sp!.objects = byId.values.toList();
        _sp!.baseUpdatedAt = cloudUpdated;
        _sp!.dirty = true;
        _sp!.version++;
        setState(() {});
        await _saveSp(forceOverwrite: true);
      }
    } finally {
      _conflictOpen = false;
    }
  }

  void _openMore(AppState app) {
    PPSheet.show<void>(
      context,
      isScrollControlled: false,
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
          child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SheetHandle(),
            row('pack', inPack ? 'Remove from pack' : 'Add to pack', '${app.packItems.length} in pack', () => app.togglePack(q)),
            row('star', q.bookmarked ? 'Unsave question' : 'Save question', '', () {
              if (!mounted) return;
              setState(() => q.bookmarked = !q.bookmarked);
              _starredAt = DateTime.now();
              _saveState();
            }),
            row('pen', drawOnQuestion ? 'Stop drawing on question' : 'Draw directly on question', '', () async {
              if (!mounted) return;
              setState(() {
                drawOnQuestion = !drawOnQuestion;
                if (drawOnQuestion && _spTools.tool == InkTool.read) _spTools.setTool(InkTool.pen);
              });
              _syncDrawLock();
              if (drawOnQuestion) await _ensureScratchpadLoaded();
            }),
            row('note', q.userNotes.isNotEmpty ? 'Edit your note' : 'Add a note', '', () {
              if (mounted) setState(() => notesOpen = true);
            }),
            const SizedBox(height: 10),
          ])),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final app = context.read<AppState>();
    final content = _content(context, c, app);
    final anyDrawing = spOpen || drawOnQuestion;

    if (!widget.paged) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ...content,
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: PPButton(
              msOpen ? 'Hide markscheme' : 'Markscheme',
              icon: 'eye',
              kind: msOpen ? BtnKind.outline : BtnKind.primary,
              expand: true,
              height: 46,
              onPressed: () => setState(() => msOpen = !msOpen),
            ),
          ),
          const SizedBox(width: 8),
          PPIconButton('pen', tooltip: 'Draw & Scratchpad', size: 46, active: anyDrawing, onPressed: _toggleDrawing),
          const SizedBox(width: 8),
          PPIconButton('more', tooltip: 'More', size: 46, onPressed: () => _openMore(app)),
        ]),
      ]);
    }
    final wide = MediaQuery.of(context).size.width >= 700;
    return Column(children: [
      Expanded(
        child: ListView(
          controller: _listScroll,
          padding: EdgeInsets.fromLTRB(wide ? 40 : 6, 8, wide ? 40 : 6, 20),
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
      AnimatedSwitcher(
        duration: PPMotion.of(context, PPMotion.short),
        switchInCurve: PPMotion.easeOut,
        switchOutCurve: PPMotion.easeOut,
        transitionBuilder: (child, anim) => SizeTransition(sizeFactor: anim, alignment: Alignment.topCenter, child: FadeTransition(opacity: anim, child: child)),
        child: anyDrawing
            ? Container(
                key: const ValueKey('draw-dock'),
                decoration: BoxDecoration(color: c.paper, border: Border(top: BorderSide(color: c.line))),
                padding: EdgeInsets.fromLTRB(wide ? 40 : 10, 6, wide ? 40 : 10, 8),
                child: SafeArea(
                  top: false,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: _dockedToolbar(context, c),
                    ),
                  ),
                ),
              )
            : Container(
                key: const ValueKey('action-dock'),
                decoration: BoxDecoration(color: c.bg, border: Border(top: BorderSide(color: c.line))),
                padding: EdgeInsets.fromLTRB(wide ? 40 : 16, 10, wide ? 40 : 16, 10),
                child: SafeArea(
                  top: false,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: Row(children: [
                        Expanded(
                          child: _markedHere && widget.onNext != null
                              ? PPButton(widget.nextLabel, kind: BtnKind.primary, trailingIcon: 'arrow-right', expand: true, height: 40, onPressed: widget.onNext)
                              : PPButton(
                                  msOpen ? 'Hide markscheme' : 'Markscheme',
                                  icon: 'eye',
                                  kind: msOpen ? BtnKind.outline : BtnKind.primary,
                                  expand: true,
                                  height: 40,
                                  onPressed: () => setState(() => msOpen = !msOpen),
                                ),
                        ),
                        const SizedBox(width: 8),
                        PPIconButton('pen', tooltip: 'Draw & Scratchpad', size: 40, active: anyDrawing, onPressed: _toggleDrawing),
                        const SizedBox(width: 8),
                        PPIconButton('more', tooltip: 'More actions', size: 40, onPressed: () => _openMore(app)),
                      ]),
                    ),
                  ),
                ),
              ),
      ),
    ]);
  }

  List<Widget> _content(BuildContext context, PPColors c, AppState app) {
    final serif = PPType.serif(context, size: 18);
    final level = otherLevel(app.user?.subjects ?? const <SubjectPref>[], q.subject, q.level);
    final metaParts = [q.sourceLine, level].where((x) => x.isNotEmpty).join(' · ');
    final showMarking = !q.isMcq && (msOpen || _markedHere);
    final anyDrawing = spOpen || drawOnQuestion;

    final wide = MediaQuery.of(context).size.width >= 700;
    final hasOnlyImages = q.text.isEmpty && q.questionImages.isNotEmpty;
    final questionSheet = Container(
      padding: hasOnlyImages
          ? const EdgeInsets.symmetric(vertical: 6)
          : EdgeInsets.fromLTRB(wide ? 20 : 12, 14, wide ? 20 : 12, 14),
      decoration: BoxDecoration(
        color: hasOnlyImages ? Colors.white : c.paper,
        borderRadius: BorderRadius.circular(wide ? 18 : 12),
        border: Border.all(color: drawOnQuestion ? c.accent : c.line, width: drawOnQuestion ? 1.6 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (q.hasRich) RichQuestionBody(q),
        if (!q.hasRich && q.text.isNotEmpty) MathText(q.text, style: serif),
        if (!q.hasRich)
        for (final u in q.questionImages) ...[
          if (q.text.isNotEmpty) const SizedBox(height: 8),
          NetImage(u, allowZoom: !drawOnQuestion, bleed: true, smartTrim: true),
        ],
      ]),
    );

    final tone = subjectTone(q.subject, dark: c.dark);
    final diff = q.difficulty.toLowerCase();
    final dots = diff == 'easy' ? 1 : (diff == 'medium' ? 2 : (diff == 'hard' ? 3 : 0));
    final paperLabel = q.paper.isEmpty ? '' : (q.paper.toLowerCase().startsWith('paper') ? q.paper : 'Paper ${q.paper}');
    return [
      Padding(
        padding: EdgeInsets.symmetric(horizontal: wide ? 0 : 6),
        child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(color: tone, borderRadius: BorderRadius.circular(7)),
            child: Text(widget.number != null ? 'Q${widget.number}' : shortSubject(q.subject).split(' ').first,
                style: PPType.body(context, size: 12, weight: FontWeight.w700, color: c.dark ? c.bg : Colors.white, height: 1.1)),
          ),
          if (paperLabel.isNotEmpty) Text(paperLabel, style: PPType.body(context, size: 13, weight: FontWeight.w600, height: 1.2)),
          if (q.origin.isNotEmpty) OriginChip(q),
          if (level.isNotEmpty) LevelBadge(level),
          if (dots > 0)
            Semantics(
              label: '${capitalize(diff)} difficulty',
              excludeSemantics: true,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (var i = 0; i < 3; i++)
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(right: 2),
                    decoration: BoxDecoration(shape: BoxShape.circle, color: i < dots ? difficultyColor(context, diff) : c.line2),
                  ),
                const SizedBox(width: 3),
                Text(capitalize(diff), style: PPType.body(context, size: 12, weight: FontWeight.w600, color: difficultyColor(context, diff), height: 1.2)),
              ]),
            ),
          if (q.marks > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(999)),
              child: Text('${q.marks} mark${q.marks == 1 ? '' : 's'}${q.marksVerified ? '' : '?'}',
                  style: PPType.body(context, size: 12, weight: FontWeight.w600, height: 1.2)),
            ),
        ]),
      ),
      if (metaParts.isNotEmpty) ...[
        const SizedBox(height: 6),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: wide ? 0 : 6),
          child: Text(metaParts, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.mono(context, size: 10.5, color: c.muted)),
        ),
      ],
      if (!widget.paged) ...[
        const SizedBox(height: 4),
        Row(children: [
          Expanded(child: Text(q.topicName, style: PPType.body(context, size: 13, color: c.muted, height: 1.3))),
          if (_markedHere && _sessionGrade.isNotEmpty)
            Text(_statusLabel(_sessionGrade), style: PPType.body(context, size: 13, weight: FontWeight.w600, color: _statusColor(c, _sessionGrade), height: 1.3)),
        ]),
      ],
      const SizedBox(height: 12),
      // Question paper sheet with direct drawing overlay (`surface: 'q'`) when active or when q-strokes exist.
      if (_sp != null && (drawOnQuestion || _sp!.objects.any((o) => o['surface'] == 'q')))
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: InkLayer(
            doc: _sp!,
            tools: drawOnQuestion ? _spTools : _readOnlyTools,
            surface: 'q',
            nightInvert: c.dark && !hasOnlyImages,
            textScaleBase: 760,
            onTwoFingerScroll: _scrollBy,
            child: questionSheet,
          ),
        )
      else
        questionSheet,
      if (anyDrawing && (!widget.paged || spOpen)) ...[
        const SizedBox(height: 12),
        _drawingPanel(context, c, showToolbar: !widget.paged),
      ],
      if (q.isMcq) ...[
        const SizedBox(height: 12),
        _mcqOptions(context, c),
      ],
      if (msOpen) ...[
        const SizedBox(height: 12),
        // The markscheme as a ruled slip, as on the website.
        Container(
          decoration: BoxDecoration(
            color: c.dark ? c.surface2 : const Color(0xFFFBF4E6),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: c.dark ? c.line : const Color(0xFFEFDDBB)),
          ),
          clipBehavior: Clip.antiAlias,
          child: CustomPaint(
            painter: _RuledPainter(c.dark ? c.line : const Color(0x2EB97828)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  PPIcon('pen', size: 13, color: c.accent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text('MARKSCHEME${q.marks > 0 ? ' · ${q.marks} MARK${q.marks == 1 ? '' : 'S'}' : ''}',
                        style: PPType.mono(context, size: 10.5, weight: FontWeight.w600, color: c.accent).copyWith(letterSpacing: .8)),
                  ),
                  TextButton(
                    onPressed: () => setState(() => msOpen = false),
                    style: TextButton.styleFrom(minimumSize: const Size(44, 36), foregroundColor: c.ink, padding: const EdgeInsets.symmetric(horizontal: 6)),
                    child: Text('Hide', style: PPType.body(context, size: 13, weight: FontWeight.w500).copyWith(decoration: TextDecoration.underline)),
                  ),
                ]),
                const SizedBox(height: 2),
                if (q.hasRich) RichMarkscheme(q),
                if (!q.hasRich && q.isMcq && q.mcqAnswer.isNotEmpty)
                  Text('Official answer: ${q.mcqAnswer}', style: PPType.serif(context, size: 16).copyWith(fontWeight: FontWeight.w600, height: 1.75)),
                if (!q.hasRich && q.answer.isNotEmpty) MathText(q.answer, style: PPType.serif(context, size: 16).copyWith(color: c.ink, height: 1.75)),
                if (!q.hasRich && q.answer.isEmpty && q.markschemeImages.isEmpty && !(q.isMcq && q.mcqAnswer.isNotEmpty)) ...[
                  Text('Official markscheme not synced for this question yet.', style: PPType.body(context, size: 14, color: c.muted, height: 1.6)),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: PPButton('Fetch official markscheme', icon: 'refresh', height: 40, busy: recoveringMs, onPressed: _recoverMarkscheme),
                  ),
                ],
                if (!q.hasRich)
                  for (final u in q.markschemeImages) ...[const SizedBox(height: 8), NetImage(u, bleed: true, smartTrim: true)],
              ]),
            ),
          ),
        ),
      ],
      if (showMarking) ...[
        const SizedBox(height: 16),
        Text('How did it go?', style: PPType.body(context, size: 15, weight: FontWeight.w600)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: _markBtn(context, c, 'Full marks', q.marks > 0 ? '${q.marks} / ${q.marks}' : 'All of it', 'correct', 'check', c.ok, c.okSoft)),
          const SizedBox(width: 8),
          Expanded(child: _markBtn(context, c, 'Partly', 'Some marks', 'partial', 'approx', c.warn, c.warnSoft)),
          const SizedBox(width: 8),
          Expanded(child: _markBtn(context, c, 'Missed it', 'No marks', 'wrong', 'close', c.bad, c.badSoft)),
        ]),
      ],
      if (!q.isMcq && _markedHere && _sessionGrade == 'partial' && q.marksVerified && q.marks >= 3) ...[
        const SizedBox(height: 12),
        Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, children: [
          Text('Marks you got', style: PPType.body(context, size: 14, weight: FontWeight.w600)),
          Text('${_dragMarks?.round() ?? _partly} / ${q.marks}', style: PPType.body(context, size: 14, color: c.muted)),
        ]),
        Slider(
          min: 1,
          // A slider needs two ends apart, so 3 marks is the fewest that offers one.
          max: (q.marks - 1).toDouble(),
          divisions: q.marks - 2,
          value: (_dragMarks ?? _partly.toDouble()).clamp(1, q.marks - 1).toDouble(),
          semanticFormatterCallback: (v) => '${v.round()} of ${q.marks} marks',
          onChanged: busy ? null : (v) => setState(() => _dragMarks = v),
          onChangeEnd: (v) => _setPartMarks(v.round()),
        ),
      ],
      if (!q.isMcq && _markedHere && (_sessionGrade == 'partial' || _sessionGrade == 'wrong')) ...[
        const SizedBox(height: 12),
        Text('What slipped? Tags feed your mistake patterns.', style: PPType.body(context, size: 12.5, color: c.muted)),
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
            _notesDirty = true;
            _notesTimer?.cancel();
            _notesTimer = Timer(const Duration(milliseconds: 900), _saveState);
          },
        ),
      ],
    ];
  }

  Widget _dockedToolbar(BuildContext context, PPColors c) {
    final doc = _sp;
    Widget surfacePill(bool onQ, String lbl) {
      final active = drawOnQuestion == onQ;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () async {
            if (drawOnQuestion == onQ) return;
            setState(() {
              drawOnQuestion = onQ;
              spOpen = !onQ;
              if (_spTools.tool == InkTool.read) _spTools.setTool(InkTool.pen);
            });
            _syncDrawLock();
            await _ensureScratchpadLoaded();
            if (!onQ) _scrollToScratchpad();
          },
          child: AnimatedContainer(
            duration: PPMotion.of(context, PPMotion.short),
            curve: PPMotion.easeOut,
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
            decoration: BoxDecoration(
              color: active ? c.ink : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: Text(
              lbl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PPType.body(context, size: 12, weight: FontWeight.w600, color: active ? c.bg : c.muted, height: 1.1),
            ),
          ),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: c.surface2,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: c.line),
            ),
            child: Row(children: [
              surfacePill(true, 'On question'),
              surfacePill(false, 'Scratchpad'),
            ]),
          ),
        ),
        const SizedBox(width: 6),
        PPIconButton(
          'eye',
          tooltip: msOpen ? 'Hide markscheme' : 'Peek markscheme',
          size: 40,
          active: msOpen,
          onPressed: () => setState(() => msOpen = !msOpen),
        ),
        if (!drawOnQuestion) ...[
          const SizedBox(width: 4),
          PPIconButton(
            spExpanded ? 'collapse' : 'expand',
            tooltip: spExpanded ? 'Compact scratchpad' : 'Expand scratchpad',
            size: 40,
            onPressed: () => setState(() => spExpanded = !spExpanded),
          ),
        ],
      ]),
      const SizedBox(height: 5),
      InkToolbar(
        tools: _spTools,
        doc: doc,
        saveLabel: _spLabel.isEmpty ? null : _spLabel,
        onClear: doc == null ? null : () => doc.clearSurface(drawOnQuestion ? 'q' : 'sp'),
        onDone: () {
          setState(() {
            spOpen = false;
            drawOnQuestion = false;
          });
          _syncDrawLock();
        },
      ),
    ]);
  }

  Widget _drawingPanel(BuildContext context, PPColors c, {bool showToolbar = true}) {
    final doc = _sp;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (showToolbar) ...[
        // Surface switcher: Draw on question vs Scratchpad + Expand toggle
        Row(children: [
          Expanded(
            child: WideSegmented<bool>(
              options: const [(true, 'On question'), (false, 'Scratchpad')],
              value: drawOnQuestion,
              onChanged: (onQ) async {
                setState(() {
                  drawOnQuestion = onQ;
                  spOpen = !onQ;
                  if (_spTools.tool == InkTool.read) _spTools.setTool(InkTool.pen);
                });
                _syncDrawLock();
                await _ensureScratchpadLoaded();
              },
            ),
          ),
          if (!drawOnQuestion) ...[
            const SizedBox(width: 8),
            PPIconButton(
              spExpanded ? 'collapse' : 'expand',
              tooltip: spExpanded ? 'Compact scratchpad' : 'Expand scratchpad',
              size: 36,
              onPressed: () => setState(() => spExpanded = !spExpanded),
            ),
          ],
        ]),
        const SizedBox(height: 8),
        InkToolbar(
          tools: _spTools,
          doc: doc,
          saveLabel: _spLabel.isEmpty ? null : _spLabel,
          onClear: doc == null ? null : () => doc.clearSurface(drawOnQuestion ? 'q' : 'sp'),
          onDone: () {
            setState(() {
              spOpen = false;
              drawOnQuestion = false;
            });
            _syncDrawLock();
          },
        ),
      ],
      if (!drawOnQuestion && spOpen) ...[
        const SizedBox(height: 8),
        Container(
          height: spExpanded ? (MediaQuery.sizeOf(context).height * 0.56).clamp(280.0, 520.0) : 300,
          decoration: BoxDecoration(
            color: c.paper,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.line2),
          ),
          clipBehavior: Clip.antiAlias,
          child: doc == null
              ? const LoadingView()
              : InkLayer(
                  doc: doc,
                  tools: _spTools,
                  surface: 'sp',
                  nightInvert: c.dark,
                  textScaleBase: 700,
                  onTwoFingerScroll: _scrollBy,
                  child: CustomPaint(painter: _DotGrid(c.line2), size: Size.infinite),
                ),
        ),
      ],
    ]);
  }

  String _statusLabel(String st) {
    switch (st) {
      case 'correct':
        return 'Full marks';
      case 'partial':
        return 'Partly';
      case 'wrong':
        return 'Missed it';
      default:
        return st;
    }
  }

  Color _statusColor(PPColors c, String st) => st == 'correct' ? c.ok : (st == 'partial' ? c.warn : c.bad);

  Widget _markBtn(BuildContext context, PPColors c, String label, String sub, String status, String icon, Color col, Color soft) {
    final on = _markedHere && _sessionGrade == status;
    final lockedOut = _markedHere && (_sessionGrade == 'wrong' || _sessionGrade == 'partial') && status == 'correct';
    return Semantics(
      button: true,
      selected: on,
      label: '$label, $sub',
      excludeSemantics: true,
      child: Opacity(
        opacity: lockedOut ? 0.45 : 1.0,
        child: Material(
          color: on ? soft : c.paper,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: on ? col : c.line, width: on ? 2 : 1)),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: lockedOut ? null : () => _mark(status),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 76),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(8)),
                    alignment: Alignment.center,
                    child: PPIcon(icon, size: 15, color: col, stroke: 2.6),
                  ),
                  const SizedBox(height: 5),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(label, maxLines: 1, style: PPType.body(context, size: 13.5, weight: FontWeight.w600, height: 1.1)),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(sub, maxLines: 1, style: PPType.body(context, size: 11, color: c.muted, height: 1.2)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _mcqOptions(BuildContext context, PPColors c) {
    final official = q.mcqAnswer;
    final answered = _markedHere && pick != null && (_sessionGrade == 'correct' || _sessionGrade == 'wrong');

    Widget buildOpt(String l) {
      final isPick = pick == l;
      final isRight = (answered || msOpen) && l == official;
      final isWrong = answered && isPick && l != official;
      return _InteractiveMcqOption(
        letter: l,
        isPick: isPick,
        isRight: isRight,
        isWrong: isWrong,
        onTap: () {
          if (busy || _markedHere || pick != null) return;
          HapticFeedback.selectionClick();
          _pickMcq(l);
        },
      );
    }

    final grid = Column(children: [
      Row(children: [
        Expanded(child: buildOpt('A')),
        const SizedBox(width: 8),
        Expanded(child: buildOpt('B')),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: buildOpt('C')),
        const SizedBox(width: 8),
        Expanded(child: buildOpt('D')),
      ]),
    ]);

    if (!answered) return grid;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: MonoLabel(_sessionGrade == 'correct' ? 'Correct' : 'Official answer: $official'),
      ),
      grid,
    ]);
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

/// MCQ option row with subtle "selected" hover & press micro-animation (smooth accent
/// tint, soft selection ring, letter badge pop, and tactile press-in scale).
class _InteractiveMcqOption extends StatefulWidget {
  final String letter;
  final bool isPick;
  final bool isRight;
  final bool isWrong;
  final VoidCallback onTap;

  const _InteractiveMcqOption({
    required this.letter,
    required this.isPick,
    required this.isRight,
    required this.isWrong,
    required this.onTap,
  });

  @override
  State<_InteractiveMcqOption> createState() => _InteractiveMcqOptionState();
}

class _InteractiveMcqOptionState extends State<_InteractiveMcqOption> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final settled = widget.isRight || widget.isWrong;
    final activePreview = !settled && (_hovered || _pressed);

    final border = widget.isRight
        ? c.ok
        : widget.isWrong
            ? c.bad
            : activePreview
                ? c.accent
                : widget.isPick
                    ? c.ink
                    : c.line;
    final bg = widget.isRight
        ? (c.dark ? const Color(0xFF143322) : c.okSoft)
        : widget.isWrong
            ? (c.dark ? const Color(0xFF3B181A) : c.badSoft)
            : activePreview
                ? Color.lerp(c.paper, c.accent, c.dark ? 0.14 : 0.09)!
                : c.paper;
    final dotBg = widget.isRight
        ? c.ok
        : widget.isWrong
            ? c.bad
            : activePreview
                ? c.accent
                : c.surface2;
    final dotFg = (widget.isRight || widget.isWrong)
        ? (c.dark ? const Color(0xFF111110) : Colors.white)
        : activePreview
            ? c.onAccent
            : c.ink;
    final labelColor = widget.isRight
        ? (c.dark ? const Color(0xFFBBF7D0) : c.ok)
        : (c.dark ? const Color(0xFFFECACA) : c.bad);

    return Semantics(
      button: true,
      selected: widget.isPick,
      label: 'Answer ${widget.letter}',
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedScale(
          scale: _pressed ? PPMotion.pressScale : (_hovered && !settled ? 1.012 : 1.0),
          duration: PPMotion.of(context, PPMotion.instant),
          curve: PPMotion.easeOut,
          child: AnimatedContainer(
            duration: PPMotion.of(context, PPMotion.short),
            curve: PPMotion.easeOut,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: border, width: activePreview ? 1.7 : 1.5),
              boxShadow: activePreview
                  ? [
                      BoxShadow(
                        color: c.accent.withValues(alpha: c.dark ? 0.22 : 0.16),
                        blurRadius: 10,
                        spreadRadius: 0.5,
                      ),
                    ]
                  : const [],
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                splashColor: c.accent.withValues(alpha: 0.14),
                highlightColor: Colors.transparent,
                onHighlightChanged: (v) {
                  if (_pressed != v) setState(() => _pressed = v);
                },
                onTap: widget.onTap,
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(children: [
                    AnimatedScale(
                      scale: activePreview ? 1.08 : 1.0,
                      duration: PPMotion.of(context, PPMotion.short),
                      curve: PPMotion.spring,
                      child: AnimatedContainer(
                        duration: PPMotion.of(context, PPMotion.short),
                        curve: PPMotion.easeOut,
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(color: dotBg, shape: BoxShape.circle),
                        alignment: Alignment.center,
                        child: Text(
                          widget.letter,
                          style: PPType.body(context, size: 14, weight: FontWeight.w700, color: dotFg, height: 1),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.isRight
                            ? 'Correct answer'
                            : (widget.isWrong ? 'Your answer' : (activePreview ? 'Select ${widget.letter}' : '')),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PPType.body(
                          context,
                          size: 13.5,
                          weight: FontWeight.w600,
                          color: settled ? labelColor : c.accent,
                        ),
                      ),
                    ),
                    if (widget.isRight) PPIcon('check', size: 18, color: labelColor),
                    if (widget.isWrong) PPIcon('close', size: 18, color: labelColor),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}


/// Faint ruled lines, 28 px apart, under the markscheme.
class _RuledPainter extends CustomPainter {
  final Color line;
  _RuledPainter(this.line);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = line
      ..strokeWidth = 1;
    for (var y = 44.0; y < size.height; y += 28) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
  }

  @override
  bool shouldRepaint(_RuledPainter old) => old.line != line;
}
