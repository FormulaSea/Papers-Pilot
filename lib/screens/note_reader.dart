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

/// Reads one revision note. PDF notes can be drawn on (Annotate) with bounded LRU bitmap caching;
/// both PDF and HTML notes support margin notes synced with PaperPilot web.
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
  double renderedWidth = 0;
  bool rendering = false;
  _PageInfo(this.number, this.width, this.height);
}

class _NoteReaderState extends State<NoteReader> {
  static const int _kMaxCachedPages = 6;

  late Note note = widget.note;
  late AppState _app;
  String? error;
  bool loading = true;
  bool _disposed = false;

  // comfort + zoom
  String comfort = 'paper'; // paper | ivory | night
  double zoom = 1.0;

  // PDF + bounded LRU cache + serialized render queue (no busy-wait spin loops)
  PdfDocument? _pdf;
  final List<_PageInfo> _pages = [];
  final List<int> _lruOrder = [];
  Future<void> _renderChain = Future.value();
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

  void _jumpToPage(int pageNum) {
    if (!_scroll.hasClients || _pageW <= 0 || _pages.isEmpty) return;
    final target = pageNum.clamp(1, _pages.length).toInt();
    var y = 0.0;
    for (final p in _pages.take(target - 1)) {
      y += _pageW * p.height / p.width + 14;
    }
    _scroll.animateTo(
      y.clamp(0.0, _scroll.position.maxScrollExtent).toDouble(),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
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
    _disposed = true;
    // Snapshot dirty canvases BEFORE disposing InkDocs so background flushes stay safe.
    final pendingFlushes = <int, Map<String, dynamic>>{};
    for (final e in _saveTimers.entries) {
      e.value.cancel();
      final d = _docs[e.key];
      if (d != null && d.dirty) {
        d.dirty = false;
        pendingFlushes[e.key] = d.payload();
      }
    }
    _saveTimers.clear();
    for (final e in pendingFlushes.entries) {
      final page = e.key;
      final payload = e.value;
      unawaited(
        _app.api.put('/api/notes/${note.id}/canvas/$page', payload).catchError((_) async {
          await _app.queueOfflineWrite(
            method: 'PUT',
            path: '/api/notes/${note.id}/canvas/$page',
            body: payload,
            dedupeKey: 'note_canvas:${note.id}:$page',
          );
          return null;
        }),
      );
    }
    for (final d in _docs.values) {
      d.dispose();
    }
    _docs.clear();
    for (final p in _pages) {
      p.image = null;
    }
    tools.dispose();
    _scroll.dispose();
    _pdf?.close();
    _pdf = null;
    super.dispose();
  }

  Future<File> _offlineFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/pp_note_${note.id}.pdf');
  }

