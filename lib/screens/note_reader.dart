import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/html_view.dart';
import '../widgets/icons.dart';
import '../widgets/ink.dart';
import 'practice_session.dart';

/// Reads one revision note. PDF notes can be drawn on (Annotate), text notes get margin notes.
/// Drawings use the same storage as the website, so they show up on both.
class NoteReader extends StatefulWidget {
  final Note note;
  const NoteReader({super.key, required this.note});
  @override
  State<NoteReader> createState() => _NoteReaderState();
}

class _PageInfo {
  final int number;
  final double width;
  final double height;
  Uint8List? image;
  bool rendering = false;
  _PageInfo(this.number, this.width, this.height);
}

class _NoteReaderState extends State<NoteReader> {
  late Note note = widget.note;
  late AppState _app;
  String? error;
  bool loading = true;

  // comfort + zoom
  String comfort = 'paper'; // paper | ivory | night
  double zoom = 1.0;

  // PDF
  PdfDocument? _pdf;
  final List<_PageInfo> _pages = [];
  bool _renderBusy = false;
  bool savedOffline = false;

  // Annotation
  final InkTools tools = InkTools();
  final Map<int, InkDoc> _docs = {};
  final Map<int, Timer> _saveTimers = {};
  InkDoc? _lastDoc;
  String _saveLabel = '';
  bool annotating = false;

  // Margin notes
  List<Map<String, dynamic>> annotations = [];

