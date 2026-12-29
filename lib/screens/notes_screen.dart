import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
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
import '../widgets/subject_art.dart';
import '../widgets/web_ui.dart';
import 'coursework_screen.dart';
import 'languages_screen.dart';
import 'note_reader.dart';
import 'settings_screen.dart';

/// Revision notes as a notebook shelf (same as the website): one shelf per unit,
/// cover colour = mastery, ribbon = partly read, plus "Pick up where you left off".
class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key});
  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  List<Note> notes = [];
  String subject = '';
  String level = '';
  bool myOnly = true;
  String search = '';
  String? error;
  bool loading = false;
  bool _started = false;
  Set<int> offline = {};

  /// Notes opens on the library (one book per subject); a book shows that subject's shelf.
  bool _library = true;
  int _seenLibraryRequest = 0;
  List<Map<String, dynamic>> topics = [];

  /// Per-subject topic rows (from /api/analytics) so the same syllabus code in two
  /// subjects never shares a mastery colour. The flat `topics` list is the fallback.
  List<Map<String, dynamic>> subjectTopics = [];

  Future<void> _load() async {
    final s = context.read<AppState>();
    // Seed from per-user offline SWR cache immediately if empty.
    if (notes.isEmpty) {
      final cached = await s.store.readJson('notes_library');
      if (cached is Map && mounted) {
        final list = asList(asMap(cached)['notes']).map((e) => Note(asMap(e))).toList();
        if (list.isNotEmpty) {
          setState(() {
            notes = list;
            topics = asList(asMap(cached)['topics']).map(asMap).toList();
            final mine = (s.user?.subjects ?? []).map((e) => canonicalNoteSubjectName(e.subject)).where((e) => e.isNotEmpty).toSet();
            final subs = _subjects();
            if (subject.isEmpty || !subs.contains(subject)) {
              subject = _pickSubject(subs, mine);
            }
          });
        }
      }
    }
    if (!mounted) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final r = asMap(await s.api.get('/api/notes', query: {'source': 'library'}));
      s.store.writeJson('notes_library', r);
      if (!mounted) return;
      setState(() {
        notes = asList(r['notes']).map((e) => Note(asMap(e))).toList();
        topics = asList(r['topics']).map(asMap).toList();
        s.noteReads.clear();
        final mine = (s.user?.subjects ?? []).map((e) => e.subject).toSet();
        final subs = _subjects();
        if (subject.isEmpty || !subs.contains(subject)) {
          subject = _pickSubject(subs, mine);
        }
        loading = false;
      });
      _scanOffline();
      unawaited(_loadSubjectTopics());
    } on ApiException catch (e) {
      if (notes.isEmpty) {
        final vn = await s.store.readVaultNotes();
        if (vn.isNotEmpty && mounted) {
          setState(() {
            notes = vn.map((m) => Note(m)).toList();
            final mine = (s.user?.subjects ?? []).map((x) => canonicalNoteSubjectName(x.subject)).where((e) => e.isNotEmpty).toSet();
            final subs = _subjects();
            if (subject.isEmpty || !subs.contains(subject)) {
              subject = _pickSubject(subs, mine);
            }
            error = null;
            loading = false;
          });
          _scanOffline();
          return;
        }
      }
      if (mounted) {
        setState(() {
          if (notes.isEmpty) error = e.message;
          loading = false;
        });
        _scanOffline();
      }
    }
  }

  Future<void> _loadSubjectTopics() async {
    final s = context.read<AppState>();
    List<Map<String, dynamic>> rows(dynamic d) {
      final m = asMap(d);
      final a = asList(m['analytics']).isNotEmpty ? asList(m['analytics']) : asList(m['topics']);
      return a.map(asMap).where((t) => asStr(t['subject_name'], asStr(t['subject'])).isNotEmpty).toList();
    }

    final cached = await s.store.readJson('analytics_my');
    if (cached is Map && mounted && subjectTopics.isEmpty) setState(() => subjectTopics = rows(cached));
    try {
      final q = <String, String>{};
      if ((s.user?.subjects ?? []).isNotEmpty) q['my_subjects_only'] = 'true';
      final d = await s.api.get('/api/analytics', query: q);
      if (mounted) setState(() => subjectTopics = rows(d));
    } catch (_) {}
  }

  Future<void> _scanOffline() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final ids = <int>{};
      await for (final f in dir.list()) {
        final m = RegExp(r'pp_note_(\d+)(?:_book)?\.pdf$').firstMatch(f.path);
        if (m != null) ids.add(int.parse(m.group(1)!));
      }
      if (mounted) setState(() => offline = ids);
    } catch (_) {}
  }

  String? _wantSubject;

  String _pickSubject(List<String> subs, Set<String> mineNorm) {
    final want = _wantSubject;
    if (want != null) {
      final wantN = canonicalNoteSubjectName(want);
      for (final x in subs) {
        if (canonicalNoteSubjectName(x) == wantN) {
          _wantSubject = null;
          return x;
        }
      }
    }
    if (mineNorm.isNotEmpty) {
      for (final x in subs) {
        if (mineNorm.contains(canonicalNoteSubjectName(x))) return x;
      }
      if (myOnly) return '';
    }
    return subs.isEmpty ? '' : subs.first;
  }

  List<String> _subjects() {
    final seen = <String>{};
    final out = <String>[];
    for (final n in notes) {
      final norm = canonicalNoteSubjectName(n.subject);
      if (norm.isNotEmpty && seen.add(norm)) out.add(norm);
    }
    out.sort();
    return out;
  }

  Future<void> _handlePending(NavController nav) async {
    final s = context.read<AppState>();
    final id = nav.pendingNoteId;
    final subj = nav.pendingNoteSubject;
    final topic = nav.pendingNoteTopic;
    nav.pendingNoteId = null;
    nav.pendingNoteSubject = null;
    nav.pendingNoteTopic = null;
    Note? note;
    if (id != null) {
      for (final n in notes) {
        if (n.id == id) note = n;
      }
    } else if (topic != null) {
      try {
        final q = {'topic': topic};
        if (subj != null && subj.isNotEmpty) q['subject'] = subj;
        final r = asMap(await s.api.get('/api/notes/match-topic', query: q));
        if (r['note'] != null && asBool(r['matched'] ?? true)) note = Note(asMap(r['note']));
      } catch (_) {}
      // Offline / fallback: match against locally loaded/cached revision notes so "Revise" works offline!
      if (note == null && notes.isNotEmpty) {
        final tLow = topic.trim().toLowerCase();
        final sLow = (subj ?? '').trim().toLowerCase();
        final pool = sLow.isNotEmpty
            ? notes.where((n) => n.subject.trim().toLowerCase() == sLow).toList()
            : notes;
        final searchList = pool.isNotEmpty ? pool : notes;
        for (final n in searchList) {
          final nt = n.topic.trim().toLowerCase();
          final title = n.title.trim().toLowerCase();
          if (nt == tLow || title == tLow || nt.contains(tLow) || tLow.contains(nt) && nt.isNotEmpty || title.contains(tLow)) {
            note = n;
            break;
          }
        }
      }
    }
    if (!mounted) return;
    if (note == null) {
      if (topic != null) toast(context, 'No note found for $topic yet.');
      return;
    }
    _openNote(note);
  }

  Future<void> _openNote(Note n) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => NoteReader(note: n)));
    _scanOffline();
  }

  // ---------------------------------------------------------------------------
  // Shelf data (same rules as the website's notebook shelf)
  // ---------------------------------------------------------------------------

  static final RegExp _themePrefix = RegExp(r'^\s*theme\s+[a-e]\s*[:\-–·]\s*', caseSensitive: false);
  static final RegExp _codeRe =
      RegExp(r'^((?:SL|AHL|HL)\s*\d+\.\d+|[A-E]\d?\.\d+|[SR]\d\.\d+|T\.\d+|\d+\.\d+)(?=\s|$|[:\-–·])', caseSensitive: false);

  static String normCode(String raw) {
    final t = raw
        .replaceFirst(_themePrefix, '')
        .trim()
        .replaceFirstMapped(RegExp(r'^(Structure|Reactivity)\s+(\d\.\d+)', caseSensitive: false), (m) => '${m[1]![0].toUpperCase()}${m[2]}');
    final m = _codeRe.firstMatch(t);
    return m == null ? '' : m.group(1)!.replaceAll(RegExp(r'\s+'), '').toUpperCase();
  }

  static String cleanTitle(Note n, String code) {
    final t = n.title.isNotEmpty ? n.title : n.topic;
    if (code.isEmpty) return t;
    final long = RegExp(r'^(?:Structure|Reactivity)\s+\d\.\d+\s*[:\-–·]?\s*', caseSensitive: false);
    if (long.hasMatch(t) && normCode(t) == code.toUpperCase()) return t.replaceFirst(long, '').trim();
    final squashed = t.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    if (!squashed.startsWith(code.toUpperCase())) return t;
    final out = t.replaceFirst(RegExp(r'^\s*\S+(?:\s+\d+\.\d+)?\s*[:\-–·]?\s*'), '').trim();
    return out.isEmpty ? t : out;
  }

  /// Mastery by "subject|code" when per-subject rows are known, else by code alone.
  Map<String, double> _masteryByCode() {
    final pct = <String, double>{};
    final att = <String, int>{};
    void add(String key, double m, int a) {
      if (!pct.containsKey(key)) {
        pct[key] = m;
        att[key] = a;
      } else {
        final tot = att[key]! + a;
        pct[key] = tot == 0 ? pct[key]! : (pct[key]! * att[key]! + m * a) / tot;
        att[key] = tot;
      }
    }

    if (subjectTopics.isNotEmpty) {
      for (final t in subjectTopics) {
        final rawCode = asStr(t['syllabus_code']);
        final code = rawCode.isNotEmpty ? rawCode.toUpperCase() : normCode(asStr(t['topic'], asStr(t['name'])));
        final m = asDoubleOrNull(t['mastery_pct']);
        final a = asInt(t['attempted']);
        if (code.isEmpty || m == null || a == 0) continue;
        add('${canonicalSubjectName(asStr(t['subject_name'], asStr(t['subject'])))}|$code', m, a);
      }
      return pct;
    }
    for (final t in topics) {
      final rawCode = asStr(t['syllabus_code']);
      final code = rawCode.isNotEmpty ? rawCode.toUpperCase() : normCode(asStr(t['name']));
      final m = asDoubleOrNull(t['mastery_pct']);
      if (code.isEmpty || m == null) continue;
      add(code, m, asInt(t['attempted']));
    }
    return pct;
  }

  List<_ShelfNote> _shelfNotes(List<Note> list, AppState s) {
    final mastery = _masteryByCode();
    final levelBySubject = <String, String>{};
    for (final p in s.user?.subjects ?? const <SubjectPref>[]) {
      final nk = canonicalNoteSubjectName(p.subject);
      if (nk.isNotEmpty) levelBySubject[nk] = p.level.toUpperCase();
    }
    // One notebook per topic: HL/SL copies of the same note collapse to the student's level.
    final picked = <String, Note>{};
    for (final n in list) {
      final nk = canonicalNoteSubjectName(n.subject);
      final want = levelBySubject[nk] ?? '';
      // Hide HL-only notes for SL students when browsing their own level without explicit HL override
      if (myOnly && level.isEmpty && want == 'SL' && n.level.toUpperCase() == 'HL') continue;
      final key = '$nk|${n.code.isNotEmpty ? n.code : n.title}';
      final prev = picked[key];
      if (prev == null) {
        picked[key] = n;
      } else {
        if (want.isNotEmpty && n.level.toUpperCase().contains(want) && !prev.level.toUpperCase().contains(want)) picked[key] = n;
      }
    }
    return picked.values.map((n) {
      final code = n.code.isNotEmpty ? n.code : normCode(n.title);
      final c0 = normCode(code.isNotEmpty ? code : n.title);
      final m = subjectTopics.isNotEmpty ? mastery['${canonicalSubjectName(n.subject)}|$c0'] : mastery[c0];
      final local = s.noteReads[n.id];
      final read = local ?? (n.raw['read'] is Map ? asMap(n.raw['read']) : null);
      final pc = asInt(read?['page_count'], asInt(n.raw['page_count']));
      final partial = read != null && pc > 1 && asInt(read['max_page']) < pc;
      return _ShelfNote(n, code, cleanTitle(n, code), m, read, pc, partial, asInt(n.raw['annotation_count']));
    }).toList();
  }

  static int? daysAgo(String iso) {
    final t = DateTime.tryParse(iso);
    if (t == null) return null;
    final d = DateTime.now().difference(t.toLocal()).inHours ~/ 24;
    return d < 0 ? 0 : d;
  }

  static String agoText(int? days) {
    if (days == null) return '';
    if (days == 0) return 'today';
    if (days == 1) return 'yesterday';
    if (days < 14) return '$days days ago';
    if (days < 60) return '${(days / 7).round()} weeks ago';
    return '${(days / 30).round()} months ago';
  }

  bool _openingNote = false;

  void _openAt(Note n, int page, {Rect? from, Color? cover}) async {
    if (_openingNote) return;
    _openingNote = true;
    try {
      final c = PPColors.of(context);
      await Navigator.of(context).push(notebookOpenRoute(
        builder: (_) => NoteReader(note: n, startPage: page),
        from: from,
        cover: cover ?? c.accent,
        page: c.paper,
      ));
      if (mounted) setState(() {});
      _scanOffline();
    } finally {
      _openingNote = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    context.select<AppState, (int, int, int, int, int, int)>(
      (s) => (
        s.subjectsVersion,
        s.user?.subjects.length ?? 0,
        s.noteReads.length,
        s.noteReadsVersion,
        asInt(s.lastNote['id']),
        asInt(s.lastNote['page']),
      ),
    );
    final s = context.read<AppState>();
    final nav = context.watch<NavController>();
    if (nav.notesShelf == 1) return const CourseworkScreen();
    if (nav.notesShelf == 2) return const LanguagesScreen();
    if (nav.index == 2 && nav.pendingNoteId == null && nav.pendingNoteTopic == null && nav.pendingNoteSubject != null) {
      // "Notes for Physics" from Today: open that subject's shelf.
      _wantSubject = nav.pendingNoteSubject;
      nav.pendingNoteSubject = null;
      _library = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final subs = _subjects();
        if (subs.isEmpty) return; // _load picks it up.
        setState(() {
          subject = _pickSubject(subs, const {});
          search = '';
          _library = false;
        });
      });
    }
    if (nav.index == 2) {
      if (!_started) {
        _started = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          await _load();
          if (nav.pendingNoteId != null || nav.pendingNoteTopic != null) _handlePending(nav);
        });
      } else if (nav.pendingNoteId != null || nav.pendingNoteTopic != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _handlePending(nav));
      }
    }
    if (nav.notesLibraryRequest != _seenLibraryRequest) {
      _seenLibraryRequest = nav.notesLibraryRequest;
      if (!_library || search.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() {
              _library = true;
              search = '';
              _searchCtl.clear();
            });
          }
        });
      }
    }
    final subs = _subjects();
    final mineNorm = (s.user?.subjects ?? []).map((e) => canonicalNoteSubjectName(e.subject)).where((e) => e.isNotEmpty).toSet();
    if (_library) return _buildLibrary(context, c, s, nav, subs, mineNorm);
    final activeSubs = (myOnly && mineNorm.isNotEmpty) ? subs.where((x) => mineNorm.contains(x)).toList() : subs;
    final effectiveSubj = (subject.isNotEmpty && activeSubs.contains(subject))
        ? subject
        : (activeSubs.isNotEmpty ? activeSubs.first : '');
    final inSubject = effectiveSubj.isEmpty
        ? const <Note>[]
        : notes.where((n) {
            if (canonicalNoteSubjectName(n.subject) != effectiveSubj) return false;
            if (level.isNotEmpty && n.level.isNotEmpty && !n.level.toUpperCase().contains(level)) return false;
            return true;
          }).toList();
    final shelf = _shelfNotes(inSubject, s);
    final q = search.toLowerCase();
    final results = q.isEmpty
        ? const <_ShelfNote>[]
        : shelf.where((i) => i.title.toLowerCase().contains(q) || i.code.toLowerCase().contains(q) || i.n.topic.toLowerCase().contains(q)).toList();
    final w = MediaQuery.sizeOf(context).width;
    final wide = w >= 700;

    // System back in a book goes to the library (only while Notes is the visible tab: all tabs stay mounted).
    return PopScope(
      canPop: nav.index != 2,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _backToLibrary();
      },
      child: PageBody(
      maxWidth: 900,
      onRefresh: _load,
      padding: EdgeInsets.fromLTRB(wide ? 36 : 18, wide ? 18 : 10, wide ? 36 : 18, 28),
      children: [
        BackBar('Library', onBack: _backToLibrary),
        const SizedBox(height: 12),
        LargeTitle(effectiveSubj.isEmpty ? 'Notes' : shortSubject(effectiveSubj)),
        const SizedBox(height: 10),
        SearchBox(controller: _searchCtl, hint: 'Search notes', onChanged: (v) => setState(() => search = v.trim())),
        const SizedBox(height: 8),
        if (activeSubs.isNotEmpty || mineNorm.isNotEmpty)
          SizedBox(
            height: 44 + (MediaQuery.textScalerOf(context).scale(1) - 1).clamp(0.0, 0.3) * 32,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                if (mineNorm.isNotEmpty) ...[
                  PPChip(
                    myOnly ? 'My subjects' : 'All IB',
                    selected: !myOnly,
                    onTap: () => setState(() {
                      myOnly = !myOnly;
                      final nextSubs = myOnly ? subs.where((x) => mineNorm.contains(x)).toList() : subs;
                      if (!nextSubs.contains(subject)) {
                        subject = nextSubs.isNotEmpty ? nextSubs.first : '';
                      }
                    }),
                  ),
                  const SizedBox(width: 6),
                ],
                for (final sj in activeSubs) ...[
                  _SubjectChip(subject: sj, selected: sj == effectiveSubj, onTap: () => setState(() => subject = sj)),
                  const SizedBox(width: 6),
                ],
                for (final lv in const ['HL', 'SL']) ...[
                  PPChip(lv, selected: level == lv, onTap: () => setState(() => level = level == lv ? '' : lv)),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        if (myOnly && mineNorm.isNotEmpty && activeSubs.isEmpty && notes.isNotEmpty) ...[
          const SizedBox(height: 16),
          Container(
            decoration: BoxDecoration(
              color: c.paper,
              border: Border.all(color: c.line),
              borderRadius: BorderRadius.circular(14),
            ),
            child: PPEmptyState(
              padding: const EdgeInsets.all(20),
              title: 'No notes for your selected subjects yet',
              body: 'Switch to All IB to browse the full revision library.',
              actionLabel: 'Show All IB',
              onAction: () => setState(() {
                myOnly = false;
                if (subs.isNotEmpty) subject = subs.first;
              }),
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (loading && notes.isEmpty) const LoadingView(),
        if (error != null && notes.isEmpty) MessageView(title: 'Couldn\'t load notes', body: error, actionLabel: 'Try again', onAction: _load),
        if (!loading && error == null && notes.isEmpty)
          const PPEmptyState(title: 'No notes for these subjects', body: 'Check back soon or switch to All IB.'),
        if (!loading && error == null && notes.isNotEmpty && shelf.isEmpty)
          const PPEmptyState(title: 'No notes for this subject yet', body: 'Try another subject or level.'),
        if (q.isNotEmpty) ...[
          if (results.isEmpty) PPEmptyState(title: 'Nothing matches "$search"', body: 'Search by topic name or syllabus code, like A.2.'),
          for (final i in results) _resultRow(context, c, nav, i),
        ] else if (shelf.isNotEmpty) ...[
          _shelfTop(context, c, effectiveSubj, shelf, wide),
          const SizedBox(height: 14),
          _legend(context, c),
          const SizedBox(height: 12),
          ..._shelves(context, c, shelf, wide),
        ],
      ],
    ),
    );
  }

  final TextEditingController _searchCtl = TextEditingController();

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  void _backToLibrary() {
    setState(() {
      _library = true;
      search = '';
      _searchCtl.clear();
    });
  }

  void _openBook(String subj, bool mine) {
    setState(() {
      subject = subj;
      level = '';
      myOnly = mine;
      search = '';
      _searchCtl.clear();
      _library = false;
    });
  }

  // ---------------------------------------------------------------------------
  // Library: one book per subject, Continue reading, Up next, More in the library
  // (the website's Notes library, Dec 2026)
  // ---------------------------------------------------------------------------

  Widget _buildLibrary(BuildContext context, PPColors c, AppState s, NavController nav, List<String> subs, Set<String> mineNorm) {
    final w = MediaQuery.sizeOf(context).width;
    final wide = w >= 700;
    // A student whose subjects have notes sees their own books; anyone else sees every subject.
    final mineWithNotes = subs.where(mineNorm.contains).toList();
    final books = mineWithNotes.isNotEmpty ? mineWithNotes : subs;
    final others = mineWithNotes.isNotEmpty ? subs.where((x) => !mineNorm.contains(x)).toList() : const <String>[];
    final bySubject = <String, List<_ShelfNote>>{};
    final savedMyOnly = myOnly;
    final savedLevel = level;
    myOnly = mineWithNotes.isNotEmpty;
    level = '';
    for (final sj in books) {
      bySubject[sj] = _shelfNotes(notes.where((n) => canonicalNoteSubjectName(n.subject) == sj).toList(), s);
    }
    myOnly = savedMyOnly;
    level = savedLevel;
    final all = [for (final l in bySubject.values) ...l];

    // Continue reading: the latest partly read note.
    final started = all.where((i) => i.partial).toList()
      ..sort((a, b) => asStr(b.read!['opened_at']).compareTo(asStr(a.read!['opened_at'])));
    final hero = started.isEmpty ? null : started.first;

    // Up next: per book its weakest topic, or the next note not opened.
    final upNext = <(String, _ShelfNote)>[];
    final manyBooks = books.length > 1; // with one subject its name on every cover says nothing
    for (final sj in books) {
      final list = bySubject[sj]!;
      final weak = list.where((i) => i.mastery != null && i.mastery! < 75 && i.n.id != hero?.n.id).toList()
        ..sort((a, b) => a.mastery!.compareTo(b.mastery!));
      if (weak.isNotEmpty) {
        upNext.add((manyBooks ? '${shortSubject(sj)} · weakest ${weak.first.mastery!.round()}%' : 'Weakest ${weak.first.mastery!.round()}%', weak.first));
        continue;
      }
      final fresh = list.where((i) => i.read == null).toList()
        ..sort((a, b) => a.code.compareTo(b.code));
      if (fresh.isNotEmpty) upNext.add((manyBooks ? '${shortSubject(sj)} · not opened yet' : 'Not opened yet', fresh.first));
    }
    final upNextShown = upNext.take(wide ? 6 : 4).toList();

    final q = search.toLowerCase();
    final results = q.isEmpty
        ? const <_ShelfNote>[]
        : _shelfNotes(notes, s)
            .where((i) => i.title.toLowerCase().contains(q) || i.code.toLowerCase().contains(q) || i.n.topic.toLowerCase().contains(q) || i.n.subject.toLowerCase().contains(q))
            .take(60)
            .toList();
    final cols = w >= 1100 ? 5 : (wide ? 4 : 2);

    return PageBody(
      maxWidth: 1000,
      onRefresh: _load,
      padding: EdgeInsets.fromLTRB(wide ? 36 : 18, wide ? 24 : 12, wide ? 36 : 18, 28),
      children: [
        Column(key: AppTourTargets.notesShelf, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          LargeTitle('Notes', trailing: [
            Semantics(
              button: true,
              label: 'Settings',
              excludeSemantics: true,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => openSettings(context),
                child: AvatarCircle(avatarId: s.avatar, photo: s.photo, initial: s.user?.initial ?? 'U', size: 40),
              ),
            ),
          ]),
          if (!wide) ...[const SizedBox(height: 12), const NotesShelfSwitch()],
        ]),
        const SizedBox(height: 12),
        SearchBox(controller: _searchCtl, hint: 'Search every note', onChanged: (v) => setState(() => search = v.trim())),
        const SizedBox(height: 14),
        if (loading && notes.isEmpty) const LoadingView(),
        if (error != null && notes.isEmpty) MessageView(title: 'Couldn\'t load notes', body: error, actionLabel: 'Try again', onAction: _load),
        if (!loading && error == null && notes.isEmpty)
          const PPEmptyState(title: 'No notes yet', body: 'Revision notes appear here as soon as your school adds them.'),
        if (q.isNotEmpty) ...[
          if (results.isEmpty) PPEmptyState(title: 'Nothing matches "$search"', body: 'Search by topic name or syllabus code, like A.2.'),
          for (final i in results) _resultRow(context, c, nav, i),
        ] else if (books.isNotEmpty) ...[
          _shelfHead(context, 'Your shelf',
              '${books.length} book${books.length == 1 ? '' : 's'} · ${all.length} notes · ${_readLine(all, of: false)}'),
          _panel(c, Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          GridView.count(
            crossAxisCount: cols,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 14,
            crossAxisSpacing: 12,
            childAspectRatio: 0.62 / MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0),
            children: [
              for (final sj in books)
                _SubjectBook(
                  subject: sj,
                  level: level0(sj),
                  shelf: bySubject[sj]!,
                  onOpen: () => _openBook(sj, mineWithNotes.isNotEmpty),
                ),
            ],
          ),
          _plank(c),
          ])),
          const SizedBox(height: 20),
          if (hero != null) ...[
            _shelfHead(context, 'Continue reading', ''),
            _PickupCard(info: hero, onOpen: () => _openAt(hero.n, asInt(hero.read!['last_page'], 1))),
            const SizedBox(height: 18),
          ],
          if (upNextShown.isNotEmpty) ...[
            _shelfHead(context, 'Up next', 'From your books'),
            GridView.count(
              crossAxisCount: wide ? 3 : 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: (wide ? 2.6 : 1.9) / MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0),
              children: [
                for (final p in upNextShown) _ReadNextCard(kicker: p.$1, info: p.$2, onOpen: () => _openAt(p.$2.n, 1)),
              ],
            ),
            const SizedBox(height: 18),
          ],
          if (others.isNotEmpty) ...[
            _shelfHead(context, 'More in the library', '${others.length} more subject${others.length == 1 ? '' : 's'}'),
            _panel(c, Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              height: 150,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                itemCount: others.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, k) => _SubjectSpine(
                  subject: others[k],
                  count: notes.where((n) => canonicalNoteSubjectName(n.subject) == others[k]).length,
                  onOpen: () => _openBook(others[k], false),
                ),
              ),
            ),
            _plank(c),
            ])),
          ],
        ],
      ],
    );
  }

  Widget _shelfHead(BuildContext context, String title, String sub) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
        child: Wrap(spacing: 12, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Semantics(header: true, child: Text(title, style: PPType.body(context, size: 17, weight: FontWeight.w600, height: 1.3))),
          if (sub.isNotEmpty) Text(sub, style: PPType.body(context, size: 13.5, color: PPColors.of(context).muted, height: 1.3)),
        ]),
      );

  /// A shelf's own panel, fading into the page.
  Widget _panel(PPColors c, Widget child) => Container(
        padding: const EdgeInsets.fromLTRB(12, 18, 12, 18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: c.line),
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color.alphaBlend(c.line.withValues(alpha: .38), c.bg), c.bg]),
        ),
        child: child,
      );

  /// The shelf's plank under the books.
  Widget _plank(PPColors c) => Container(
        height: 11,
        decoration: BoxDecoration(
          color: c.line2,
          border: Border(bottom: BorderSide(color: c.ink.withValues(alpha: .08), width: 3)),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: c.dark ? .35 : .12), blurRadius: 10, offset: const Offset(0, 5))],
        ),
      );

  /// The website's shelf top: the subject's banner behind a short summary, then
  /// "Continue" and "Read next" on top of it.
  Widget _shelfTop(BuildContext context, PPColors c, String subj, List<_ShelfNote> shelf, bool wide) {
    final read = shelf.where((i) => i.finished).length;
    final drawn = shelf.any((i) => asStr(i.n.raw['source']) == 'sketch');
    final tone = subjectTone(subj, dark: c.dark);
    final level = level0(subj);
    final top = _top(context, c, shelf, wide);
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: DecoratedBox(
        decoration: BoxDecoration(color: c.paper, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(20)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Stack(children: [
            Positioned.fill(child: SubjectBanner(subject: subj)),
            Padding(
              padding: EdgeInsets.fromLTRB(12, 12, 12, top.isEmpty ? 12 : 10),
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                decoration: BoxDecoration(color: c.paper.withValues(alpha: .92), borderRadius: BorderRadius.circular(18)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    SubjectIcon(subj, size: 20, color: tone),
                    const SizedBox(width: 8),
                    Flexible(child: Text(shortSubject(subj), maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.display(context, size: 20, weight: FontWeight.w700))),
                    if (level.isNotEmpty) ...[const SizedBox(width: 8), LevelBadge(level)],
                    if (drawn) const Spacer(),
                    if (drawn)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(5)),
                        child: Text('Hand-drawn', style: PPType.body(context, size: 11, weight: FontWeight.w600, color: c.onAccent, height: 1.2)),
                      ),
                  ]),
                  const SizedBox(height: 4),
                  Text(_readLine(shelf), style: PPType.body(context, size: 13, color: c.muted)),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(value: shelf.isEmpty ? 0 : read / shelf.length, minHeight: 5, color: tone, backgroundColor: c.line),
                  ),
                ]),
              ),
            ),
          ]),
          if (top.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 2),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: top),
            ),
        ]),
      ),
    );
  }

  String level0(String subj) {
    final canon = canonicalNoteSubjectName(subj);
    for (final p in context.read<AppState>().user?.subjects ?? const <SubjectPref>[]) {
      if (canonicalNoteSubjectName(p.subject) == canon) return p.level;
    }
    return '';
  }

  // "Pick up where you left off" and "Read next".
  List<Widget> _top(BuildContext context, PPColors c, List<_ShelfNote> shelf, bool wide) {
    final started = shelf.where((i) => i.partial).toList()
      ..sort((a, b) => asStr(b.read!['opened_at']).compareTo(asStr(a.read!['opened_at'])));
    final hero = started.isEmpty ? null : started.first;
    final used = <int>{if (hero != null) hero.n.id};
    final picks = <(String, _ShelfNote)>[];
    void take(Iterable<_ShelfNote> list, String Function(_ShelfNote) kicker) {
      for (final i in list) {
        if (used.contains(i.n.id)) continue;
        used.add(i.n.id);
        picks.add((kicker(i), i));
        return;
      }
    }

    final weak = shelf.where((i) => i.mastery != null && i.mastery! < 75).toList()..sort((a, b) => a.mastery!.compareTo(b.mastery!));
    take(weak, (i) => 'Weakest · ${i.mastery!.round()}%');
    take(shelf.where((i) => i.read == null), (_) => 'Not opened yet');
    final stale = shelf.where((i) => i.read != null && (daysAgo(asStr(i.read!['opened_at'])) ?? 0) >= 14).toList()
      ..sort((a, b) => asStr(a.read!['opened_at']).compareTo(asStr(b.read!['opened_at'])));
    take(stale, (i) => 'Last read ${agoText(daysAgo(asStr(i.read!['opened_at'])))}');
    if (picks.length < 3) take(shelf.where((i) => i.read == null), (_) => 'Not opened yet');

    final out = <Widget>[];
    if (hero != null) {
      out
        ..add(_PickupCard(info: hero, onOpen: () => _openAt(hero.n, asInt(hero.read!['last_page'], 1))))
        ..add(const SizedBox(height: 12));
    }
    if (picks.isNotEmpty) {
      out
        ..add(const SectionHead('Read next'))
        ..add(const SizedBox(height: 6));
      final cards = [
        for (final p in picks)
          _ReadNextCard(kicker: p.$1, info: p.$2, onOpen: () => _openAt(p.$2.n, 1)),
      ];
      out.add(wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (var k = 0; k < cards.length; k++) ...[
                if (k > 0) const SizedBox(width: 10),
                Expanded(child: cards[k]),
              ],
            ])
          : SizedBox(
              height: 86 + (MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0) - 1) * 56,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                itemCount: cards.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, k) => SizedBox(width: 210, child: cards[k]),
              ),
            ));
      out.add(const SizedBox(height: 12));
    }
    return out;
  }

  Widget _legend(BuildContext context, PPColors c) {
    Widget item(Color fill, String label, {bool border = false}) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(2.5), border: border ? Border.all(color: c.line2) : null),
          ),
          const SizedBox(width: 4),
          Text(label, style: PPType.body(context, size: 11, color: c.muted, height: 1.15)),
        ]);
    return Semantics(
      label: 'Cover colour shows mastery: no practice yet, weak, building, strong. A ribbon means partly read.',
      excludeSemantics: true,
      child: Wrap(spacing: 10, runSpacing: 5, children: [
        item(_NotebookColors.of(c, 'none').cover, 'New', border: true),
        item(_NotebookColors.of(c, 'weak').cover, 'Weak'),
        item(_NotebookColors.of(c, 'building').cover, 'Building'),
        item(_NotebookColors.of(c, 'strong').cover, 'Strong'),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 5, height: 10, color: c.accent),
          const SizedBox(width: 4),
          Text('Reading', style: PPType.body(context, size: 11, color: c.muted, height: 1.15)),
        ]),
      ]),
    );
  }

  List<Widget> _shelves(BuildContext context, PPColors c, List<_ShelfNote> shelf, bool wide) {
    final units = <String, List<_ShelfNote>>{};
    final order = <String, int>{};
    for (final i in shelf) {
      final label = asStr(i.n.raw['unit_display'], i.n.unit.isNotEmpty ? i.n.unit : 'General');
      units.putIfAbsent(label, () => []).add(i);
      order.putIfAbsent(label, () => asInt(i.n.raw['unit_order'], 99 + order.length));
    }
    final keys = units.keys.toList()..sort((a, b) => order[a]!.compareTo(order[b]!));
    final out = <Widget>[];
    for (final k in keys) {
      final items = units[k]!;
      final opened = items.where((i) => i.read != null).length;
      out.add(HeadRow(Text(k, style: PPType.display(context, size: 17, weight: FontWeight.w600)), [
        Text('$opened of ${items.length} opened', style: PPType.body(context, size: 12, color: c.muted)),
      ]));
      out.add(const SizedBox(height: 10));
      final books = [
        for (final i in items)
          _Notebook(
            info: i,
            saved: offline.contains(i.n.id),
            onOpen: (rect, cover) => _openAt(i.n, i.partial ? asInt(i.read!['last_page'], 1) : 1, from: rect, cover: cover),
          ),
      ];
      final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
      out.add(wide
          ? Wrap(spacing: 12, runSpacing: 14, children: books)
          : SizedBox(
              height: _Notebook.totalHeight + (scale - 1) * 80,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                itemCount: books.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, j) => books[j],
              ),
            ));
      // The shelf plank under the books.
      out.add(Container(height: 4, margin: const EdgeInsets.only(top: 2), decoration: BoxDecoration(color: c.line2, borderRadius: BorderRadius.circular(2))));
      out.add(const SizedBox(height: 22));
    }
    return out;
  }

  Widget _resultRow(BuildContext context, PPColors c, NavController nav, _ShelfNote i) {
    final pal = _NotebookColors.of(c, i.band);
    return InkWell(
      onTap: () => _openAt(i.n, i.partial ? asInt(i.read!['last_page'], 1) : 1),
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
        child: Row(children: [
          Container(
            width: 28,
            height: 36,
            decoration: BoxDecoration(color: pal.cover, borderRadius: BorderRadius.circular(4), border: Border.all(color: c.line2)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text([i.code, i.title].where((e) => e.isNotEmpty).join(' '), style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.3)),
              Text(i.metaLine, style: PPType.body(context, size: 12, color: c.muted, height: 1.3)),
            ]),
          ),
          if (offline.contains(i.n.id)) Semantics(label: 'Saved offline', child: PPIcon('download', size: 16, color: c.accent)),
          IconButton(
            tooltip: 'Practise ${i.n.topic.isNotEmpty ? i.n.topic : i.title}',
            onPressed: () => nav.openBank(BankRequest(subject: i.n.subject, topic: i.n.topic)),
            icon: PPIcon('bank', size: 18, color: c.muted),
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shelf pieces
// ---------------------------------------------------------------------------

class _ShelfNote {
  final Note n;
  final String code;
  final String title;
  final double? mastery;
  final Map<String, dynamic>? read;
  final int pc;
  final bool partial;
  final int marginNotes;

  /// Read to its last page.
  bool get finished => read != null && !partial;
  _ShelfNote(this.n, this.code, this.title, this.mastery, this.read, this.pc, this.partial, this.marginNotes);

  String get band {
    final m = mastery;
    if (m == null) return 'none';
    if (m < 50) return 'weak';
    if (m < 75) return 'building';
    return 'strong';
  }

  String get bandLabel {
    final m = mastery;
    if (m == null) return 'No practice yet';
    final p = m.round();
    if (p < 50) return 'Weak $p%';
    if (p < 75) return 'Building $p%';
    return 'Strong $p%';
  }

  String get progress {
    if (partial) return 'p. ${asInt(read!['last_page'], 1)} of $pc';
    if (read != null) return 'read ${_NotesScreenState.agoText(_NotesScreenState.daysAgo(asStr(read!['opened_at'])))}';
    return 'not opened';
  }

  String get metaLine => [
        bandLabel,
        progress,
        if (marginNotes > 0) '$marginNotes margin note${marginNotes == 1 ? '' : 's'}',
      ].join(' · ');
}

class _NotebookColors {
  final Color cover;
  final Color ink;
  final Color spine;
  const _NotebookColors(this.cover, this.ink, this.spine);

  static _NotebookColors of(PPColors c, String band) {
    switch (band) {
      case 'weak':
        return _NotebookColors(mapFill(c, band), c.ink, Color.alphaBlend(c.ok.withValues(alpha: 0.4), c.paper));
      case 'building':
        return _NotebookColors(mapFill(c, band), c.ink, Color.alphaBlend(c.ok.withValues(alpha: 0.75), c.paper));
      case 'strong':
        return _NotebookColors(c.ok, c.dark ? c.bg : Colors.white, Color.alphaBlend(Colors.black.withValues(alpha: 0.18), c.ok));
      default:
        return _NotebookColors(c.paper, c.ink, c.surface2);
    }
  }
}

/// One topic on the shelf: cover colour = mastery, ribbon = partly read.
class _Notebook extends StatelessWidget {
  final _ShelfNote info;
  final void Function(Rect? cover, Color color) onOpen;
  final bool saved;
  const _Notebook({required this.info, required this.onOpen, this.saved = false});

  static const double width = 112;
  static const double coverHeight = 150;
  static const double totalHeight = coverHeight + 44;

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final pal = _NotebookColors.of(c, info.band);
    final tone = subjectTone(info.n.subject, dark: c.dark);
    final title = info.title.isNotEmpty ? info.title : info.n.topic;
    final light = noteLight(info.n.subject, title, info.code); // the whole cover is night, in every theme
    return Semantics(
      button: true,
      label: [info.code, info.title, info.bandLabel, info.progress, if (info.marginNotes > 0) '${info.marginNotes} margin notes', if (info.partial) 'partly read', if (saved) 'saved offline']
          .where((e) => e.isNotEmpty)
          .join(', '),
      excludeSemantics: true,
      child: PPPressable(
        child: SizedBox(
          width: width,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              final box = context.findRenderObject() as RenderBox?;
              final rect = box == null || !box.attached || !box.hasSize ? null : box.localToGlobal(Offset.zero) & const Size(width, coverHeight);
              onOpen(rect, light != null ? kNight : (c.dark ? c.surface2 : const Color(0xFFFFFDF8)));
            },
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              height: coverHeight,
              child: Stack(clipBehavior: Clip.none, children: [
                // A paper notebook in the subject's colour with the topic's drawing, as on the website.
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      color: light != null ? kNight : (c.dark ? c.surface2 : const Color(0xFFFFFDF8)),
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(4),
                        bottomLeft: Radius.circular(4),
                        topRight: Radius.circular(10),
                        bottomRight: Radius.circular(10),
                      ),
                      border: Border.all(color: c.line),
                      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: c.dark ? 0.35 : 0.10), blurRadius: 10, offset: const Offset(0, 5))],
                    ),
                    child: ClipRRect(
                      borderRadius: const BorderRadius.only(topRight: Radius.circular(10), bottomRight: Radius.circular(10)),
                      child: light != null
                          ? Image.asset(light, fit: BoxFit.cover, filterQuality: FilterQuality.medium, gaplessPlayback: true, errorBuilder: (_, __, ___) => const SizedBox.expand())
                          : CustomPaint(painter: _LinesPainter(c.ink.withValues(alpha: .05))),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: Container(
                    width: 10,
                    decoration: BoxDecoration(
                      color: tone,
                      borderRadius: const BorderRadius.only(topLeft: Radius.circular(4), bottomLeft: Radius.circular(4)),
                    ),
                  ),
                ),
                if (light == null)
                  Positioned(
                  left: 20,
                  right: 6,
                  top: 34,
                  height: coverHeight * .42,
                  child: TopicCover(subject: info.n.subject, title: title, code: info.code, color: tone),
                ),
                if (info.code.isNotEmpty)
                  Positioned(
                    left: 18,
                    top: 9,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(
                        color: light != null ? const Color(0x99060915) : c.paper,
                        border: Border.all(color: light != null ? const Color(0x8CFFFFFF) : c.line),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(info.code, style: PPType.mono(context, size: 10, weight: FontWeight.w600, color: light != null ? Colors.white : tone)),
                    ),
                  ),
                Positioned(
                  left: 16,
                  right: 6,
                  bottom: 8,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(6, 5, 6, 5),
                    decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(5), border: Border.all(color: c.line)),
                    child: Text(
                      info.title,
                      maxLines: MediaQuery.textScalerOf(context).scale(1) > 1.1 ? 2 : 3,
                      overflow: TextOverflow.ellipsis,
                      style: PPType.body(context, size: 11.5, weight: FontWeight.w600, color: c.ink, height: 1.25),
                    ),
                  ),
                ),
                if (info.read != null && !info.partial)
                  Positioned(
                    right: 8,
                    top: 8,
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(color: c.ok, shape: BoxShape.circle),
                      alignment: Alignment.center,
                      child: PPIcon('check', size: 12, color: c.dark ? c.bg : Colors.white, stroke: 3.2),
                    ),
                  ),
                if (info.partial)
                  Positioned(
                    right: 14,
                    top: -3,
                    child: CustomPaint(size: const Size(10, 30), painter: _RibbonPainter(c.accent)),
                  ),
              ]),
            ),
            const SizedBox(height: 6),
            Row(children: [
              Container(
                width: 9,
                height: 9,
                margin: const EdgeInsets.only(right: 5),
                decoration: BoxDecoration(color: pal.cover, borderRadius: BorderRadius.circular(3), border: Border.all(color: c.line2)),
              ),
              Expanded(
                child: Text(info.progress, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 12, color: c.ink2, height: 1.25)),
              ),
              if (saved) PPIcon('download', size: 13, color: c.accent),
            ]),
            Text(
              info.marginNotes > 0 ? '${info.marginNotes} margin note${info.marginNotes == 1 ? '' : 's'}' : info.bandLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PPType.body(context, size: 11, color: c.muted, height: 1.25),
            ),
          ]),
        ),
      ),
      ),
    );
  }
}