  Future<void> _load() async {
    final api = _app.api;
    final contentKey = 'note_content:${note.id}';

    // Seed from offline SWR cache first if available.
    final cachedContent = await _app.store.readJson(contentKey);
    if (cachedContent is Map) {
      final cm = asMap(cachedContent);
      if (cm['note'] != null) note = Note(asMap(cm['note']));
      annotations = asList(cm['annotations']).map(asMap).toList();
    }

    try {
      final content = asMap(await api.get('/api/notes/${note.id}/content'));
      if (_disposed) return;
      if (content['note'] != null) note = Note(asMap(content['note']));
      annotations = asList(content['annotations']).map(asMap).toList();
      unawaited(_app.store.writeJson(contentKey, content));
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
        if (_disposed) return;
        final doc = await PdfDocument.openData(bytes);
        if (_disposed) {
          await doc.close();
          return;
        }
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
    if (!mounted || _disposed) return;
    setState(() => loading = false);
    final last = _app.lastNote;
    if (asInt(last['id']) == note.id && asInt(last['page']) > 1 && _pages.isNotEmpty) {
      currentPage = asInt(last['page']).clamp(1, _pages.length).toInt();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients || _pageW <= 0) return;
        var y = 0.0;
        for (final p in _pages.take(currentPage - 1)) {
          y += _pageW * p.height / p.width + 14;
        }
        _scroll.jumpTo(y.clamp(0.0, _scroll.position.maxScrollExtent).toDouble());
      });
    }
    _remember();
  }

  Future<void> _loadCanvas() async {
    final cacheKey = 'note_canvas:${note.id}';
    Map<String, dynamic>? r;
    try {
      r = asMap(await _app.api.get('/api/notes/${note.id}/canvas'));
      unawaited(_app.store.writeJson(cacheKey, r));
    } catch (_) {
      final cached = await _app.store.readJson(cacheKey);
      if (cached is Map) r = asMap(cached);
    }
    if (r == null || _disposed) return;
    final pages = asMap(r['pages']);
    final stamps = asMap(r['page_updated_at']);
    for (final p in _pages) {
      final objs = asList(pages['${p.number}']).map((e) => Map<String, dynamic>.from(asMap(e))).toList();
      _docFor(p.number, objs, asStr(stamps['${p.number}']));
    }
  }

  InkDoc _docFor(int page, [List<Map<String, dynamic>>? objs, String stamp = '']) {
    final existing = _docs[page];
    if (existing != null) return existing;
    final d = InkDoc(objects: objs, baseUpdatedAt: stamp);
    d.addListener(() {
      if (_disposed || !d.dirty) return;
      _lastDoc = d;
      _saveTimers[page]?.cancel();
      _saveTimers[page] = Timer(const Duration(milliseconds: 1400), () => _savePage(page));
      if (mounted && _saveLabel != 'Saving…') setState(() => _saveLabel = 'Saving…');
    });
    _docs[page] = d;
    return d;
  }

  InkDoc? get _activeToolbarDoc => _lastDoc ?? (_pages.isNotEmpty ? _docFor(currentPage) : null);

  Future<void> _savePage(int page) async {
    _saveTimers.remove(page);
    if (_disposed) return;
    final d = _docs[page];
    if (d == null || !d.dirty) return;
    d.dirty = false;
    final payload = d.payload();
    try {
      final r = asMap(await _app.api.put('/api/notes/${note.id}/canvas/$page', payload));
      if (_disposed) return;
      d.baseUpdatedAt = asStr(r['updated_at'], d.baseUpdatedAt);
      d.deletedIds.clear();
      if (mounted) setState(() => _saveLabel = 'Saved');
    } on ApiException catch (e) {
      if (_disposed) return;
      if (e.offline) {
        await _app.queueOfflineWrite(
          method: 'PUT',
          path: '/api/notes/${note.id}/canvas/$page',
          body: payload,
          dedupeKey: 'note_canvas:${note.id}:$page',
        );
        if (mounted) setState(() => _saveLabel = 'Saved offline');
      } else {
        d.dirty = true;
        if (mounted) setState(() => _saveLabel = 'Not saved');
        if (!_disposed) {
          _saveTimers[page] = Timer(const Duration(seconds: 8), () => _savePage(page));
        }
      }
    }
  }

  void _scheduleRender(_PageInfo p, double targetWidth) {
    final needsRender = p.image == null || (targetWidth - p.renderedWidth).abs() > 140;
    if (!needsRender || p.rendering || _pdf == null || _disposed) return;
    p.rendering = true;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;

    _renderChain = _renderChain.then((_) async {
      if (_disposed || _pdf == null) {
        p.rendering = false;
        return;
      }
      try {
        final page = await _pdf!.getPage(p.number);
        try {
          final desiredPx = (targetWidth * dpr.clamp(1.25, 2.25)).clamp(500.0, 2200.0);
          final scale = (desiredPx / p.width).clamp(1.0, 2.8).toDouble();
          final img = await page.render(
            width: p.width * scale,
            height: p.height * scale,
            format: PdfPageImageFormat.png,
            backgroundColor: '#FFFFFF',
          );
          if (!_disposed && img != null) {
            p.image = img.bytes;
            p.renderedWidth = targetWidth;
            _touchLru(p.number);
          }
        } finally {
          await page.close();
        }
      } catch (_) {
      } finally {
        p.rendering = false;
        if (mounted && !_disposed) setState(() {});
      }
    });
  }

  void _touchLru(int pageNum) {
    _lruOrder.remove(pageNum);
    _lruOrder.add(pageNum);
    while (_lruOrder.length > _kMaxCachedPages) {
      final evictNum = _lruOrder.removeAt(0);
      // Never evict the page currently on screen.
      if ((evictNum - currentPage).abs() <= 1 && _lruOrder.isNotEmpty) {
        _lruOrder.add(evictNum);
        break;
      }
      final idx = evictNum - 1;
      if (idx >= 0 && idx < _pages.length) {
        _pages[idx].image = null;
        _pages[idx].renderedWidth = 0;
      }
    }
  }

  Future<void> _toggleOffline() async {
    final f = await _offlineFile();
    if (savedOffline) {
      if (await f.exists()) await f.delete();
      if (mounted) {
        setState(() => savedOffline = false);
        toast(context, 'Removed from this device');
      }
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
      if (mounted) {
        setState(() => savedOffline = true);
        toast(context, 'Saved — this note opens without internet');
      }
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
    String color = 'amber';
    bool? ok;
    try {
      ok = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
          final c = PPColors.of(ctx);
          return Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text('Margin note', style: PPType.display(ctx, size: 22))),
                if (_pages.isNotEmpty) MonoLabel('Page $currentPage'),
              ]),
              const SizedBox(height: 12),
              TextField(controller: quoteCtl, decoration: ppInput(ctx, label: 'Words from the note (optional)')),
              const SizedBox(height: 10),
              TextField(controller: commentCtl, autofocus: true, minLines: 2, maxLines: 5, decoration: ppInput(ctx, label: 'Your note')),
              const SizedBox(height: 12),
              Row(children: [
                for (final col in const ['amber', 'blue', 'rose', 'green'])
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
      if (ok != true) return;
      final bodyText = commentCtl.text.trim();
      final quoteText = quoteCtl.text.trim();
      if (bodyText.isEmpty) return;

      final payload = {
        'page_num': currentPage,
        'quote_text': quoteText,
        'body': bodyText,
        'color': color,
      };
      try {
        final r = asMap(await _app.write(() => _app.api.post('/api/notes/${note.id}/annotations', payload)));
        if (!mounted) return;
        setState(() {
          if (r['annotations'] != null) {
            annotations = asList(r['annotations']).map(asMap).toList();
          } else if (r['annotation'] != null) {
            annotations.add(asMap(r['annotation']));
          }
        });
      } on ApiException catch (e) {
        if (e.offline) {
          final localId = 'local_${DateTime.now().millisecondsSinceEpoch}';
          await _app.queueOfflineWrite(
            method: 'POST',
            path: '/api/notes/${note.id}/annotations',
            body: {...payload, 'annotation_id': localId},
            dedupeKey: 'note_ann:$localId',
          );
          if (mounted) {
            setState(() => annotations.add({...payload, 'annotation_id': localId}));
            toast(context, 'Saved offline — will sync when online');
          }
        } else if (mounted) {
          toast(context, e.message);
        }
      }
    } finally {
      quoteCtl.dispose();
      commentCtl.dispose();
    }
  }

  String _annotationId(Map<String, dynamic> a) => asStr(a['annotation_id'], asStr(a['id']));

  Future<void> _deleteMarginNote(Map<String, dynamic> a) async {
    final annId = _annotationId(a);
    if (annId.isEmpty) return;
    try {
      await _app.write(() => _app.api.delete('/api/notes/annotations/${Uri.encodeComponent(annId)}'));
      if (mounted) setState(() => annotations.removeWhere((x) => _annotationId(x) == annId));
    } on ApiException catch (e) {
      if (e.offline) {
        await _app.queueOfflineWrite(
          method: 'DELETE',
          path: '/api/notes/annotations/${Uri.encodeComponent(annId)}',
          dedupeKey: 'note_ann_del:$annId',
        );
        if (mounted) {
          setState(() => annotations.removeWhere((x) => _annotationId(x) == annId));
          toast(context, 'Removed offline — will sync when online');
        }
      } else if (mounted) {
        toast(context, e.message);
      }
    }
  }

  Color _noteColor(String c) {
    switch (c.toLowerCase()) {
      case 'blue':
        return const Color(0xFFBFDBFE);
      case 'rose':
      case 'pink':
        return const Color(0xFFFBCFE8);
      case 'green':
        return const Color(0xFFBBF7D0);
      default:
        return const Color(0xFFFDE68A);
    }
  }

  void _showToc() {
    final terms = note.keyTerms;
    if (terms.isEmpty) return;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.55,
        builder: (ctx, scroll) {
          final c = PPColors.of(ctx);
          return ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 28), children: [
            Text('Sections', style: PPType.display(ctx, size: 22)),
            const SizedBox(height: 10),
            for (final t in terms)
              InkWell(
                onTap: () {
                  Navigator.pop(ctx);
                  final pg = asInt(t['page'], asInt(t['page_num'], 1));
                  _jumpToPage(pg);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
                  child: Row(children: [
                    Expanded(
                      child: Text(
                        asStr(t['term'], asStr(t['title'], asStr(t['label']))),
                        style: PPType.body(ctx, size: 15, weight: FontWeight.w500),
                      ),
                    ),
                    if (asInt(t['page'], asInt(t['page_num'])) > 0)
                      MonoLabel('p.${asInt(t['page'], asInt(t['page_num']))}'),
                  ]),
                ),
              ),
          ]);
        },
      ),
    );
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
            for (final a in annotations)
              _marginCard(
                ctx,
                c,
                a,
                onTap: _pages.isNotEmpty && asInt(a['page_num']) > 0
                    ? () {
                        Navigator.pop(ctx);
                        _jumpToPage(asInt(a['page_num']));
                      }
                    : null,
                onDelete: () async {
                  await _deleteMarginNote(a);
                  setSt(() {});
                },
              ),
          ]);
        }),
      ),
    );
  }

  Widget _marginCard(BuildContext context, PPColors c, Map<String, dynamic> a,
      {VoidCallback? onTap, VoidCallback? onDelete}) {
    final text = asStr(a['body'], asStr(a['comment_text']));
    final pg = asInt(a['page_num']);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(width: 4, color: _noteColor(asStr(a['color']))),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (pg > 0) ...[
                    MonoLabel('Page $pg', size: 10),
                    const SizedBox(height: 2),
                  ],
                  if (asStr(a['quote_text']).isNotEmpty)
                    Text(
                      '“${asStr(a['quote_text'])}”',
                      style: PPType.body(context, size: 13, color: c.muted, fontStyle: FontStyle.italic),
                    ),
                  Text(text, style: PPType.body(context, size: 14)),
                ]),
              ),
            ),
            if (onDelete != null)
              IconButton(tooltip: 'Delete note', onPressed: onDelete, icon: PPIcon('trash', size: 16, color: c.muted)),
          ]),
        ),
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
                Expanded(child: Text('Zoom', style: PPType.body(ctx, size: 15))),
                Container(
                  decoration: BoxDecoration(color: c.paper, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(14)),
                  child: Row(children: [
                    IconButton(
                      tooltip: 'Smaller',
                      onPressed: zoom > 1.0 ? () => both(() => zoom = (zoom - 0.25).clamp(1.0, 2.0).toDouble()) : null,
                      icon: PPIcon('zoom-out', size: 18, color: c.ink),
                    ),
                    SizedBox(
                      width: 48,
                      child: Text('${(zoom * 100).round()}%', textAlign: TextAlign.center, style: PPType.body(ctx, size: 14, weight: FontWeight.w600)),
                    ),
                    IconButton(
                      tooltip: 'Larger',
                      onPressed: zoom < 2.0 ? () => both(() => zoom = (zoom + 0.25).clamp(1.0, 2.0).toDouble()) : null,
                      icon: PPIcon('zoom-in', size: 18, color: c.ink),
                    ),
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
              if (note.keyTerms.isNotEmpty) ...[
                const SizedBox(height: 10),
                PPButton('Sections · ${note.keyTerms.length}', icon: 'toc', expand: true, height: 46, onPressed: () {
                  Navigator.pop(ctx);
                  _showToc();
                }),
              ],
              const SizedBox(height: 10),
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
        if (note.keyTerms.isNotEmpty && _pages.isNotEmpty)
          IconButton(tooltip: 'Jump to section', onPressed: _showToc, icon: PPIcon('toc', size: 20, color: c.ink)),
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
          padding: EdgeInsets.fromLTRB(wide ? 32 : 12, 14, wide ? 32 : 12, annotating ? 160 : 40),
          itemCount: _pages.length,
          itemBuilder: (context, i) {
            final p = _pages[i];
            if (p.image == null || (pageW - p.renderedWidth).abs() > 140) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && !_disposed) _scheduleRender(p, pageW);
              });
            }
            final h = pageW * p.height / p.width;
            Widget img = p.image == null
                ? Container(
                    color: comfort == 'night' ? const Color(0xFF1C1C1A) : Colors.white,
                    child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : Image.memory(p.image!, width: pageW, height: h, fit: BoxFit.fill, gaplessPlayback: true);
            final f = _comfortFilter;
            if (f != null && p.image != null) img = ColorFiltered(colorFilter: f, child: img);
            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Center(
                child: Container(
                  width: pageW,
                  height: h,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), boxShadow: [
                    BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 3, offset: const Offset(0, 1)),
                  ]),
                  child: InkLayer(
                    doc: _docFor(p.number),
                    tools: tools,
                    nightInvert: comfort == 'night',
                    child: img,
                  ),
                ),
              ),
            );
          },
        );
        final scrollable = zoom > 1.0
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(width: pageW + (wide ? 64 : 24), height: cons.maxHeight, child: list),
              )
            : list;
        return AnimatedBuilder(
          animation: tools,
          builder: (context, child) => ScrollConfiguration(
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
                    BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 3, offset: const Offset(0, 1)),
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
                PPButton(
                  annotations.isEmpty ? 'Add note' : '${annotations.length} note${annotations.length == 1 ? '' : 's'}',
                  icon: 'note',
                  height: 52,
                  onPressed: annotations.isEmpty ? _addMarginNote : _showMarginNotes,
                ),
                const SizedBox(width: 10),
                Expanded(child: PPButton('Practise this topic', kind: BtnKind.primary, expand: true, height: 52, onPressed: _practise)),
              ]),
          ]),
          if (annotating)
            Positioned(
              left: 12,
              right: 12,
              bottom: 16 + MediaQuery.of(context).padding.bottom,
              child: Center(
                child: InkToolbar(
                  tools: tools,
                  doc: _activeToolbarDoc,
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
