import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../core/api.dart';
import '../core/class_room.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/app_tour.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/subject_art.dart';
import '../widgets/web_ui.dart';
import 'homework_screen.dart';
import 'packs_screen.dart' show LocalPdfViewerScreen;

/// Opens the Class tab from any page; with [setHomework] on the form that makes homework of the pack.
void openClass(BuildContext context, {bool setHomework = false}) {
  final nav = AppTourController.instance.nav;
  Navigator.of(context).popUntil((r) => r.isFirst);
  nav?.openClass(setHomework: setHomework);
}

Future<String?> askClassText(BuildContext context, {required String title, required String initial, int max = 80, String yes = 'Rename'}) async {
  var text = initial;
  final out = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: PPColors.of(ctx).bg,
      surfaceTintColor: Colors.transparent,
      title: Text(title, style: PPType.display(ctx, size: 20, weight: FontWeight.w600)),
      content: TextFormField(initialValue: initial, autofocus: true, maxLength: max, onChanged: (v) => text = v, decoration: ppInput(ctx)),
      actions: [
        PPButton('Cancel', kind: BtnKind.ghost, onPressed: () => Navigator.pop(ctx)),
        PPButton(yes, kind: BtnKind.primary, onPressed: () => Navigator.pop(ctx, text.trim())),
      ],
    ),
  );
  return out == null || out.isEmpty ? null : out;
}

enum _View { home, room, join, people, set }

/// The Class tab: homework, files and marking.
class ClassScreen extends StatefulWidget {
  const ClassScreen({super.key});
  @override
  State<ClassScreen> createState() => _ClassScreenState();
}

class _ClassScreenState extends State<ClassScreen> {
  List<Map<String, dynamic>>? _list;
  Map<String, dynamic>? _room;
  Map<String, dynamic>? _home; // every class on one page; only for people in more than one
  Map<String, dynamic>? _people;
  List<String> _subjects = const [];
  bool _mayMake = false;
  bool _busy = false;
  int _seenVisit = -1;
  bool _old = false; // shown from this phone, without a connection
  String _error = '';
  _View _view = _View.room;
  final _code = TextEditingController();
  final _name = TextEditingController();
  String _subject = '';

  final _title = TextEditingController();
  DateTime? _day;
  TimeOfDay _time = const TimeOfDay(hour: 18, minute: 0);
  final Map<int, TextEditingController> _marks = {};
  String _setError = '';

  AppState get s => context.read<AppState>();
  Api get api => s.api;
  String get _cid => asStr(_room?['id']);
  String get _base => '/api/classes/$_cid';
  bool get _teacher => _room?['role'] == 'teacher';

  /// The page behind Back: all classes, or the class itself when there is only one.
  _View get _root => _home == null ? _View.room : _View.home;
  _View get _behind => _view == _View.people || _view == _View.set ? _View.room : _root;

  /// The tab was opened: news from the class, and the homework form if a pack asked for it.
  Future<void> _opened(bool setHomework) async {
    await _load(_cid);
    if (!mounted || !setHomework || _room == null) return;
    if (!_teacher) {
      final mine = _list!.where((c) => c['role'] == 'teacher').firstOrNull;
      if (mine == null) return;
      await _load(asStr(mine['id']));
    }
    if (mounted && _teacher) setState(() => _view = _View.set);
  }

