import 'package:flutter/material.dart';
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
import 'note_reader.dart';

/// Revision notes library: subject tabs, then the syllabus as a ruled index.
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
  final Set<String> _open = {};
  Set<int> offline = {};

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
            final mine = (s.user?.subjects ?? []).map((e) => e.subject).toSet();
            final subs = _subjects();
            if (subject.isEmpty || !subs.contains(subject)) {
              subject = subs.firstWhere((x) => mine.contains(x), orElse: () => subs.isEmpty ? '' : subs.first);
            }
          });
        }
      }
    }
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
        final mine = (s.user?.subjects ?? []).map((e) => e.subject).toSet();
        final subs = _subjects();
        if (subject.isEmpty || !subs.contains(subject)) {
          subject = subs.firstWhere((x) => mine.contains(x), orElse: () => subs.isEmpty ? '' : subs.first);
        }
        loading = false;
      });
      _scanOffline();
    } on ApiException catch (e) {
      if (notes.isEmpty) {
        final vn = await s.store.readVaultNotes();
        if (vn.isNotEmpty && mounted) {
          setState(() {
            notes = vn.map((m) => Note(m)).toList();
            final mine = (s.user?.subjects ?? []).map((x) => x.subject).toSet();
            final subs = _subjects();
            if (subject.isEmpty || !subs.contains(subject)) {
              subject = subs.firstWhere((x) => mine.contains(x), orElse: () => subs.isEmpty ? '' : subs.first);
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

  Future<void> _scanOffline() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final ids = <int>{};
      await for (final f in dir.list()) {
        final m = RegExp(r'pp_note_(\d+)\.pdf$').firstMatch(f.path);
        if (m != null) ids.add(int.parse(m.group(1)!));
      }
      if (mounted) setState(() => offline = ids);
    } catch (_) {}
  }

  List<String> _subjects() {
    final seen = <String>{};
    for (final n in notes) {
      if (n.subject.isNotEmpty) seen.add(n.subject);
    }
    return seen.toList();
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

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final s = context.watch<AppState>();
    final nav = context.watch<NavController>();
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
    final subs = _subjects();
    final mine = (s.user?.subjects ?? []).map((e) => e.subject).toSet();
    final filteredSubs = myOnly && mine.isNotEmpty ? subs.where((x) => mine.contains(x)).toList() : subs;
    final activeSubs = filteredSubs.isNotEmpty ? filteredSubs : subs;
    final shown = notes.where((n) {
      if (subject.isNotEmpty && n.subject != subject) return false;
      if (level.isNotEmpty && n.level.isNotEmpty && n.level.toUpperCase() != level) return false;
      if (search.isEmpty) return true;
      final q = search.toLowerCase();
      return n.title.toLowerCase().contains(q) || n.topic.toLowerCase().contains(q) || n.code.toLowerCase().contains(q);
    }).toList();
    final groups = <String, List<Note>>{};
    for (final n in shown) {
      groups.putIfAbsent(n.unit.isNotEmpty ? n.unit : 'Notes', () => []).add(n);
    }
    // Searching opens every unit.
    final openAll = search.isNotEmpty;
    final last = s.lastNote;
    final wide = MediaQuery.of(context).size.width >= 700;

    return PageBody(
      maxWidth: 780,
      onRefresh: _load,
      padding: EdgeInsets.fromLTRB(wide ? 36 : 20, wide ? 28 : 18, wide ? 36 : 20, 32),
      children: [
        const PageTitle('Notes'),
        const SizedBox(height: 14),
        TextField(
          decoration: ppInput(context, hint: 'Search notes', prefix: Padding(padding: const EdgeInsets.all(12), child: PPIcon('search', size: 18, color: c.muted))).copyWith(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.line)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.line)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.ink, width: 1.4)),
          ),
          onChanged: (v) => setState(() => search = v.trim()),
        ),
        const SizedBox(height: 12),
        if (activeSubs.isNotEmpty)
          wide
              ? Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (mine.isNotEmpty)
                      PPChip(myOnly ? 'My subjects' : 'All IB', selected: !myOnly, onTap: () => setState(() => myOnly = !myOnly)),
                    for (final sj in activeSubs)
                      PPChip(shortSubject(sj), selected: sj == subject, onTap: () => setState(() => subject = sj)),
                    for (final lv in const ['HL', 'SL'])
                      PPChip(lv, selected: level == lv, onTap: () => setState(() => level = level == lv ? '' : lv)),
                  ],
                )
              : SizedBox(
                  height: 38,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      if (mine.isNotEmpty) ...[
                        PPChip(myOnly ? 'My subjects' : 'All IB', selected: !myOnly, onTap: () => setState(() => myOnly = !myOnly)),
                        const SizedBox(width: 8),
                      ],
                      for (final sj in activeSubs) ...[
                        PPChip(shortSubject(sj), selected: sj == subject, onTap: () => setState(() => subject = sj)),
                        const SizedBox(width: 8),
                      ],
                      for (final lv in const ['HL', 'SL']) ...[
                        PPChip(lv, selected: level == lv, onTap: () => setState(() => level = level == lv ? '' : lv)),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
        const SizedBox(height: 16),
        if (last.isNotEmpty && search.isEmpty) ...[
          _continueCard(context, c, last),
          const SizedBox(height: 14),
        ],
        if (loading && notes.isEmpty) const LoadingView(),
        if (error != null && notes.isEmpty) MessageView(title: 'Couldn\'t load notes', body: error, actionLabel: 'Try again', onAction: _load),
        if (!loading && error == null && shown.isEmpty) const MessageView(title: 'No notes here yet'),
        for (final entry in groups.entries) ...[
          _unit(context, c, nav, entry.key, entry.value, openAll || _open.contains(entry.key)),
          const SizedBox(height: 10),
        ],
      ],
    );
  }

  Widget _continueCard(BuildContext context, PPColors c, Map<String, dynamic> last) {
    final page = asInt(last['page']);
    final pages = asInt(last['pages']);
    return Material(
      color: c.surface2,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          final raw = asMap(last['raw']);
          if (raw.isNotEmpty) {
            _openNote(Note(raw));
          } else {
            for (final n in notes) {
              if (n.id == asInt(last['id'])) _openNote(n);
            }
          }
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(children: [
            Container(
              width: 38,
              height: 46,
              padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(4), boxShadow: [
                BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 2, offset: const Offset(0, 1)),
              ]),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(height: 3, width: 20, color: const Color(0xFFD4D0C7)),
                const SizedBox(height: 3),
                Container(height: 3, color: const Color(0xFFE7E4DD)),
                const SizedBox(height: 3),
                Container(height: 3, width: 16, color: c.accent.withValues(alpha: 0.6)),
              ]),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const MonoLabel('Continue reading', size: 10),
                const SizedBox(height: 2),
                Text(asStr(last['title']), maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.3)),
                if (pages > 0) Text('Page $page of $pages', style: PPType.body(context, size: 12, color: c.muted, height: 1.3)),
              ]),
            ),
            PPIcon('chev-right', size: 20, color: c.ink),
          ]),
        ),
      ),
    );
  }

  Widget _unit(BuildContext context, PPColors c, NavController nav, String name, List<Note> items, bool open) {
    final codeMatch = RegExp(r'^([A-Z]+\d+(\.\d+)?)').firstMatch(items.first.code);
    final unitCode = codeMatch == null ? '' : codeMatch.group(1)!.split('.').first;
    return PPCard(
      radius: 16,
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          button: true,
          expanded: open,
          child: InkWell(
            onTap: () => setState(() => _open.contains(name) ? _open.remove(name) : _open.add(name)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
              child: Row(children: [
                if (unitCode.isNotEmpty) SizedBox(width: 32, child: MonoLabel(unitCode)),
                Expanded(child: Text(name, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.3))),
                Text('${items.length}', style: PPType.body(context, size: 13, color: c.muted)),
                const SizedBox(width: 6),
                PPIcon(open ? 'chev-down' : 'chev-right', size: 16, color: c.muted),
              ]),
            ),
          ),
        ),
        if (open)
          for (final n in items)
            InkWell(
              onTap: () => _openNote(n),
              child: Container(
                padding: EdgeInsets.fromLTRB(unitCode.isNotEmpty ? 48 : 16, 10, 4, 10),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(n.title, style: PPType.body(context, size: 15, height: 1.3)),
                      Text('${n.level.isNotEmpty ? '${n.level} · ' : ''}${n.hasPdf ? 'PDF' : 'Text'}',
                          style: PPType.body(context, size: 12, color: c.muted, height: 1.3)),
                    ]),
                  ),
                  if (offline.contains(n.id)) Semantics(label: 'Saved offline', child: PPIcon('download', size: 16, color: c.accent)),
                  IconButton(
                    tooltip: 'Practise ${n.topic}',
                    onPressed: () => nav.openBank(BankRequest(subject: n.subject, topic: n.topic)),
                    icon: PPIcon('bank', size: 18, color: c.muted),
                  ),
                ]),
              ),
            ),
      ]),
    );
  }
}