  // Reading position
  final ScrollController _scroll = ScrollController();
  double _pageW = 0;
  int currentPage = 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    if (_pages.isEmpty || _pageW <= 0) return;
    var y = _scroll.offset + 120;
    var page = 1;
    for (final p in _pages) {
      final h = _pageW * p.height / p.width + 14;
      if (y < h) break;
      y -= h;
      page = p.number + 1;
    }
    page = page.clamp(1, _pages.length).toInt();
    if (page != currentPage) {
      setState(() => currentPage = page);
      _remember();
    }
  }

  void _remember() {
    _app.rememberNote({
      'id': note.id,
      'title': note.title,
      'code': note.code,
      'subject': note.subject,
      'page': currentPage,
      'pages': _pages.length,
      'raw': note.raw,
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = Provider.of<AppState>(context, listen: false);
  }

  @override
  void dispose() {
    for (final e in _saveTimers.entries) {
      e.value.cancel();
      _savePage(e.key);
    }
    for (final d in _docs.values) {
      d.dispose();
    }
    tools.dispose();
    _scroll.dispose();
    _pdf?.close();
    super.dispose();
  }

  Future<File> _offlineFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/pp_note_${note.id}.pdf');
  }

  Future<void> _load() async {
    final api = _app.api;
    try {
      final content = asMap(await api.get('/api/notes/${note.id}/content'));
      if (content['note'] != null) note = Note(asMap(content['note']));
      annotations = asList(content['annotations']).map(asMap).toList();
    } catch (_) {}
    if (note.hasPdf) {
      try {
        Uint8List bytes;
        final f = await _offlineFile();
        if (await f.exists()) {
          bytes = await f.readAsBytes();
          savedOffline = true;
        } else {
          var url = '/api/notes/${note.id}/pdf';
          var withAuth = true;
          try {
            final meta = asMap(await api.get('/api/notes/${note.id}/pdf', query: {'resolve': '1'}));
            if (asStr(meta['url']).isNotEmpty) {
              url = asStr(meta['url']);
              withAuth = !asBool(meta['external']);
            }
          } catch (_) {}
          bytes = await api.bytes(url, withAuth: withAuth);
        }
        final doc = await PdfDocument.openData(bytes);
        _pdf = doc;
        for (var i = 1; i <= doc.pagesCount; i++) {
          final p = await doc.getPage(i);
          _pages.add(_PageInfo(i, p.width, p.height));
          await p.close();
        }
        await _loadCanvas();
      } catch (e) {
        error = e is ApiException ? e.message : 'This PDF could not be opened.';
      }
    }
    if (mounted) setState(() => loading = false);
    if (mounted) {
      final last = _app.lastNote;
      if (asInt(last['id']) == note.id && asInt(last['page']) > 1 && _pages.isNotEmpty) {
        // Back to where the student stopped.
        currentPage = asInt(last['page']).clamp(1, _pages.length).toInt();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_scroll.hasClients || _pageW <= 0) return;
          var y = 0.0;
          for (final p in _pages.take(currentPage - 1)) {
            y += _pageW * p.height / p.width + 14;
          }
          _scroll.jumpTo(y.clamp(0, _scroll.position.maxScrollExtent).toDouble());
        });
      }
      _remember();
    }
  }

  Future<void> _loadCanvas() async {
    try {
      final r = asMap(await _app.api.get('/api/notes/${note.id}/canvas'));
      final pages = asMap(r['pages']);
      final stamps = asMap(r['page_updated_at']);
      for (final p in _pages) {
        final objs = asList(pages['${p.number}']).map((e) => Map<String, dynamic>.from(asMap(e))).toList();
        _docFor(p.number, objs, asStr(stamps['${p.number}']));
      }
    } catch (_) {}
  }

  InkDoc _docFor(int page, [List<Map<String, dynamic>>? objs, String stamp = '']) {
    final existing = _docs[page];
    if (existing != null) return existing;
    final d = InkDoc(objects: objs, baseUpdatedAt: stamp);
    d.addListener(() {
      if (!d.dirty) return;
      _lastDoc = d;
      _saveTimers[page]?.cancel();
      _saveTimers[page] = Timer(const Duration(milliseconds: 1400), () => _savePage(page));
      if (mounted && _saveLabel != 'Saving…') setState(() => _saveLabel = 'Saving…');
    });
    _docs[page] = d;
    return d;
  }

  Future<void> _savePage(int page) async {
    _saveTimers.remove(page);
    final d = _docs[page];
    if (d == null || !d.dirty) return;
    d.dirty = false;
    try {
      final r = asMap(await _app.api.put('/api/notes/${note.id}/canvas/$page', d.payload()));
      d.baseUpdatedAt = asStr(r['updated_at'], d.baseUpdatedAt);
      d.deletedIds.clear();
      if (mounted) setState(() => _saveLabel = 'Saved');
    } on ApiException catch (e) {
      d.dirty = true;
      if (mounted) setState(() => _saveLabel = e.offline ? 'Offline — will retry' : 'Not saved');
      _saveTimers[page] = Timer(const Duration(seconds: 8), () => _savePage(page));
    }
  }

  Future<void> _render(_PageInfo p, double targetWidth) async {
    if (p.image != null || p.rendering || _pdf == null) return;
    p.rendering = true;
    while (_renderBusy) {
      await Future.delayed(const Duration(milliseconds: 30));
    }
    _renderBusy = true;
    try {
      final page = await _pdf!.getPage(p.number);
      final scale = (targetWidth * 2 / p.width).clamp(1.0, 3.0).toDouble();
      final img = await page.render(
        width: p.width * scale,
        height: p.height * scale,
        format: PdfPageImageFormat.png,
        backgroundColor: '#FFFFFF',
      );
      await page.close();
      p.image = img?.bytes;
    } catch (_) {
    } finally {
      _renderBusy = false;
      p.rendering = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _toggleOffline() async {
    final f = await _offlineFile();
    if (savedOffline) {
      if (await f.exists()) await f.delete();
      setState(() => savedOffline = false);
      if (mounted) toast(context, 'Removed from this device');
      return;
    }
    try {
      var url = '/api/notes/${note.id}/pdf';
      var withAuth = true;
      try {
        final meta = asMap(await _app.api.get('/api/notes/${note.id}/pdf', query: {'resolve': '1'}));
        if (asStr(meta['url']).isNotEmpty) {
          url = asStr(meta['url']);
          withAuth = !asBool(meta['external']);
        }
      } catch (_) {}
      final bytes = await _app.api.bytes(url, withAuth: withAuth);
      await f.writeAsBytes(bytes, flush: true);
      setState(() => savedOffline = true);
      if (mounted) toast(context, 'Saved — this note opens without internet');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  void _setAnnotating(bool on) {
    setState(() => annotating = on);
    if (on) {
      if (tools.tool == InkTool.read) tools.setTool(InkTool.pen);
    } else {
      tools.setTool(InkTool.read);
      for (final k in _saveTimers.keys.toList()) {
        _saveTimers[k]?.cancel();
        _savePage(k);
      }
    }
  }

  Future<void> _practise() async {
    try {
      final r = asMap(await _app.api.get('/api/bank', query: {
        'subject': note.subject,
        'topic': note.topic,
        'sort': 'weakest',
        'page': '1',
        'page_size': '6',
        'include_facets': '0',
      }));
      final qs = asList(r['questions']).map((e) => Question(asMap(e))).toList();
      if (!mounted) return;
      if (qs.isEmpty) {
        toast(context, 'No questions for ${note.topic} yet.');
        return;
      }
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => PracticeSession(title: note.topic, questions: qs)));
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _addMarginNote({String quote = ''}) async {
    final quoteCtl = TextEditingController(text: quote);
    final commentCtl = TextEditingController();
    String color = 'yellow';
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        final c = PPColors.of(ctx);
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Margin note', style: PPType.display(ctx, size: 22)),
            const SizedBox(height: 12),
            TextField(controller: quoteCtl, decoration: ppInput(ctx, label: 'Words from the note (optional)')),
            const SizedBox(height: 10),
            TextField(controller: commentCtl, autofocus: true, minLines: 2, maxLines: 5, decoration: ppInput(ctx, label: 'Your note')),
            const SizedBox(height: 12),
            Row(children: [
              for (final col in const ['yellow', 'blue', 'pink', 'green'])
                GestureDetector(
                  onTap: () => setSt(() => color = col),
                  child: Container(
                    width: 28,
                    height: 28,
                    margin: const EdgeInsets.only(right: 10),
                    decoration: BoxDecoration(
                      color: _noteColor(col),
                      shape: BoxShape.circle,
                      border: Border.all(color: color == col ? c.ink : c.line2, width: color == col ? 2.5 : 1),
                    ),
                  ),
                ),
              const Spacer(),
              PPButton('Save', kind: BtnKind.primary, onPressed: () => Navigator.pop(ctx, true)),
            ]),
          ]),
        );
      }),
    );
    if (ok != true || commentCtl.text.trim().isEmpty) return;
    try {
      final r = asMap(await _app.write(() => _app.api.post('/api/notes/${note.id}/annotations', {
            'page_num': 1,
            'quote_text': quoteCtl.text.trim(),
            'comment_text': commentCtl.text.trim(),
            'color': color,
          })));
      setState(() {
        if (r['annotations'] != null) {
          annotations = asList(r['annotations']).map(asMap).toList();
        } else if (r['annotation'] != null) {
          annotations.add(asMap(r['annotation']));
        }
      });
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _deleteMarginNote(Map<String, dynamic> a) async {
    try {
      await _app.write(() => _app.api.delete('/api/notes/annotations/${Uri.encodeComponent(asStr(a['id']))}'));
      setState(() => annotations.removeWhere((x) => x['id'] == a['id']));
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Color _noteColor(String c) {
    switch (c) {
      case 'blue':
        return const Color(0xFFBFDBFE);
      case 'pink':
        return const Color(0xFFFBCFE8);
      case 'green':
        return const Color(0xFFBBF7D0);
      default:
        return const Color(0xFFFDE68A);
    }
  }

  void _showMarginNotes() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        builder: (ctx, scroll) => StatefulBuilder(builder: (ctx, setSt) {
          final c = PPColors.of(ctx);
          return ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 30), children: [
            Row(children: [
              Expanded(child: Text('Margin notes', style: PPType.display(ctx, size: 22))),
              PPButton('Add', icon: 'plus', onPressed: () async {
                Navigator.pop(ctx);
                await _addMarginNote();
              }),
            ]),
            const SizedBox(height: 10),
            if (annotations.isEmpty) Text('No margin notes yet.', style: PPType.body(ctx, color: c.muted)),
            for (final a in annotations) _marginCard(ctx, c, a, onDelete: () async {
              await _deleteMarginNote(a);
              setSt(() {});
            }),
          ]);
        }),
      ),
    );
  }

  Widget _marginCard(BuildContext context, PPColors c, Map<String, dynamic> a, {VoidCallback? onDelete}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.line)),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(width: 4, color: _noteColor(asStr(a['color']))),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (asStr(a['quote_text']).isNotEmpty)
                  Text('“${asStr(a['quote_text'])}”', style: PPType.body(context, size: 13, color: c.muted).copyWith(fontStyle: FontStyle.italic)),
                Text(asStr(a['comment_text']), style: PPType.body(context, size: 14)),
              ]),
            ),
          ),
          if (onDelete != null)
            IconButton(tooltip: 'Delete note', onPressed: onDelete, icon: PPIcon('trash', size: 16, color: c.muted)),
        ]),
      ),
    );
  }

  ColorFilter? get _comfortFilter {
    switch (comfort) {
      case 'night':
        return const ColorFilter.matrix(<double>[
          -0.9, 0, 0, 0, 240, //
          0, -0.9, 0, 0, 236,
          0, 0, -0.9, 0, 230,
          0, 0, 0, 1, 0,
        ]);
      case 'ivory':
        return const ColorFilter.mode(Color(0xFFF6EBD3), BlendMode.multiply);
      default:
        return null;
    }
  }

  void _showOptions() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        void both(VoidCallback fn) {
          setState(fn);
          setSt(() {});
        }

        final c = PPColors.of(ctx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const SheetHandle(),
              const MonoLabel('Page colour'),
              const SizedBox(height: 8),
              WideSegmented<String>(
                options: const [('paper', 'Paper'), ('ivory', 'Ivory'), ('night', 'Night')],
                value: comfort,
                onChanged: (v) => both(() => comfort = v),
              ),
              const SizedBox(height: 18),
              Row(children: [
                Expanded(child: Text('Text size', style: PPType.body(ctx, size: 15))),
                Container(
                  decoration: BoxDecoration(color: c.paper, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(14)),
                  child: Row(children: [
                    IconButton(
                        tooltip: 'Smaller',
                        onPressed: zoom > 1.0 ? () => both(() => zoom = (zoom - 0.25).clamp(1.0, 2.0).toDouble()) : null,
                        icon: PPIcon('zoom-out', size: 18, color: c.ink)),
                    SizedBox(width: 48, child: Text('${(zoom * 100).round()}%', textAlign: TextAlign.center, style: PPType.body(ctx, size: 14, weight: FontWeight.w600))),
                    IconButton(
                        tooltip: 'Larger',
                        onPressed: zoom < 2.0 ? () => both(() => zoom = (zoom + 0.25).clamp(1.0, 2.0).toDouble()) : null,
                        icon: PPIcon('zoom-in', size: 18, color: c.ink)),
                  ]),
                ),
              ]),
              if (note.hasPdf) ...[
                const SizedBox(height: 10),
                SwitchRow('Save for offline', value: savedOffline, onChanged: (_) async {
                  await _toggleOffline();
                  setSt(() {});
                }),
              ],
              const SizedBox(height: 12),
              PPButton('Margin notes · ${annotations.length}', icon: 'note', expand: true, height: 48, onPressed: () {
                Navigator.pop(ctx);
                _showMarginNotes();
              }),
            ]),
          ),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final wide = MediaQuery.of(context).size.width >= 700;
    final pageBg = comfort == 'night' ? const Color(0xFF111110) : (comfort == 'ivory' ? const Color(0xFFF3EDE1) : c.surface2);

    final bar = Container(
      decoration: BoxDecoration(color: c.bg, border: Border(bottom: BorderSide(color: c.line))),
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
      child: Row(children: [
        IconButton(tooltip: 'Back to notes', onPressed: () => Navigator.of(context).pop(), icon: PPIcon('arrow-left', size: 22, color: c.ink)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(note.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.25)),
            MonoLabel(_pages.isNotEmpty ? 'Page $currentPage of ${_pages.length}' : shortSubject(note.subject), size: 10),
          ]),
        ),
        if (note.hasPdf && _pages.isNotEmpty)
          Semantics(
            button: true,
            selected: annotating,
            label: 'Annotate',
            child: Material(
              color: annotating ? c.primary : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _setAnnotating(!annotating),
                child: SizedBox(width: 44, height: 44, child: Center(child: PPIcon('pen', size: 21, color: annotating ? c.onPrimary : c.ink))),
              ),
            ),
          ),
        IconButton(tooltip: 'Reading options', onPressed: _showOptions, icon: PPIcon('more', size: 22, color: c.ink, stroke: 2.6)),
      ]),
    );

    Widget content;
    if (loading) {
      content = const LoadingView(label: 'Opening note');
    } else if (error != null && _pages.isEmpty && note.html.isEmpty) {
      content = MessageView(title: 'Couldn\'t open this note', body: error);
    } else if (_pages.isNotEmpty) {
      content = LayoutBuilder(builder: (context, cons) {
        final avail = cons.maxWidth - (wide ? 64 : 24);
        final pageW = (wide ? avail.clamp(320.0, 900.0).toDouble() : avail) * zoom;
        _pageW = pageW;
        final list = ListView.builder(
          controller: _scroll,
          padding: EdgeInsets.fromLTRB(wide ? 32 : 12, 14, wide ? 32 : 12, annotating ? 140 : 40),
          itemCount: _pages.length,
          itemBuilder: (context, i) {
            final p = _pages[i];
            if (p.image == null) _render(p, pageW);
            final h = pageW * p.height / p.width;
            Widget img = p.image == null
                ? Container(color: Colors.white, child: const Center(child: CircularProgressIndicator(strokeWidth: 2)))
                : Image.memory(p.image!, width: pageW, height: h, fit: BoxFit.fill, gaplessPlayback: true);
            final f = _comfortFilter;
            if (f != null) img = ColorFiltered(colorFilter: f, child: img);
            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Center(
                child: Container(
                  width: pageW,
                  height: h,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), boxShadow: [
                    BoxShadow(color: Colors.black.withOpacity(0.12), blurRadius: 3, offset: const Offset(0, 1)),
                  ]),
                  child: InkLayer(doc: _docFor(p.number), tools: tools, child: img),
                ),
              ),
            );
          },
        );
        final scrollable = zoom > 1.0
            ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: SizedBox(width: pageW + (wide ? 64 : 24), height: cons.maxHeight, child: list))
            : list;
        return AnimatedBuilder(
          animation: tools,
          builder: (context, child) => ScrollConfiguration(
            // With "stylus only", the pen draws and fingers keep scrolling.
            behavior: ScrollConfiguration.of(context).copyWith(
              dragDevices: tools.stylusOnly && annotating
                  ? {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad}
                  : {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad, PointerDeviceKind.stylus},
            ),
            child: child!,
          ),
          child: scrollable,
        );
      });
    } else {
      content = ListView(
        padding: EdgeInsets.fromLTRB(wide ? 40 : 12, 14, wide ? 40 : 12, 40),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ColorFiltered(
                colorFilter: _comfortFilter ?? const ColorFilter.mode(Colors.transparent, BlendMode.dst),
                child: Container(
                  padding: EdgeInsets.all(wide ? 40 : 22),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6), boxShadow: [
                    BoxShadow(color: Colors.black.withOpacity(0.12), blurRadius: 3, offset: const Offset(0, 1)),
                  ]),
                  child: Theme(
                    data: Theme.of(context).copyWith(extensions: [PPColors.build(PPTheme.light, accentFor(PPTheme.light, 'clay'))]),
                    child: Builder(builder: (ctx) => HtmlNoteView(note.html, scale: zoom)),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Scaffold(
      backgroundColor: pageBg,
      body: SafeArea(
        bottom: false,
        child: Stack(children: [
          Column(children: [
            bar,
            Expanded(child: content),
            if (!annotating)
              ActionBar(border: true, children: [
                PPButton(annotations.isEmpty ? 'Add note' : '${annotations.length} note${annotations.length == 1 ? '' : 's'}',
                    icon: 'note', height: 52, onPressed: annotations.isEmpty ? _addMarginNote : _showMarginNotes),
                const SizedBox(width: 10),
                Expanded(child: PPButton('Practise this topic', kind: BtnKind.primary, expand: true, height: 52, onPressed: _practise)),
              ]),
          ]),
          if (annotating)
            Positioned(
              left: 12,
              right: 12,
              bottom: 20 + MediaQuery.of(context).padding.bottom,
              child: Center(
                child: InkToolbar(
                  tools: tools,
                  doc: _lastDoc,
                  saveLabel: _saveLabel.isEmpty ? null : _saveLabel,
                  onDone: () => _setAnnotating(false),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