  @override
  void dispose() {
    for (final c in [_code, _name, _title, ..._marks.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load([String id = '']) async {
    final app = s;
    try {
      final d = asMap(await api.get('/api/classes'));
      final list = asList(d['classes']).map(asMap).toList();
      final last = asStr(await app.store.readJson('class_last'));
      final pick = list.where((c) => c['id'] == id).firstOrNull ?? list.where((c) => c['id'] == last).firstOrNull ?? list.firstOrNull;
      final got = await Future.wait<Map<String, dynamic>?>([
        if (pick == null) Future.value() else api.get('/api/classes/${pick['id']}/room').then(asMap),
        if (list.length < 2) Future.value() else _loadHome(),
      ]);
      final room = got[0], home = got[1];
      final first = _list == null;
      if (pick != null) unawaited(app.store.writeJson('class_last', asStr(pick['id'])));
      unawaited(app.store.writeJson('class_page', {'list': list, 'room': room, 'home': home}));
      if (!mounted) return;
      setState(() {
        _list = list;
        _room = room;
        _home = home;
        if (home != null && first && _view == _View.room) _view = _View.home;
        if (home == null && _view == _View.home) _view = _View.room;
        _mayMake = asBool(d['may_make']);
        _error = '';
        _old = false;
      });
      if (_mayMake) unawaited(_loadSubjects());
      unawaited(app.loadClassInfo());
      if (app.user != null) unawaited(HomeworkDrafts.send(api, app.user!.id));
    } on ApiException catch (e) {
      final kept = _room == null ? asMap(await app.store.readJson('class_page')) : const <String, dynamic>{};
      if (!mounted) return;
      if (e.offline && kept['room'] is Map) {
        setState(() {
          _list = asList(kept['list']).map(asMap).toList();
          _room = asMap(kept['room']);
          _home = kept['home'] is Map ? asMap(kept['home']) : null;
          if (_home != null && _view == _View.room) _view = _View.home;
          _old = true;
        });
      } else if (_room == null) {
        setState(() => _error = e.message);
      } else {
        toast(context, e.message);
      }
    }
  }

  /// A server without this page leaves the class itself in front.
  Future<Map<String, dynamic>?> _loadHome() async {
    try {
      return asMap(await api.get('/api/classes/home'));
    } on ApiException catch (e) {
      if (e.offline) rethrow;
      return null;
    }
  }

  Future<void> _openRoom(String cid) async {
    if (_old && cid != _cid) {
      toast(context, 'This class opens when you are online.');
      return;
    }
    if (cid != _cid) await _do(() => _load(cid));
    if (mounted && _cid == cid) _show(_View.room);
  }

  Future<void> _loadSubjects() async {
    if (_subjects.isNotEmpty) return;
    try {
      final b = asMap(await api.get('/api/bootstrap'));
      if (mounted) setState(() => _subjects = asList(b['subject_choices']).map((e) => '$e').toList()..sort());
    } catch (_) {}
  }

  /// Runs one change; its problem is said, and buttons wait meanwhile.
  Future<bool> _do(Future<void> Function() work) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      await work();
      return true;
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _show(_View v) => setState(() => _view = v);

  @override
  Widget build(BuildContext context) {
    context.select<AppState, String>((a) => a.packIds);
    final nav = context.watch<NavController>();
    final open = nav.index == NavController.classTab;
    if (open && nav.visit != _seenVisit) {
      _seenVisit = nav.visit;
      final setHomework = nav.takeSetHomework();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _opened(setHomework);
      });
    }
    final name = asStr(_room?['name']);
    final body = _error.isNotEmpty
        ? [MessageView(title: "Couldn't load the class", body: _error, actionLabel: 'Try again', onAction: _load)]
        : _list == null
            ? const <Widget>[LoadingView()]
            : _room == null || _view == _View.join
                ? _joinView()
                : switch (_view) {
                    _View.home => _homeView(),
                    _View.people => _peopleView(),
                    _View.set => _setView(),
                    _ => _roomView(),
                  };
    final inner = _room != null && _view != _root;
    return PopScope(
      canPop: !(open && inner), // every tab stays mounted
      onPopInvokedWithResult: (did, _) {
        if (!did) _show(_behind);
      },
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(children: [
            if (inner) Padding(padding: const EdgeInsets.fromLTRB(18, 10, 18, 4), child: BackBar(_behind == _View.home ? 'Classes' : name, onBack: () => _show(_behind))),
            Expanded(child: RefreshIndicator(
          onRefresh: () => _load(_cid),
          child: ListView(
            key: ValueKey(_view),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(18, 14, 18, 40 + MediaQuery.paddingOf(context).bottom),
            children: [
              if (_old) ...[Text('No connection. This is how the class was last time.', style: PPType.body(context, size: 14, color: PPColors.of(context).muted)), const SizedBox(height: 10)],
              ...body,
            ],
          ),
            )),
          ]),
        ),
      ),
    );
  }

  TextStyle _dim() => PPType.body(context, size: 14, color: PPColors.of(context).muted, height: 1.4);
  Widget _h2(String t) => Semantics(header: true, child: Text(t, style: PPType.display(context, size: 21, weight: FontWeight.w600)));
  Widget _card(List<Widget> children) => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: PPCard(padding: const EdgeInsets.fromLTRB(18, 16, 18, 16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
      );
  Widget _left(Widget w) => Align(alignment: Alignment.centerLeft, child: w);

  // ---- no class yet ----
  List<Widget> _joinView() => [
        SettingsTitle(_room == null ? 'Class' : 'Another class'),
        _card([
          _h2('Join a class'),
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [LengthLimitingTextInputFormatter(12)],
            decoration: ppInput(context, label: 'Class code', hint: '7 letters and numbers'),
            onSubmitted: (_) => _join(),
          ),
          const SizedBox(height: 12),
          _left(PPButton('Join class', kind: BtnKind.primary, busy: _busy, onPressed: _join)),
        ]),
        if (_mayMake)
          _card([
            _h2('Make a class'),
            const SizedBox(height: 12),
            TextField(controller: _name, inputFormatters: [LengthLimitingTextInputFormatter(60)], decoration: ppInput(context, label: 'Name', hint: 'DP1 Physics HL')),
            const SizedBox(height: 10),
            _subjectField(_subject, (v) => setState(() => _subject = v)),
            const SizedBox(height: 12),
            _left(PPButton('Make class', kind: BtnKind.primary, busy: _busy, onPressed: _make)),
          ])
        else ...[
          const SizedBox(height: 14),
          Text('Classes are made by teachers whose account has been approved.', style: _dim()),
        ],
      ];

  Widget _subjectField(String now, ValueChanged<String> onPick) => PPPickerField(
        label: 'Subject',
        placeholder: now.isEmpty ? 'No subject' : now,
        selectedCount: now.isEmpty ? 0 : 1,
        onClear: now.isEmpty ? null : () => onPick(''),
        onTap: () async {
          final r = await showSearchablePickerSheet(
            context: context,
            title: 'Subject',
            multiSelect: false,
            initialSelected: {if (now.isNotEmpty) now},
            options: [for (final x in {..._subjects, if (now.isNotEmpty) now}) PPPickerOption(id: x, label: x)],
          );
          if (r != null && r.isNotEmpty) onPick(r.first);
        },
      );

  Future<void> _enter(Future<dynamic> Function() ask, String Function(Map<String, dynamic>) said) async {
    FocusScope.of(context).unfocus();
    await _do(() async {
      final k = asMap(await ask());
      if (!mounted) return;
      _view = _View.room;
      await _load(asStr(k['id']));
      _code.clear();
      _name.clear();
      if (mounted) toast(context, said(k));
    });
  }

  void _join() {
    if (_code.text.trim().isEmpty) return;
    _enter(() => api.post('/api/classes/join', {'code': _code.text.trim()}), (k) => 'You are in ${asStr(k['name'])}');
  }

  void _make() {
    if (_name.text.trim().isEmpty) {
      toast(context, 'Give the class a name.');
      return;
    }
    _enter(() => api.post('/api/classes', {'name': _name.text.trim(), 'subject': _subject}), (_) => 'Class made. Send your students the invitation link.');
  }

  // ---- every class ----
  List<Widget> _homeView() {
    final c = PPColors.of(context), h = _home!;
    List<Map<String, dynamic>> of(String key) => asList(h[key]).map(asMap).toList();
    final classes = of('classes');
    final live = classes.where((k) => k['live'] == true || k['live'] is Map).toList();
    Widget box(String title, List<Widget> rows) => _card([
          _h2(title),
          const SizedBox(height: 4),
          for (var i = 0; i < rows.length; i++) ...[if (i > 0) Divider(height: 1, color: c.line), rows[i]],
        ]);
    Widget row(Map<String, dynamic> r, {String more = '', String state = '', bool hot = false, String button = '', bool due = true}) => _homeRow(
          title: asStr(r['title']),
          lines: [due ? '${asStr(r['class'])} · ${dueLine(asStr(r['due']))}' : asStr(r['class']), if (more.isNotEmpty) more],
          state: state,
          hot: hot,
          button: button,
          onTap: () => _openWork(asStr(r['id']), cid: asStr(r['cid']), className: asStr(r['class'])),
        );
    final lists = [
      if (live.isNotEmpty)
        box('Live now', [
          for (final k in live) _homeRow(title: asStr(k['name']), lines: const ['A lesson is going on'], button: 'Open', onTap: () => _openRoom(asStr(k['id']))),
        ]),
      if (of('to_mark').isNotEmpty) box('To mark', [for (final r in of('to_mark')) row(r, state: '${asInt(r['answers'])} to mark', hot: true, button: 'Mark')]),
      if (of('todo').isNotEmpty)
        box('To do', [
          for (final r in of('todo')) row(r, state: '${asInt(r['done'])} of ${asInt(r['count'])} answered', button: asInt(r['done']) > 0 ? 'Continue' : 'Start'),
        ]),
      if (of('closing').isNotEmpty) box('Handing in', [for (final r in of('closing')) row(r, more: _handing(r))]),
      if (of('marked').isNotEmpty) box('Marks are in', [for (final r in of('marked')) row(r, due: false, state: '${asInt(r['score'])} of ${asInt(r['total'])}')]),
    ];
    return [
      const SettingsTitle('Classes'),
      const SizedBox(height: 14),
      LayoutBuilder(builder: (context, box) {
        final two = box.maxWidth >= 560, w = two ? (box.maxWidth - 14) / 2 : box.maxWidth;
        return Wrap(spacing: 14, runSpacing: 14, children: [for (final k in classes) SizedBox(width: w, child: _tile(k))]);
      }),
      if (lists.isEmpty) _card([Text('Nothing is waiting in your classes.', style: PPType.body(context, size: 15, color: c.ink2))]) else ...lists,
      const SizedBox(height: 16),
      _left(LinkText(_mayMake ? 'Join or make a class' : 'Join another class', onTap: () => _show(_View.join))),
    ];
  }

  String _handing(Map<String, dynamic> r) {
    final missing = asList(r['missing']).map((e) => '$e').toList(), more = asInt(r['more']);
    return '${asInt(r['handed'])} of ${asInt(r['of'])} handed in${missing.isEmpty ? '' : '. Not yet: ${missing.join(', ')}${more > 0 ? ' and $more more' : ''}'}';
  }

  Widget _tile(Map<String, dynamic> k) {
    final c = PPColors.of(context);
    final teacher = k['role'] == 'teacher', live = k['live'] == true || k['live'] is Map, waiting = asInt(k['waiting']);
    final next = k['next'] is Map ? asMap(k['next']) : null;
    return PPCard(
      padding: EdgeInsets.zero,
      onTap: () => _openRoom(asStr(k['id'])),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SubjectBanner(subject: asStr(k['subject'], asStr(k['name'])), height: 84),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(asStr(k['name']), style: PPType.display(context, size: 19, weight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(teacher ? many(asInt(k['students']), 'student') : asStr(k['teacher']), style: _dim()),
            Text(next != null ? 'Next: ${asStr(next['title'])}, ${classDayTime(asStr(next['due']))}' : asInt(k['homework']) > 0 ? 'Nothing due' : 'No homework yet', style: _dim()),
            const SizedBox(height: 2),
            Text(live ? 'Live now' : waiting > 0 ? '$waiting ${teacher ? 'to mark' : 'to do'}' : 'Up to date',
                style: live || waiting > 0 ? PPType.body(context, size: 14, weight: FontWeight.w700, color: c.accent, height: 1.4) : _dim()),
          ]),
        ),
      ]),
    );
  }

  Widget _homeRow({required String title, required List<String> lines, String state = '', bool hot = false, String button = '', required VoidCallback onTap}) {
    final c = PPColors.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3)),
              for (final l in lines) Text(l, style: _dim()),
              if (state.isNotEmpty) Text(state, style: PPType.body(context, size: 14, weight: FontWeight.w600, color: hot ? c.accent : c.ink2, height: 1.4)),
            ]),
          ),
          const SizedBox(width: 10),
          if (button.isEmpty) PPIcon('chev-right', size: 18, color: c.muted) else PPButton(button, height: 40, onPressed: onTap),
        ]),
      ),
    );
  }

  // ---- one class ----
  List<Widget> _roomView() {
    final c = PPColors.of(context);
    final k = _room!;
    final work = asList(k['homework']).map(asMap).toList();
    final files = asList(k['files']).map(asMap).toList();
    final again = asList(k['again']).map(asMap).toList();
    final subject = asStr(k['subject'], asStr(k['name']));
    return [
      SettingsTitle(asStr(k['name'])),
      if (_home == null && _list!.length > 1) ...[
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final x in _list!) PPChip(asStr(x['name']), selected: x['id'] == k['id'], onTap: () => _do(() => _load(asStr(x['id'])))),
        ]),
      ],
      if (_teacher) ...[
        const SizedBox(height: 12),
        Wrap(spacing: 10, runSpacing: 8, children: [
          PPButton('Set homework', kind: BtnKind.primary, onPressed: () => _show(_View.set)),
          PPButton('Students and settings', onPressed: _openPeople),
        ]),
      ],
      Padding(
        padding: const EdgeInsets.only(top: 14),
        child: PPCard(
          padding: EdgeInsets.zero,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SubjectBanner(subject: subject, height: 76),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _h2('Homework'),
                const SizedBox(height: 4),
                if (work.isEmpty) Text(_teacher ? 'No homework yet. Put questions in a pack, then set the pack as homework.' : 'No homework at the moment.', style: _dim()),
                for (var i = 0; i < work.length; i++) ...[if (i > 0) Divider(height: 1, color: c.line), _workRow(work[i])],
              ]),
            ),
          ]),
        ),
      ),
      _card([
        HeadRow(_h2('Files'), [if (_teacher) PPButton('Add a PDF', height: 40, busy: _busy, onPressed: _addFile)]),
        const SizedBox(height: 4),
        if (files.isEmpty) Text(_teacher ? 'Add the PDFs you teach from. Everyone in the class can open them.' : 'Your teacher has not added files yet.', style: _dim()),
        for (var i = 0; i < files.length; i++) ...[if (i > 0) Divider(height: 1, color: c.line), _fileRow(files[i])],
      ]),
      if (_teacher) ...[
        if (!asBool(k['school']))
          _card([
            _h2('Class code'),
            const SizedBox(height: 6),
            SelectableText(asStr(k['code']), style: PPType.mono(context, size: 24, weight: FontWeight.w600).copyWith(letterSpacing: 3)),
            Text(asBool(k['open']) ? '${many(asInt(k['students']), 'student')} joined' : 'Joining is closed', style: _dim()),
            const SizedBox(height: 10),
            _left(PPButton('Copy invitation link', onPressed: _invite)),
          ]),
        if (again.isNotEmpty)
          _card([
            _h2('Go over again'),
            const SizedBox(height: 4),
            for (final a in again)
              InkWell(
                onTap: () => _openWork(asStr(a['work']), question: asInt(a['n'])),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Expanded(child: Text('${asStr(a['title'])}, question ${asInt(a['n']) + 1}', style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.3))),
                      const SizedBox(width: 10),
                      Text('${a['average']} of ${asInt(a['of'])}', style: _dim()),
                    ]),
                    const SizedBox(height: 6),
                    AccentBar(asDoubleOrNull(a['share']) ?? 0),
                  ]),
                ),
              ),
            Text('The class got less than half of these marks.', style: _dim()),
          ]),
      ] else ...[
        if (asStr(k['teacher']).isNotEmpty)
          _card([
            _h2('Teacher'),
            const SizedBox(height: 4),
            Text(asStr(k['teacher']), style: PPType.body(context, size: 16)),
            const SizedBox(height: 4),
            Text('Your teacher sees the homework you hand in, not your own practice.', style: _dim()),
          ]),
        if (_home == null || !asBool(k['school'])) ...[
          const SizedBox(height: 14),
          Wrap(spacing: 20, runSpacing: 6, children: [
            if (_home == null) LinkText('Join another class', onTap: () => _show(_View.join)),
            if (!asBool(k['school'])) LinkText('Leave this class', strong: false, onTap: _leave),
          ]),
        ],
      ],
    ];
  }

  Widget _workRow(Map<String, dynamic> h) {
    final c = PPColors.of(context);
    final due = asStr(h['due']);
    final handed = asStr(h['handed']).isNotEmpty;
    final (String state, bool hot) = _teacher
        ? (
            '${asInt(h['handed'])} of ${asInt(h['of'])} handed in${asInt(h['to_mark']) > 0 ? ', ${asInt(h['to_mark'])} to mark' : asInt(h['handed']) > 0 ? ', marked' : ''}',
            asInt(h['to_mark']) > 0
          )
        : !handed
            ? (classDue(due) ? ('Not handed in', true) : ('${asInt(h['done'])} of ${asInt(h['count'])} done', false))
            : h['score'] != null
                ? ('${asInt(h['score'])} of ${asInt(h['total'])}', false)
                : (asInt(h['waiting']) > 0 ? 'Waiting for marks' : asBool(h['late']) ? 'Handed in late' : 'Handed in', false);
    return InkWell(
      onTap: () => _openWork(asStr(h['id'])),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(asStr(h['title']), style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3)),
              Text('${dueLine(due)} · ${many(asInt(h['count']), 'question')}', style: _dim()),
              Text(state, style: PPType.body(context, size: 14, weight: FontWeight.w600, color: hot ? c.accent : c.ink2, height: 1.4)),
            ]),
          ),
          const SizedBox(width: 8),
          PPIcon('chev-right', size: 18, color: c.muted),
        ]),
      ),
    );
  }

  static String _size(int b) => b < 1048576 ? '${(b / 1024).round().clamp(1, 1024)} KB' : '${(b / 1048576).toStringAsFixed(1)} MB';

  Widget _fileRow(Map<String, dynamic> f) => Row(children: [
        Expanded(
          child: InkWell(
            onTap: () => _openFile(f),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(asStr(f['title']), style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3)),
                Text('PDF, ${_size(asInt(f['size']))} · ${classDay(asStr(f['at']))}', style: _dim()),
              ]),
            ),
          ),
        ),
        if (_teacher)
          PopupMenuButton<String>(
            tooltip: 'Rename or delete',
            icon: PPIcon('more', size: 20, color: PPColors.of(context).ink2),
            onSelected: (v) => v == 'rename' ? _renameFile(f) : _deleteFile(f),
            itemBuilder: (_) => const [PopupMenuItem(value: 'rename', child: Text('Rename')), PopupMenuItem(value: 'delete', child: Text('Delete'))],
          ),
      ]);

  Future<void> _openWork(String wid, {int? question, String? cid, String? className}) async {
    if (_old) {
      toast(context, 'Homework opens when you are online.');
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => HomeworkScreen(cid: cid ?? _cid, wid: wid, className: className ?? asStr(_room!['name']), question: question)));
    if (mounted) await _load(_cid);
  }

  Future<void> _openFile(Map<String, dynamic> f) => _do(() async {
        final id = asStr(f['id']);
        final file = await s.store.classFile(id);
        if (!await file.exists()) {
          final bytes = await api.bytes('$_base/files/$id', expectPdf: true);
          final part = File('${file.path}.part');
          await part.writeAsBytes(bytes, flush: true);
          await part.rename(file.path);
        }
        if (mounted) unawaited(Navigator.of(context).push(MaterialPageRoute(builder: (_) => LocalPdfViewerScreen(title: asStr(f['title']), path: file.path))));
      });

  Future<void> _addFile() async {
    final XFile? f;
    try {
      f = await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'PDF', extensions: ['pdf'], mimeTypes: ['application/pdf'])]);
    } catch (_) {
      if (mounted) toast(context, "This phone couldn't open the file list.");
      return;
    }
    if (f == null || !mounted) return;
    final file = f;
    await _do(() async {
      if (await file.length() > 20 * 1048576) throw ApiException(400, 'This file is larger than 20 MB. Save it as a smaller PDF first.');
      final room = asMap(await api.upload('$_base/files', filename: file.name, bytes: await file.readAsBytes()));
      if (!mounted) return;
      setState(() => _room = room);
      toast(context, 'Added. Your class can open it now.');
    });
  }

  Future<void> _renameFile(Map<String, dynamic> f) async {
    final t = await askClassText(context, title: 'Name of the file', initial: asStr(f['title']), max: 120);
    if (t == null) return;
    await _do(() async {
      final room = asMap(await api.patch('$_base/files/${f['id']}', {'title': t}));
      if (mounted) setState(() => _room = room);
    });
  }

  Future<void> _deleteFile(Map<String, dynamic> f) async {
    if (!await ppAsk(context, title: 'Delete ${asStr(f['title'])}?', text: 'Your class can no longer open it.', yes: 'Delete', danger: true)) return;
    await _do(() async {
      final room = asMap(await api.delete('$_base/files/${f['id']}'));
      if (mounted) setState(() => _room = room);
    });
  }

  Future<void> _invite() async {
    final raw = (api.baseUrl.isEmpty ? kDefaultServer : api.baseUrl).replaceAll(RegExp(r'/+$'), '');
    final host = Uri.tryParse(raw)?.host.toLowerCase() ?? '';
    const serviceHosts = {
      'studylantern.net',
      'www.studylantern.net',
      'paperpilot.page',
      'www.paperpilot.page',
      'ibpaperpilot.onrender.com',
    };
    final site = serviceHosts.contains(host) ? 'https://studylantern.net' : raw;
    await Clipboard.setData(ClipboardData(text: '$site/?tab=class&code=${asStr(_room!['code'])}'));
    if (mounted) toast(context, 'Link copied. Students open it and join.');
  }

  Future<void> _after(String said) async {
    _view = _View.room;
    _room = null;
    _list = null;
    await _load();
    if (mounted) toast(context, said);
  }

  Future<void> _leave() async {
    if (!await ppAsk(context, title: 'Leave ${asStr(_room!['name'])}?', text: 'You no longer see its homework and files.', yes: 'Leave class', danger: true)) return;
    await _do(() async {
      await api.post('$_base/leave');
      if (mounted) await _after('You left the class');
    });
  }

  // ---- students and settings ----
  Future<void> _openPeople() async {
    _people = null;
    _show(_View.people);
    unawaited(_loadSubjects());
    try {
      final p = asMap(await api.get(_base));
      if (mounted) setState(() => _people = p);
    } on ApiException catch (e) {
      if (!mounted) return;
      toast(context, e.message);
      _show(_View.room);
    }
  }

  Future<void> _changePeople(Future<dynamic> Function() ask) => _do(() async {
        final p = asMap(await ask());
        if (!mounted) return;
        setState(() {
          _people = p;
          _room = {..._room!, 'name': p['name'], 'code': p['code'], 'open': p['open'], 'students': asList(p['people']).map(asMap).where((m) => m['role'] == 'student').length};
          _list = [for (final x in _list!) x['id'] == p['id'] ? {...x, 'name': p['name']} : x];
        });
      });

  Future<void> _member(Map<String, dynamic> m, String action) async {
    if (action == m['role']) return;
    final name = asStr(m['name']);
    if (action == 'remove' &&
        !await ppAsk(context, title: 'Take $name out of the class?', text: 'They no longer see its homework and files, and the code does not let them in again.', yes: 'Take out', danger: true)) {
      return;
    }
    if (!mounted) return;
    if (action == 'teacher' &&
        !await ppAsk(context, title: 'Make $name a teacher here?', text: 'Teachers of a class set homework, see all answers and can take students out.', yes: 'Make teacher')) {
      return;
    }
    await _changePeople(() => api.post('$_base/members/${m['id']}', {'action': action}));
  }

  List<Widget> _peopleView() {
    final c = PPColors.of(context);
    final p = _people;
    if (p == null) return const [SettingsTitle('Students and settings'), LoadingView()];
    final people = asList(p['people']).map(asMap).toList();
    final removed = asList(p['removed']).map(asMap).toList();
    final owner = asBool(_room!['owner']);
    return [
      const SettingsTitle('Students and settings'),
      _card([
        _h2(many(people.length, 'person', 'people')),
        if (people.isEmpty) Text('Nobody has joined yet. Send your students the invitation link.', style: _dim()),
        for (final m in people)
          Row(children: [
            Expanded(child: Text(asStr(m['name']), style: PPType.body(context, size: 16))),
            PopupMenuButton<String>(
              tooltip: 'What ${asStr(m['name'])} is in this class',
              onSelected: (v) => _member(m, v),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'student', child: Text('Student')),
                if (asBool(m['approved']) || m['role'] == 'teacher') const PopupMenuItem(value: 'teacher', child: Text('Teacher')),
                const PopupMenuItem(value: 'remove', child: Text('Take out')),
              ],
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(m['role'] == 'teacher' ? 'Teacher' : 'Student', style: _dim()),
                  const SizedBox(width: 4),
                  PPIcon('chev-down', size: 16, color: c.muted),
                ]),
              ),
            ),
          ]),
        for (final m in removed)
          Row(children: [
            Expanded(child: Text('${asStr(m['name'])}, taken out', style: _dim())),
            LinkText('Let in again', onTap: () => _changePeople(() => api.post('$_base/members/${m['id']}', {'action': 'student'}))),
          ]),
      ]),
      if (!asBool(_room?['school']))
        _card([
          _h2('Class code'),
          const SizedBox(height: 6),
          SelectableText(asStr(p['code']), style: PPType.mono(context, size: 24, weight: FontWeight.w600).copyWith(letterSpacing: 3)),
          const SizedBox(height: 10),
          Wrap(spacing: 10, runSpacing: 8, children: [
            PPButton('New code', onPressed: () async {
              if (await ppAsk(context, title: 'Make a new code?', text: 'The present code and link stop working. Students already in the class stay.', yes: 'New code')) {
                await _changePeople(() => api.patch(_base, {'new_code': true}));
              }
            }),
            PPButton(asBool(p['open']) ? 'Close joining' : 'Open joining', onPressed: () => _changePeople(() => api.patch(_base, {'open': !asBool(p['open'])}))),
          ]),
        ]),
      _card([
        _h2('Class'),
        const SizedBox(height: 10),
        _subjectField(asStr(_room!['subject']), (v) {
          _do(() async {
            await api.patch(_base, {'subject': v});
            if (mounted) setState(() => _room = {..._room!, 'subject': v});
          });
        }),
        if (!asBool(_room?['school']) || owner) ...[
          const SizedBox(height: 10),
          _left(PPButton('Rename', onPressed: () async {
            final t = await askClassText(context, title: 'Name of the class', initial: asStr(_room!['name']), max: 60);
            if (t != null) await _changePeople(() => api.patch(_base, {'name': t}));
          })),
        ],
      ]),
      const SizedBox(height: 14),
      Wrap(spacing: 20, runSpacing: 6, children: [
        LinkText('Make or join another class', onTap: () => _show(_View.join)),
        if (!asBool(_room?['school']))
          LinkText(owner ? 'Close this class for everyone' : 'Leave this class', strong: false, onTap: owner ? _shut : _leave),
      ]),
    ];
  }

  Future<void> _shut() async {
    if (!await ppAsk(context,
        title: 'Close ${asStr(_room!['name'])} for everyone?', text: 'Its homework, marks and files disappear for all students. This cannot be undone.', yes: 'Close class', danger: true)) {
      return;
    }
    await _do(() async {
      await api.delete(_base);
      if (mounted) await _after('The class is closed');
    });
  }

  // ---- set homework: the pack is the list of questions ----
  int _marksOf(Question q) => knownMarks(q) > 0 ? knownMarks(q) : int.tryParse(_marks[q.id]?.text.trim() ?? '') ?? 0;

  void _choose() {
    context.read<NavController>().goPractice(0);
  }

  List<Widget> _setView() {
    final c = PPColors.of(context);
    final items = s.packItems;
    if (items.isEmpty) {
      return [
        const SettingsTitle('Set homework'),
        _card([
          _h2('Choose the questions first'),
          const SizedBox(height: 6),
          Text('In Questions, add every question you want to your pack. Then come back here.', style: PPType.body(context, size: 15, height: 1.45)),
          const SizedBox(height: 12),
          _left(PPButton('Choose questions', kind: BtnKind.primary, onPressed: _choose)),
        ]),
      ];
    }
    final open = items.where((q) => knownMarks(q) == 0).length;
    final day = _day;
    return [
      const SettingsTitle('Set homework'),
      _card([
        TextField(controller: _title, inputFormatters: [LengthLimitingTextInputFormatter(80)], decoration: ppInput(context, label: 'Name')),
        const SizedBox(height: 12),
        Wrap(spacing: 10, runSpacing: 8, children: [
          PPButton(day == null ? 'Due day' : classDay(day.toIso8601String()), icon: 'calendar', onPressed: () async {
            final d = await pickDueDay(context, day);
            if (d != null && mounted) setState(() => _day = d);
          }),
          PPButton(timeText(_time), icon: 'timer', onPressed: () async {
            final t = await pickDueTime(context, _time);
            if (t != null && mounted) setState(() => _time = t);
          }),
        ]),
      ]),
      _card([
        HeadRow(_h2('${many(items.length, 'question')} from your pack'), [LinkText('Change questions', onTap: _choose)]),
        if (open > 0) ...[
          const SizedBox(height: 6),
          Text(open == 1 ? 'One question does not have its marks on the site. Type what is printed on it.' : '$open questions do not have their marks on the site. Type what is printed on them.', style: _dim()),
        ],
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) Divider(height: 1, color: c.line),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(children: [
              SizedBox(width: 28, child: Text('${i + 1}', style: PPType.mono(context, size: 13, color: c.muted))),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(questionName(items[i]), maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.3)),
                  Text([items[i].paper, items[i].session].where((x) => x.isNotEmpty).join(' · '), style: _dim()),
                ]),
              ),
              const SizedBox(width: 10),
              if (knownMarks(items[i]) > 0)
                Text(many(knownMarks(items[i]), 'mark'), style: _dim())
              else
                SizedBox(
                  width: 84,
                  child: TextField(
                    controller: _marks.putIfAbsent(items[i].id, TextEditingController.new),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(2)],
                    decoration: ppInput(context, label: 'Marks'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
            ]),
          ),
        ],
      ]),
      _card([
        Text('${many(items.fold(0, (n, q) => n + _marksOf(q)), 'mark')} in total', style: PPType.body(context, size: 16, weight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text('The site checks multiple choice. You mark the written answers.', style: _dim()),
        if (_setError.isNotEmpty) ...[const SizedBox(height: 8), Semantics(liveRegion: true, child: Text(_setError, style: PPType.body(context, size: 14.5, weight: FontWeight.w600, color: c.bad)))],
        const SizedBox(height: 12),
        PPButton('Set for ${asStr(_room!['name'])}', kind: BtnKind.primary, expand: true, busy: _busy, onPressed: _sendSet),
      ]),
    ];
  }

  Future<void> _sendSet() async {
    final items = [...s.packItems];
    final day = _day;
    final due = day == null ? null : DateTime(day.year, day.month, day.day, _time.hour, _time.minute);
    final problem = _title.text.trim().isEmpty
        ? 'Give the homework a name.'
        : due == null
            ? 'Choose the day it is due.'
            : !due.isAfter(DateTime.now())
                ? 'Choose a time that is still to come.'
                : items.length > 40
                    ? 'One homework can have 40 questions. Take some out of the pack.'
                    : items.any((q) => _marksOf(q) <= 0 || _marksOf(q) > 60)
                        ? 'Type the marks of every question, up to 60.'
                        : '';
    setState(() => _setError = problem);
    if (problem.isNotEmpty) return;
    FocusScope.of(context).unfocus();
    await _do(() async {
      await api.post('$_base/homework', {
        'title': _title.text.trim(),
        'due': due!.toUtc().toIso8601String(),
        'questions': [for (final q in items) {'id': q.id, 'marks': _marksOf(q)}],
      });
      if (!mounted) return;
      _title.clear();
      _day = null;
      _view = _View.room;
      await _load(_cid);
      if (mounted) toast(context, 'Homework set. Your class sees it now.');
    });
  }
}