/// "4 of 27 read · 6 started": a note counts as read once its last page was reached.
String _readLine(List<_ShelfNote> list, {bool of = true}) {
  final read = list.where((i) => i.finished).length;
  final started = list.where((i) => i.partial).length;
  return '$read${of ? ' of ${list.length}' : ''} read${started > 0 ? ' · $started started' : ''}';
}

/// One subject as a book in the library: the subject's drawing on the cover, its level, how much is read,
/// and a ribbon when a note is partly read.
class _SubjectBook extends StatelessWidget {
  final String subject;
  final String level;
  final List<_ShelfNote> shelf;
  final VoidCallback onOpen;
  const _SubjectBook({required this.subject, required this.level, required this.shelf, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final tone = subjectTone(subject, dark: c.dark);
    final read = shelf.where((i) => i.finished).length;
    final partial = shelf.where((i) => i.partial).toList()
      ..sort((a, b) => asStr(b.read!['opened_at']).compareTo(asStr(a.read!['opened_at'])));
    final code = partial.isEmpty ? '' : partial.first.code;
    final caption = RegExp(r'\d').hasMatch(code) ? 'Continue $code' : _readLine(shelf);
    return Semantics(
      button: true,
      label: '${shortSubject(subject)}${level.isNotEmpty ? ' $level' : ''}, ${shelf.length} notes, $read read${partial.isNotEmpty ? ', ${partial.length} started' : ''}',
      excludeSemantics: true,
      child: PPPressable(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onOpen,
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  color: c.dark ? c.surface2 : const Color(0xFFFFFDF8),
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(5),
                    bottomLeft: Radius.circular(5),
                    topRight: Radius.circular(14),
                    bottomRight: Radius.circular(14),
                  ),
                  border: Border.all(color: c.line),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: c.dark ? 0.35 : 0.10), blurRadius: 12, offset: const Offset(0, 6))],
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: SubjectBanner(subject: subject)),
                  // The text takes what it needs (big text too); the drawing gets the rest.
                  Padding(
                      padding: const EdgeInsets.fromLTRB(18, 10, 12, 12),
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          SubjectIcon(subject, size: 16, color: tone),
                          const SizedBox(width: 6),
                          if (level.isNotEmpty) LevelBadge(level),
                        ]),
                        const SizedBox(height: 6),
                        // a name of one word gets smaller rather than broken in two
                        if (shortSubject(subject).contains(' '))
                          Text(shortSubject(subject),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: PPType.display(context, size: 17, weight: FontWeight.w700).copyWith(height: 1.15))
                        else
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(shortSubject(subject), style: PPType.display(context, size: 17, weight: FontWeight.w700).copyWith(height: 1.15)),
                          ),
                        const SizedBox(height: 2),
                        Text('${shelf.length} note${shelf.length == 1 ? '' : 's'}', style: PPType.body(context, size: 12, color: c.muted)),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(value: shelf.isEmpty ? 0 : read / shelf.length, minHeight: 4, color: tone, backgroundColor: c.line),
                        ),
                        const SizedBox(height: 6),
                        Text(caption, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 12, weight: FontWeight.w600, color: c.ink2)),
                      ]),
                  ),
                ]),
              ),
            ),
            // the book's spine in the subject's colour
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: Container(
                width: 9,
                decoration: BoxDecoration(
                  color: tone,
                  borderRadius: const BorderRadius.only(topLeft: Radius.circular(5), bottomLeft: Radius.circular(5)),
                ),
              ),
            ),
            if (partial.isNotEmpty)
              Positioned(
                right: 16,
                top: -3,
                child: CustomPaint(size: const Size(11, 34), painter: _RibbonPainter(c.accent)),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Another IB subject on the library's lower shelf: a spine with its name.
class _SubjectSpine extends StatelessWidget {
  final String subject;
  final int count;
  final VoidCallback onOpen;
  const _SubjectSpine({required this.subject, required this.count, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final tone = subjectTone(subject, dark: c.dark);
    return Semantics(
      button: true,
      label: '${shortSubject(subject)}, $count notes',
      excludeSemantics: true,
      child: PPPressable(
        child: GestureDetector(
          onTap: onOpen,
          child: Container(
            width: 48,
            decoration: BoxDecoration(
              color: Color.alphaBlend(tone.withValues(alpha: c.dark ? .35 : .16), c.paper),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: tone.withValues(alpha: .45)),
            ),
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(children: [
              SubjectIcon(subject, size: 16, color: tone),
              const SizedBox(height: 8),
              Expanded(
                child: RotatedBox(
                  quarterTurns: 1,
                  child: Text(shortSubject(subject),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: PPType.body(context, size: 13, weight: FontWeight.w600, color: c.ink)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _RibbonPainter extends CustomPainter {
  final Color color;
  _RibbonPainter(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(size.width / 2, size.height - 6)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(p, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_RibbonPainter old) => old.color != color;
}

/// Ruled-paper card that resumes the last unfinished note.
class _PickupCard extends StatelessWidget {
  final _ShelfNote info;
  final VoidCallback onOpen;
  const _PickupCard({required this.info, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final lp = asInt(info.read!['last_page'], 1);
    final pc = info.pc < 1 ? 1 : info.pc;
    final left = ((pc - lp + 1) * 1.3).round().clamp(1, 999);
    final pct = ((lp - 1).clamp(0, pc) / pc).toDouble();
    return Semantics(
      button: true,
      label: 'Continue reading ${info.code} ${info.title} at page $lp of $pc',
      excludeSemantics: true,
      child: Material(
        color: c.paper,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: c.line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: CustomPaint(
            painter: _RuledPainter(c.line, c.accent.withValues(alpha: 0.35)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(36, 11, 12, 11),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      MonoLabel('Page $lp of $pc · ${left}m left', color: c.accent, size: 10, maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 3),
                      Text(
                        [info.code, info.title].where((e) => e.isNotEmpty).join(' '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.25),
                      ),
                    ]),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(color: c.ink, borderRadius: BorderRadius.circular(10)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text('Resume', style: PPType.body(context, size: 12.5, weight: FontWeight.w600, color: c.bg, height: 1)),
                      const SizedBox(width: 4),
                      PPIcon('arrow-right', size: 14, color: c.bg),
                    ]),
                  ),
                ]),
                const SizedBox(height: 8),
                AccentBar(pct),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _RuledPainter extends CustomPainter {
  final Color rule;
  final Color margin;
  _RuledPainter(this.rule, this.margin);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = rule.withValues(alpha: 0.7)
      ..strokeWidth = 1;
    for (var y = 34.0; y < size.height; y += 26) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
    canvas.drawLine(const Offset(28, 0), Offset(28, size.height), Paint()
      ..color = margin
      ..strokeWidth = 1.2);
    final hole = Paint()..color = rule;
    for (final f in const [0.22, 0.5, 0.78]) {
      canvas.drawCircle(Offset(14, size.height * f), 4.5, hole);
    }
  }

  @override
  bool shouldRepaint(_RuledPainter old) => old.rule != rule || old.margin != margin;
}

class _ReadNextCard extends StatelessWidget {
  final String kicker;
  final _ShelfNote info;
  final VoidCallback onOpen;
  const _ReadNextCard({required this.kicker, required this.info, required this.onOpen});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return PPCard(
      radius: 13,
      padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
      onTap: onOpen,
      child: SizedBox(
        height: 62 + (MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0) - 1) * 52,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          MonoLabel(kicker, size: 10, maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(
                child: Text([info.code, info.title].where((e) => e.isNotEmpty).join(' '),
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13.5, weight: FontWeight.w600, height: 1.25)),
              ),
              const SizedBox(width: 6),
              PPIcon('arrow-right', size: 16, color: c.ink),
            ]),
          ),
        ]),
      ),
    );
  }
}


/// Faint ruled lines on a notebook cover.
class _LinesPainter extends CustomPainter {
  final Color color;
  _LinesPainter(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var y = 14.0; y < size.height; y += 14) {
      canvas.drawLine(Offset(10, y), Offset(size.width, y), p);
    }
  }

  @override
  bool shouldRepaint(_LinesPainter old) => old.color != color;
}

/// Subject chip with the subject's thumbnail.
class _SubjectChip extends StatelessWidget {
  final String subject;
  final bool selected;
  final VoidCallback onTap;
  const _SubjectChip({required this.subject, required this.selected, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: shortSubject(subject),
      excludeSemantics: true,
      child: Material(
        color: c.paper,
        shape: StadiumBorder(side: BorderSide(color: selected ? c.ink : c.line, width: selected ? 2 : 1)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(5, 4, 14, 4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              SubjectThumb(subject, size: 30, radius: 15),
              const SizedBox(width: 7),
              Text(shortSubject(subject), style: PPType.body(context, size: 14, weight: selected ? FontWeight.w600 : FontWeight.w500, height: 1.1)),
            ]),
          ),
        ),
      ),
    );
  }
}
