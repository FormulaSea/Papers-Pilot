import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/note_book.dart';
import '../core/note_videos.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/book_pages.dart';
import '../widgets/common.dart';
import '../widgets/data_booklet_edge.dart';
import '../widgets/html_view.dart';
import '../widgets/icons.dart';
import '../widgets/ink.dart';
import '../widgets/lanterns.dart';
import 'practice_session.dart';

String _sha256HexBytes(Uint8List bytes) => sha256.convert(bytes).toString();

/// Flushes one dirty note-canvas page during [NoteReader] dispose.
/// Queues to the offline outbox on offline or transient errors (5xx/401/408/429/409);
/// skips queueing only on definitive client rejection (400/403/404/422) or 413 page-full.
@visibleForTesting
Future<void> flushDisposeCanvasPage(
  AppState app,
  int noteId,
  int page,
  Map<String, dynamic> payload,
) async {
  final key = 'note_canvas:$noteId:$page';
  // A drawing of this page that still waits is part of the payload. Sent later, it would bring erased strokes back.
  final waiting = [for (final e in await app.store.readOutbox()) if (e.dedupeKey == key) e.id];
  try {
    await app.api.put('/api/notes/$noteId/canvas/$page', payload);
    for (final id in waiting) {
      app.outboxCount = await app.store.removeOutboxById(id);
    }
  } catch (err) {
    if (err is ApiException && err.status != 409 && (err.isDefinitiveRejection || err.isPageFull)) return;
    await app.queueOfflineWrite(
      method: 'PUT',
      path: '/api/notes/$noteId/canvas/$page',
      body: payload,
      dedupeKey: key,
    );
  }
}

/// Reads one revision note with edge-to-edge PDF rendering, native 2-finger pinch-to-zoom & pan
/// (works seamlessly even while Annotating without breaking strokes), bounded LRU bitmap caching,
/// and synced margin notes + vector annotations.
class NoteReader extends StatefulWidget {
  final Note note;

  /// Page to open at (the shelf passes the saved page); otherwise the last page read.
  final int? startPage;
  const NoteReader({super.key, required this.note, this.startPage});

  /// The PDF plugin does not run in tests: they open their own pages here.
  @visibleForTesting
  static Future<PdfDocument> Function(Uint8List bytes)? openForTest;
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
  bool renderFailed = false;
  _PageInfo(this.number, this.width, this.height);
}

class _NoteReaderState extends State<NoteReader> {
  static const int _kMaxCachedPages = 8; // Book view keeps the spread before and after the open one ready
  static const double _kMinZoom = 0.65;
  static const double _kMaxZoom = 3.5;

  late Note note = widget.note;
  late AppState _app;
  String? error;
  bool loading = true;
  bool _disposed = false;

  // Comfort + smooth pinch zoom
  String comfort = 'paper'; // paper | ivory | night
  double zoom = 1.0;
  Timer? _zoomRerenderTimer;

  // Multi-touch pinch-to-zoom & 2-finger pan state (never fights 1-finger/stylus drawing!)
  final Map<int, Offset> _touchPoints = {};
  double _pinchStartDist = 0;
  double _pinchStartZoom = 1.0;
  Offset _pinchLastMid = Offset.zero;
  bool _pinching = false;

  // PDF + bounded LRU cache + serialized render queue
  PdfDocument? _pdf;
  Uint8List? _loadedPdfBytes;
  final List<_PageInfo> _pages = [];
  final List<int> _lruOrder = [];
  Future<void> _renderChain = Future.value();
  bool savedOffline = false;
  bool _savingOffline = false;

  // Book view and bookmarks
  bool _book = false;
  BookPrint? _print; // the print laid out as a book, when that is the one open; its marks are kept apart
  final BookController _turner = BookController();
  List<Note> _all = const []; // the library, for the note before and after this one
  Set<int> _flags = {};
  bool _lit = false; // the lantern
  int get _marksId => _print == null ? note.id : kBookMarksBase + note.id;

  // Annotation
  final InkTools tools = InkTools();
  final Map<int, InkDoc> _docs = {};
  final Map<int, Timer> _saveTimers = {};
  final Set<int> _savingPages = {};
  final Set<int> _queuedSavePages = {};
  InkDoc? _lastDoc;
  String _saveLabel = '';
  bool annotating = false;

  // Margin notes & video lessons
  List<Map<String, dynamic>> annotations = [];
  List<NoteVideo> _videos = const [];
  Set<String> _seenVideos = <String>{};

  // Reading position (vertical + horizontal scroll controllers)
  final ScrollController _scroll = ScrollController();
  final ScrollController _hScroll = ScrollController();
  double _pageW = 0;
  double _basePageW = 0;
  double _viewportW = 0;
  int currentPage = 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    if (_book || _pages.isEmpty || _pageW <= 0) return;
    var y = _scroll.offset + 120;
    var page = 1;
    for (final p in _pages) {
      final h = _pageW * p.height / p.width + 10;
      if (y < h) break;
      y -= h;
      page = p.number + 1;
    }
    page = page.clamp(1, _pages.length).toInt();
    if (page != currentPage) {
      setState(() {
        currentPage = page;
        _lastDoc = null; // Undo and the selection are about the page being read
      });
      _remember();
    }
  }

  void _jumpToPage(int pageNum) {
    if (!_scroll.hasClients || _pageW <= 0 || _pages.isEmpty) return;
    final target = pageNum.clamp(1, _pages.length).toInt();
    if (_book) {
      _bookAt(target);
      return;
    }
    var y = 0.0;
    for (final p in _pages.take(target - 1)) {
      y += _pageW * p.height / p.width + 10;
    }
    _scroll.animateTo(
      y.clamp(0.0, _scroll.position.maxScrollExtent).toDouble(),
      duration: PPMotion.of(context, PPMotion.medium),
      curve: PPMotion.easeOut,
    );
  }

  /// Where the page stood before the zoom steps of this frame; the fingers may send several.
  ({double zoom, double v, double h})? _zoomFrom;

  void _setZoom(double targetZoom, {Offset? focalViewport}) {
    final next = targetZoom.clamp(_kMinZoom, _kMaxZoom).toDouble();
    if ((next - zoom).abs() < 0.004) return;
    final from = _zoomFrom ??= (zoom: zoom, v: _scroll.hasClients ? _scroll.offset : 0.0, h: _hScroll.hasClients ? _hScroll.offset : 0.0);
    final ratio = next / from.zoom;
    final prevV = from.v;
    final prevH = from.h;
    final contentPadLeft = _viewportW > _pageW ? (_viewportW - _pageW) * 0.5 : 0.0;
    final fx = ((focalViewport?.dx ?? (_viewportW > 0 ? _viewportW * 0.5 : _basePageW * 0.5)) - contentPadLeft).clamp(0.0, math.max(1.0, _pageW));
    final fy = focalViewport?.dy ?? 200.0;

    setState(() => zoom = next);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _zoomFrom = null;
      if (_disposed) return;
      if (_scroll.hasClients) {
        final nextV = ((prevV + fy) * ratio - fy).clamp(0.0, _scroll.position.maxScrollExtent);
        _scroll.jumpTo(nextV);
      }
      if (_hScroll.hasClients) {
        final nextH = next <= 1.01
            ? 0.0
            : ((prevH + fx) * ratio - fx).clamp(0.0, _hScroll.position.maxScrollExtent);
        _hScroll.jumpTo(nextH);
      }
    });

    _zoomRerenderTimer?.cancel();
    _zoomRerenderTimer = Timer(const Duration(milliseconds: 240), () {
      if (!mounted || _disposed) return;
      // Refresh visible pages at crisp zoomed DPI after pinch settles.
      for (final idx in [currentPage - 1, currentPage - 2, currentPage]) {
        if (idx >= 0 && idx < _pages.length) {
          _scheduleRender(_pages[idx], _basePageW * zoom);
        }
      }
    });
  }

  void _handleMultiTouchDown(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.touch) return;
    _touchPoints[e.pointer] = e.localPosition;
    if (_touchPoints.length == 2) {
      final pts = _touchPoints.values.toList();
      _pinchStartDist = math.max(12.0, (pts[0] - pts[1]).distance);
      _pinchStartZoom = zoom;
      _pinchLastMid = (pts[0] + pts[1]) * 0.5;
      _pinching = true;
      tools.pinching.value = true;
    }
  }

  void _handleMultiTouchMove(PointerMoveEvent e) {
    if (e.kind != PointerDeviceKind.touch || !_touchPoints.containsKey(e.pointer)) return;
    _touchPoints[e.pointer] = e.localPosition;
    if (_pinching && _touchPoints.length >= 2) {
      final pts = _touchPoints.values.toList();
      final dist = math.max(12.0, (pts[0] - pts[1]).distance);
      final mid = (pts[0] + pts[1]) * 0.5;
      final deltaMid = mid - _pinchLastMid;
      _pinchLastMid = mid;

      // Apply smooth focal pinch zoom OR 2-finger pan cleanly without fighting on the same frame
      final targetZoom = (_pinchStartZoom * (dist / _pinchStartDist)).clamp(_kMinZoom, _kMaxZoom).toDouble();
      if ((targetZoom - zoom).abs() >= 0.015) {
        _setZoom(targetZoom, focalViewport: mid);
      } else {
        if (_scroll.hasClients && deltaMid.dy.abs() > 0.2) {
          final nextY = (_scroll.offset - deltaMid.dy).clamp(0.0, _scroll.position.maxScrollExtent);
          _scroll.jumpTo(nextY);
        }
        if (_hScroll.hasClients && deltaMid.dx.abs() > 0.2) {
          final nextX = (_hScroll.offset - deltaMid.dx).clamp(0.0, _hScroll.position.maxScrollExtent);
          _hScroll.jumpTo(nextX);
        }
      }
    }
  }

  void _handleMultiTouchUp(PointerEvent e) {
    _touchPoints.remove(e.pointer);
    if (_touchPoints.length < 2) {
      _pinching = false;
      tools.pinching.value = false;
    }
  }

  /// Book view: another page is open.
  void _bookAt(int page) {
    if (page == currentPage) return;
    setState(() {
      currentPage = page;
      _lastDoc = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _remember();
  }

  /// How far the note was read is one thing for both prints, counted in pages of the first.
  int get _firstPages => asInt(note.raw['page_count']);
  bool get _mapped => _print != null && _firstPages > 0;

  void _remember() {
    // two pages are open: the last of them was reached
    final far = _book && _two ? math.min(_pages.length, (currentPage - 1) ~/ 2 * 2 + 2) : currentPage;
    _app.rememberNote({
      'id': note.id,
      'title': note.title,
      'code': note.code,
      'subject': note.subject,
      'page': _mapped ? mapPage(far, _pages.length, _firstPages) : far,
      'pages': _mapped ? _firstPages : _pages.length,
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
    _loadedPdfBytes = null;
    _zoomRerenderTimer?.cancel();
    final pendingFlushes = <int, Map<String, dynamic>>{};
    for (final e in _saveTimers.entries) {
      e.value.cancel();
    }
    _saveTimers.clear();
    // Flush ALL dirty pages (including queued pages whose timer already fired) so Back never drops offline ink!
    for (final e in _docs.entries) {
      final page = e.key;
      final d = e.value;
      // A page that is being saved right now sends what was drawn since when that save is answered (_savePage)
      if (d.dirty && !_savingPages.contains(page)) {
        d.dirty = false;
        pendingFlushes[page] = d.payload();
      }
    }
    _queuedSavePages.clear();
    for (final e in pendingFlushes.entries) {
      unawaited(flushDisposeCanvasPage(_app, _marksId, e.key, e.value));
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
    _hScroll.dispose();
    _pdf?.close();
    _pdf = null;
    super.dispose();
  }

  Future<File> _offlineFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/pp_note_${note.id}${_print == null ? '' : '_book'}.pdf');
  }

  Future<void> _load() async {
    final api = _app.api;
    final contentKey = 'note_content:${note.id}';
    final prefs = await SharedPreferences.getInstance();
    _book = prefs.getString('pp_note_view') == 'book';
    _lit = prefs.getBool('pp_lantern') ?? false;
    var bookNotes = const <Map<String, dynamic>>[];

    final cachedContent = await _app.store.readJson(contentKey);
    if (cachedContent is Map) {
      final cm = asMap(cachedContent);
      if (cm['note'] != null) note = Note(asMap(cm['note']));
      annotations = asList(cm['annotations']).map(asMap).toList();
      bookNotes = asList(cm['book_annotations']).map(asMap).toList();
    }

    try {
      final content = asMap(await api.get('/api/notes/${note.id}/content'));
      if (_disposed) return;
      if (content['note'] != null) note = Note(asMap(content['note']));
      annotations = asList(content['annotations']).map(asMap).toList();
      bookNotes = asList(content['book_annotations']).map(asMap).toList();
      unawaited(_app.store.writeJson(contentKey, content));
    } catch (_) {}

    unawaited(_loadVideos());

    if (_book) _print = BookPrint.of(note);
    if (note.hasPdf && _print != null) {
      final first = annotations;
      annotations = bookNotes;
      if (!await _openPdf()) {
        // no book print here (no connection, or a newer one than this list knows): the first print, as a book
        _print = null;
        annotations = first;
        error = null;
        _pages.clear();
      }
    }
    if (_disposed) return;
    if (note.hasPdf && _print == null) await _openPdf();
    if (!mounted || _disposed) return;
    if (_pages.isNotEmpty) await _loadFlags();
    if (!mounted || _disposed) return;
    setState(() => loading = false);
    final last = _app.lastNote;
    final serverReadPage = asInt(asMap(note.raw['read'])['last_page']);
    var wanted = widget.startPage ??
        (asInt(last['id']) == note.id ? asInt(last['page']) : (serverReadPage > 1 ? serverReadPage : 1));
    if (_mapped) wanted = mapPage(wanted, _firstPages, _pages.length);
    if (wanted > 1 && _pages.isNotEmpty) {
      currentPage = wanted.clamp(1, _pages.length).toInt();
      if (!_book) _scrollBack();
    }
    _remember();
  }

  void _scrollBack() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed || !_scroll.hasClients || _pageW <= 0) return;
        var y = 0.0;
        for (final p in _pages.take(currentPage - 1)) {
          y += _pageW * p.height / p.width + 10;
        }
        _scroll.jumpTo(y.clamp(0.0, _scroll.position.maxScrollExtent).toDouble());
      });

  Future<bool> _openPdf() async {
    final api = _app.api;
      try {
        PdfDocument? doc;
        final f = await _offlineFile();
        Uint8List? staleFallback;
        final print = _print;
        final expectedSha = print == null ? note.pdfSha256 : print.sha;
        if (await f.exists()) {
          final existing = await f.readAsBytes();
          if (Api.isValidPdfBytes(existing)) {
            final matchesSha = expectedSha.isEmpty || (await compute(_sha256HexBytes, existing)).startsWith(expectedSha);
            if (matchesSha) {
              savedOffline = true;
              doc = await PdfDocument.openFile(f.path);
            } else {
              // Keep stale bytes as offline fallback until fresh PDF succeeds.
              staleFallback = existing;
            }
          } else {
            // Auto-heal corrupt/HTML cached PDF so it never bricks opening the note.
            try {
              await f.delete();
            } catch (_) {}
          }
        }
        if (doc == null) {
          try {
            final bytes = await api.downloadNotePdf(note.id, print: _print?.v ?? '');
            if (_disposed) return false;
            _loadedPdfBytes = bytes;
            if (staleFallback != null) {
              // Refresh the previously saved offline file atomically.
              try {
                final tmp = File('${f.path}.tmp.${DateTime.now().microsecondsSinceEpoch}');
                await tmp.writeAsBytes(bytes, flush: true);
                await tmp.rename(f.path);
                savedOffline = true;
              } catch (_) {}
            }
            doc = await (NoteReader.openForTest ?? PdfDocument.openData)(bytes);
          } catch (e) {
            if (staleFallback != null && e is ApiException && e.offline) {
              savedOffline = true;
              doc = await PdfDocument.openFile(f.path);
            } else {
              rethrow;
            }
          }
        }
        if (_disposed) {
          await doc.close();
          return false;
        }
        _pdf = doc;
        for (var i = 1; i <= doc.pagesCount; i++) {
          final p = await doc.getPage(i);
          _pages.add(_PageInfo(i, p.width, p.height));
          await p.close();
        }
        await _loadCanvas();
        return true;
      } catch (e) {
        final partial = _pdf;
        _pdf = null;
        if (partial != null) {
          try {
            await partial.close();
          } catch (_) {}
        }
        error = e is ApiException ? e.message : 'This PDF could not be opened.';
        return false;
      }
  }

  // ---- bookmarks ----
  String get _flagsField => _print == null ? 'bookmarks' : 'book_bookmarks';

  /// The bookmarks of the library list, with the changes that still wait on this phone on top.
  Future<void> _loadFlags() async {
    final library = asMap(await _app.store.readJson('notes_library'));
    _all = [for (final n in asList(library['notes'])) Note(asMap(n))];
    final listed = _all.where((n) => n.id == note.id).firstOrNull ?? widget.note;
    final flags = {for (final p in asList(listed.raw[_flagsField])) asInt(p)};
    final prefix = 'note_flag:$_marksId:';
    for (final e in await _app.store.readOutbox()) {
      if (e.dedupeKey.startsWith(prefix) && e.body != null) {
        asBool(e.body!['on']) ? flags.add(asInt(e.body!['page'])) : flags.remove(asInt(e.body!['page']));
      }
    }
    _flags = flags;
  }

  List<int> get _open => _book && _two ? [for (final p in [(currentPage - 1) ~/ 2 * 2 + 1, (currentPage - 1) ~/ 2 * 2 + 2]) if (p <= _pages.length) p] : [currentPage];

  Future<void> _toggleFlag() async {
    final here = _open.where(_flags.contains).toList();
    final on = here.isEmpty;
    final pages = on ? [currentPage] : here;
    HapticFeedback.selectionClick();
    setState(() => on ? _flags.addAll(pages) : _flags.removeAll(pages));
    final field = _flagsField, id = _marksId;
    await _keepFlags(field, _flags);
    for (final page in pages) {
      final body = {'page': page, 'on': on}, key = 'note_flag:$id:$page';
      try {
        await _app.removeOutboxKey(key); // an older change of this page must not be sent after this one
        await _app.write(() => _app.api.post('/api/notes/$id/bookmark', body));
      } on ApiException catch (e) {
        if (e.shouldQueue) {
          await _app.queueOfflineWrite(method: 'POST', path: '/api/notes/$id/bookmark', body: body, dedupeKey: key);
        } else if (mounted) {
          setState(() => on ? _flags.remove(page) : _flags.add(page));
          await _keepFlags(field, _flags);
          if (mounted) toast(context, e.message);
        }
      }
    }
  }

  /// In the library list on this phone, so the note opens with them again before the next refresh.
  Future<void> _keepFlags(String field, Set<int> flags) async {
    final sorted = flags.toList()..sort();
    widget.note.raw[field] = sorted;
    final lastRaw = _app.lastNote['raw'];
    if (lastRaw is Map && asInt(lastRaw['id']) == note.id) {
      lastRaw[field] = sorted;
    }
    final kept = asMap(await _app.store.readJson('notes_library'));
    final row = asList(kept['notes']).whereType<Map>().where((n) => asInt(n['id']) == note.id).firstOrNull;
    if (row == null) return;
    row[field] = sorted;
    await _app.store.writeJson('notes_library', kept);
  }

  // ---- Book view ----
  bool _two = false; // two pages beside each other

  Future<void> _setBook(bool on) async {
    if (on == _book) return;
    await (await SharedPreferences.getInstance()).setString('pp_note_view', on ? 'book' : 'scroll');
    if (!mounted) return;
    if (_print != null || on && BookPrint.of(note) != null) {
      final at = (_book && _two && _open.isNotEmpty) ? _open.last : currentPage;
      _replace(note, _mapped ? mapPage(at, _pages.length, _firstPages) : at); // the other print
      return;
    }
    _setZoom(1);
    setState(() => _book = on);
    if (!on) _scrollBack();
  }

  void _replace(Note n, int page) => Navigator.of(context).pushReplacement(PageRouteBuilder<void>(
        transitionDuration: PPMotion.of(context, PPMotion.medium),
        pageBuilder: (_, __, ___) => NoteReader(note: n, startPage: page),
        transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
      ));

  Note? _beside(int dir) => noteBeside(_all, note, dir);

  void _past(int dir) {
    final n = _beside(dir);
    if (n != null) {
      final pc = asInt(n.raw['page_count']);
      _replace(n, dir > 0 ? 1 : (pc > 0 ? pc : 9999));
    }
  }

  Widget? _titlePage(BuildContext context, int dir) {
    final n = _beside(dir);
    if (n == null) return null;
    final night = comfort == 'night';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(dir > 0 ? 'Next' : 'Before this', style: PPType.body(context, size: 14, color: night ? const Color(0xFFA9A49A) : const Color(0xFF6F6A60))),
          const SizedBox(height: 10),
          Text(n.code.isNotEmpty && !n.title.startsWith(n.code) ? '${n.code} ${n.title}' : n.title,
              textAlign: TextAlign.center, style: PPType.display(context, size: 24, weight: FontWeight.w700).copyWith(color: night ? const Color(0xFFEDE8DD) : const Color(0xFF2B2822))),
        ]),
      ),
    );
  }

  Future<void> _setLantern(bool on) async {
    HapticFeedback.selectionClick();
    setState(() => _lit = on);
    await (await SharedPreferences.getInstance()).setBool('pp_lantern', on);
  }

  Future<void> _loadCanvas() async {
    final cacheKey = 'note_canvas:${_marksId}';
    Map<String, dynamic>? r;
    // Pages drawn offline go out first; what still cannot be sent is shown instead of the older server copy.
    final waiting = <int, Map<String, dynamic>>{};
    Future<void> readWaiting() async {
      waiting.clear();
      final pages = {for (final p in _pages) '$cacheKey:${p.number}': p.number};
      for (final e in await _app.store.readOutbox()) {
        final page = pages[e.dedupeKey];
        if (page != null && e.body != null) waiting[page] = e.body!;
      }
    }

    if (_app.outboxCount > 0) {
      await readWaiting();
      if (waiting.isNotEmpty) {
        await _app.drainOutbox().timeout(const Duration(seconds: 5), onTimeout: () => 0); // do not hold the note back
        await readWaiting();
      }
    }
    try {
      r = asMap(await _app.api.get('/api/notes/${_marksId}/canvas'));
      unawaited(_app.store.writeJson(cacheKey, r));
    } catch (_) {
      final cached = await _app.store.readJson(cacheKey);
      if (cached is Map) r = asMap(cached);
    }
    if (_disposed) return;
    waiting.forEach((page, body) {
      final d = _docs[page];
      if (d == null || (!d.dirty && d.version == 0)) _docFor(page).restoreQueued(body);
    });
    if (r == null) return;
    final pages = asMap(r['pages']);
    final stamps = asMap(r['page_updated_at']);
    for (final p in _pages) {
      final rawPage = pages['${p.number}'];
      List<Map<String, dynamic>> objs;
      String stamp = asStr(stamps['${p.number}']);
      if (rawPage is Map) {
        final pm = asMap(rawPage);
        objs = asList(pm['objects']).map((e) => Map<String, dynamic>.from(asMap(e))).toList();
        if (stamp.isEmpty) stamp = asStr(pm['updated_at']);
      } else {
        objs = asList(rawPage).map((e) => Map<String, dynamic>.from(asMap(e))).toList();
      }
      final existing = _docs[p.number];
      if (existing != null && (existing.dirty || existing.version > 0)) {
        // Never clobber local edits made while canvas was still loading.
        existing.adoptServerBase(objs, stamp);
        continue;
      }
      _docFor(p.number, objs, stamp);
    }
  }

  InkDoc _docFor(int page, [List<Map<String, dynamic>>? objs, String stamp = '']) {
    final existing = _docs[page];
    if (existing != null) return existing;
    final d = InkDoc(objects: objs, baseUpdatedAt: stamp);
    d.addListener(() {
      if (_disposed) return;
      if ((d.dirty || d.selectedId != null) && _activeToolbarDoc != d) {
        _lastDoc = d;
        if (mounted) setState(() {}); // the toolbar works on this page from now on
      }
      if (!d.dirty) return;
      _lastDoc = d;
      _saveTimers[page]?.cancel();
      _saveTimers[page] = Timer(const Duration(milliseconds: 1400), () => _savePage(page));
      if (mounted && _saveLabel != 'Saving…') setState(() => _saveLabel = 'Saving…');
    });
    _docs[page] = d;
    return d;
  }

  @visibleForTesting
  InkDoc? get toolbarPageForTest => _activeToolbarDoc;

  @visibleForTesting
  InkDoc pageForTest(int page) => _docFor(page);

  InkDoc? get _activeToolbarDoc => _lastDoc ?? (_pages.isNotEmpty ? _docFor(currentPage) : null);

  Future<void> _persistLocalCanvasSnapshot() async {
    try {
      final cacheKey = 'note_canvas:${_marksId}';
      final pagesMap = <String, dynamic>{};
      _docs.forEach((p, doc) {
        pagesMap['$p'] = {'objects': doc.objects, 'updated_at': doc.baseUpdatedAt};
      });
      await _app.store.writeJson(cacheKey, {'pages': pagesMap});
    } catch (_) {}
  }

  Future<void> _savePage(int page) async {
    _saveTimers.remove(page);
    if (_disposed) return;
    final d = _docs[page];
    if (d == null || !d.dirty) return;
    if (_savingPages.contains(page)) {
      _queuedSavePages.add(page);
      return;
    }
    if (d.activeStroke) {
      _saveTimers[page] = Timer(const Duration(milliseconds: 500), () => _savePage(page));
      return;
    }
    _savingPages.add(page);
    _queuedSavePages.remove(page);
    final sentVersion = d.version;
    final sentDeletedIds = Set<String>.from(d.deletedIds);
    final payload = d.payload();
    unawaited(_persistLocalCanvasSnapshot());
    try {
      final r = asMap(await _app.api.put('/api/notes/${_marksId}/canvas/$page', payload));
      if (_disposed) {
        if (d.version != sentVersion) {
          await flushDisposeCanvasPage(_app, _marksId, page, d.payloadAfter(r));
        } else {
          unawaited(_app.removeOutboxKey('note_canvas:${_marksId}:$page'));
        }
        return;
      }
      final serverUpd = asStr(r['updated_at'], d.baseUpdatedAt);
      d.baseUpdatedAt = serverUpd;
      if (d.version == sentVersion) {
        // Safe: no new local edits happened while PUT was in flight.
        if (asBool(r['merged']) && r['objects'] is List) {
          d.replaceFromCloud(
            asList(r['objects']).map((e) => Map<String, dynamic>.from(asMap(e))).toList(),
            serverUpd,
          );
        } else {
          d.dirty = false;
          d.deletedIds.clear();
        }
        unawaited(_persistLocalCanvasSnapshot());
        unawaited(_app.removeOutboxKey('note_canvas:${_marksId}:$page'));
        if (mounted) setState(() => _saveLabel = asBool(r['merged']) ? 'Merged & saved' : 'Saved');
      } else {
        // CRITICAL: User resized/edited another object while PUT was in flight!
        // Never overwrite d.objects with pre-edit server snapshot — keep d.dirty = true and flush next!
        d.deletedIds.removeAll(sentDeletedIds);
        if (asBool(r['merged']) && r['objects'] is List) {
          d.adoptServerExtras(asList(r['objects']).map((e) => Map<String, dynamic>.from(asMap(e))).toList());
        }
        d.dirty = true;
        unawaited(_persistLocalCanvasSnapshot());
        _queuedSavePages.add(page);
      }
    } on ApiException catch (e) {
      if (_disposed) {
        // The note is closed: keep the page, with what was drawn since, as closing an unsaved page does
        if (e.status != 409 && (e.isDefinitiveRejection || e.isPageFull)) return;
        await _app.queueOfflineWrite(
          method: 'PUT',
          path: '/api/notes/${_marksId}/canvas/$page',
          body: d.payload(),
          dedupeKey: 'note_canvas:${_marksId}:$page',
        );
      } else if (e.shouldQueue) {
        await _app.queueOfflineWrite(
          method: 'PUT',
          path: '/api/notes/${_marksId}/canvas/$page',
          body: payload,
          dedupeKey: 'note_canvas:${_marksId}:$page',
        );
        if (!_disposed && mounted) setState(() => _saveLabel = 'Saved offline');
      } else if (e.isPageFull) {
        // Keep the strokes on the device (still dirty, snapshot saved) and do not retry until the user erases some.
        d.dirty = true;
        if (mounted) {
          setState(() => _saveLabel = 'Page full');
          toast(context, kPageFullMessage);
        }
      } else if (e.status == 409) {
        // Multi-device conflict: read nested body['cloud']['objects'] (plus legacy fallback) and union-merge.
        final body = e.body ?? const <String, dynamic>{};
        final cloudMap = asMap(body['cloud']);
        final cloudObjs = asList(cloudMap['objects'] ?? body['cloud_objects'] ?? body['objects']).map(asMap).toList();
        final cloudUpdated = asStr(cloudMap['updated_at'], asStr(body['cloud_updated_at'], asStr(body['updated_at'])));
        final mergedById = <String, Map<String, dynamic>>{};
        for (final co in cloudObjs) {
          final id = asStr(co['id']);
          if (id.isNotEmpty && !d.deletedIds.contains(id)) mergedById[id] = Map<String, dynamic>.from(co);
        }
        for (final lo in d.objects) {
          final id = asStr(lo['id']);
          if (id.isNotEmpty) mergedById[id] = Map<String, dynamic>.from(lo);
        }
        final merged = mergedById.values.toList();
        final pendingDeleted = d.deletedIds.toList();
        if (d.version == sentVersion) {
          d.replaceFromCloud(merged, cloudUpdated);
        } else {
          d.adoptServerExtras(cloudObjs); // drawn on meanwhile: the next save must carry the other device's strokes too
          d.baseUpdatedAt = cloudUpdated;
        }
        final mergeSentVersion = d.version;
        unawaited(_persistLocalCanvasSnapshot());
        try {
          final retry = asMap(await _app.api.put('/api/notes/${_marksId}/canvas/$page', {
            'objects': merged,
            'base_updated_at': cloudUpdated,
            'deleted_ids': pendingDeleted,
            'force_resolution': 'merge',
            'client_id': InkDoc.clientId,
          }));
          if (_disposed) {
            if (d.version != mergeSentVersion) await flushDisposeCanvasPage(_app, _marksId, page, d.payloadAfter(retry));
            return;
          }
          d.baseUpdatedAt = asStr(retry['updated_at'], cloudUpdated);
          if (d.version == mergeSentVersion) {
            d.dirty = false;
            d.deletedIds.clear();
            unawaited(_app.removeOutboxKey('note_canvas:${_marksId}:$page'));
            if (mounted) setState(() => _saveLabel = 'Merged & saved');
          } else {
            d.dirty = true;
            _queuedSavePages.add(page);
          }
        } catch (_) {
          final here = d.objects.map((o) => asStr(o['id'])).toSet();
          d.deletedIds.addAll(pendingDeleted.where((id) => !here.contains(id))); // erased strokes stay erased in the next try
          d.dirty = true;
          if (_disposed) {
            await _app.queueOfflineWrite(
              method: 'PUT',
              path: '/api/notes/${_marksId}/canvas/$page',
              body: d.payload(),
              dedupeKey: 'note_canvas:${_marksId}:$page',
            );
          } else {
            if (mounted) setState(() => _saveLabel = 'Not saved');
            _saveTimers[page]?.cancel();
            _saveTimers[page] = Timer(const Duration(seconds: 8), () => _savePage(page));
          }
        }
      } else {
        d.dirty = true;
        if (mounted) setState(() => _saveLabel = 'Not saved');
        if (!_disposed) {
          _saveTimers[page] = Timer(const Duration(seconds: 8), () => _savePage(page));
        }
      }
    } finally {
      _savingPages.remove(page);
    }
    if (!_disposed && _queuedSavePages.remove(page) && (_docs[page]?.dirty ?? false)) {
      _saveTimers[page]?.cancel();
      _saveTimers[page] = Timer(const Duration(milliseconds: 350), () => _savePage(page));
    }
  }

  void _scheduleRender(_PageInfo p, double targetWidth) {
    final widthDiff = (targetWidth - p.renderedWidth).abs();
    final needsRender = p.image == null || widthDiff > 48 || (p.renderedWidth > 0 && widthDiff / p.renderedWidth > 0.12);
    if (!needsRender || p.rendering || p.renderFailed || _pdf == null || _disposed) return;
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
          final desiredPx = (targetWidth * dpr.clamp(1.25, 2.25)).clamp(600.0, 3400.0);
          final scale = (desiredPx / p.width).clamp(1.0, 3.8).toDouble();
          final img = await page.render(
            width: p.width * scale,
            height: p.height * scale,
            format: PdfPageImageFormat.png,
            backgroundColor: '#FFFFFF',
          );
          if (!_disposed && img != null) {
            p.image = img.bytes;
            p.renderedWidth = targetWidth;
            p.renderFailed = false;
            _touchLru(p.number);
          } else if (!_disposed) {
            p.renderFailed = true;
          }
        } finally {
          await page.close();
        }
      } catch (_) {
        p.renderFailed = true;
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

  Future<void> _downloadOffline({bool forceRedownload = false}) async {
    if (_savingOffline) return;
    setState(() => _savingOffline = true);
    try {
      final f = await _offlineFile();
      // Reuse already-loaded PDF bytes on initial download; always fetch fresh bytes on force re-download.
      final cachedBytes = forceRedownload ? null : _loadedPdfBytes;
      final bytes = (cachedBytes != null && Api.isValidPdfBytes(cachedBytes))
          ? cachedBytes
          : await _app.api.downloadNotePdf(note.id, print: _print?.v ?? '');
      final tmp = File('${f.path}.tmp.${DateTime.now().microsecondsSinceEpoch}');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(f.path);
      _loadedPdfBytes = null;
      if (forceRedownload && !_disposed) {
        // Reload vector document from the fresh file while keeping all GoodNotes drawings & margin notes intact
        final nextDoc = await PdfDocument.openFile(f.path);
        final nextPages = <_PageInfo>[];
        for (var i = 1; i <= nextDoc.pagesCount; i++) {
          final p = await nextDoc.getPage(i);
          nextPages.add(_PageInfo(i, p.width, p.height));
          await p.close();
        }
        if (_disposed) {
          await nextDoc.close();
          return;
        }
        final oldPdf = _pdf;
        _pdf = nextDoc;
        _pages
          ..clear()
          ..addAll(nextPages);
        _lruOrder.clear();
        try {
          await oldPdf?.close();
        } catch (_) {}
      }
      if (mounted) {
        setState(() => savedOffline = true);
        toast(context, forceRedownload ? 'Re-downloaded fresh PDF' : 'Downloaded. It opens without internet.');
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, forceRedownload ? 'Couldn\'t re-download PDF' : 'Couldn\'t download PDF offline');
    } finally {
      if (mounted) {
        setState(() => _savingOffline = false);
      } else {
        _savingOffline = false;
      }
    }
  }

  Future<void> _removeOffline() async {
    if (_savingOffline) return;
    setState(() => _savingOffline = true);
    try {
      final f = await _offlineFile();
      if (await f.exists()) await f.delete();
      if (mounted) {
        setState(() => savedOffline = false);
        toast(context, 'Removed offline copy');
      }
    } catch (_) {
      if (mounted) toast(context, 'Couldn\'t remove offline copy');
    } finally {
      if (mounted) {
        setState(() => _savingOffline = false);
      } else {
        _savingOffline = false;
      }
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

  Future<void> _loadVideos() async {
    if (_app.sync == SyncState.offline || NoteVideoCatalog.familyForSubject(note.subject) == null) return;
    final data = await NoteVideoCatalog.load(_app.api);
    if (_disposed || data == null) return;
    final list = NoteVideoCatalog.match(note, data);
    if (list.isEmpty) return;
    final seen = await NoteVideoCatalog.seenIds();
    if (_disposed || !mounted) return;
    setState(() {
      _videos = list;
      _seenVideos = seen;
    });
  }

  void _showVideosSheet() {
    if (_videos.isEmpty) return;
    final totalMin = (_videos.fold<int>(0, (a, v) => a + v.secs) / 60).round().clamp(1, 999);
    PPSheet.show<void>(
      context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        final c = PPColors.of(ctx);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.72),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const SheetHandle(),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Video lessons', style: PPType.display(ctx, size: 19, weight: FontWeight.w600)),
                      Text(
                        '${_videos.length} ${_videos.length == 1 ? 'lesson' : 'lessons'} · ~$totalMin min · Sirius Revision',
                        style: PPType.body(ctx, size: 12.5, color: c.muted),
                      ),
                    ]),
                  ),
                ]),
              ),
              Divider(height: 1, color: c.line),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
                  itemCount: _videos.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final v = _videos[i];
                    final watched = _seenVideos.contains(v.id);
                    return Material(
                      color: c.paper,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () async {
                          final uri = Uri.parse('https://www.youtube.com/watch?v=${Uri.encodeComponent(v.id)}');
                          await NoteVideoCatalog.markSeen(v.id);
                          if (mounted) setState(() => _seenVideos = {..._seenVideos, v.id});
                          if (ctx.mounted) setSt(() {});
                          final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
                          if (!ok && mounted) toast(context, 'Could not open YouTube.');
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: watched ? c.accent.withValues(alpha: 0.45) : c.line),
                          ),
                          child: Row(children: [
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: watched ? c.accentSoft : c.surface2,
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: watched
                                  ? PPIcon('check', size: 15, color: c.accent)
                                  : PPIcon('play', size: 13, color: c.ink),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(v.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                                    style: PPType.body(ctx, size: 14, weight: FontWeight.w500, height: 1.25)),
                                const SizedBox(height: 2),
                                Row(children: [
                                  MonoLabel(v.durationLabel, size: 10.5, color: c.muted),
                                  if (v.hl) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(4)),
                                      child: MonoLabel('HL', size: 9.5, color: c.accent),
                                    ),
                                  ],
                                  if (watched) ...[
                                    const SizedBox(width: 6),
                                    MonoLabel('Watched', size: 10, color: c.accent),
                                  ],
                                ]),
                              ]),
                            ),
                            const SizedBox(width: 8),
                            PPIcon('chev-right', size: 15, color: c.muted),
                          ]),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ]),
          ),
        );
      }),
    );
  }

  Future<void> _practise() async {
    try {
      final r = asMap(await _app.api.get('/api/bank', query: {
        'subject': note.subject,
        'topic': note.topic,
        'note_key': '${note.id}',
        'sort': 'weakest',
        'page': '1',
        'page_size': '6',
        'include_facets': '0',
      }));
      final qs = asList(r['questions']).map((e) => Question(asMap(e))).toList();
      if (!mounted) return;
      if (qs.isEmpty) {
        toast(context, 'No questions for ${note.title.isNotEmpty ? note.title : note.topic} yet.');
        return;
      }
      final matchMode = asStr(r['topic_match_mode']);
      final resolvedLabel = asStr(r['resolved_topic_label']);
      final sessionTitle = (matchMode == 'unit' && resolvedLabel.isNotEmpty) ? resolvedLabel : (note.title.isNotEmpty ? note.title : note.topic);
      if (matchMode == 'unit' && resolvedLabel.isNotEmpty) {
        toast(context, 'Practising $resolvedLabel questions');
      }
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => PracticeSession(title: sessionTitle, questions: qs)));
    } on ApiException catch (e) {
      if (e.offline || e.status == 502 || e.status == 503 || e.status == 504) {
        var local = await _app.store.queryOfflineBank(
          subject: note.subject,
          topics: [note.topic],
          sort: 'weakest',
          page: 1,
          pageSize: 6,
        );
        var qs = asList(local['questions']).map((x) => Question(asMap(x))).toList();
        if (qs.isEmpty && note.subject.isNotEmpty) {
          local = await _app.store.queryOfflineBank(
            subject: note.subject,
            sort: 'weakest',
            page: 1,
            pageSize: 6,
          );
          qs = asList(local['questions']).map((x) => Question(asMap(x))).toList();
        }
        if (!mounted) return;
        if (qs.isEmpty) {
          toast(context, 'No downloaded questions for ${note.title.isNotEmpty ? note.title : note.topic}.');
          return;
        }
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => PracticeSession(title: '${note.title.isNotEmpty ? note.title : note.topic} (Offline)', questions: qs)));
        return;
      }
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _addMarginNote({String quote = ''}) async {
    final quoteCtl = TextEditingController(text: quote);
    final commentCtl = TextEditingController();
    String color = 'amber';
    bool? ok;
    try {
      ok = await PPSheet.show<bool>(
        context,
        showDragHandle: true,
        builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
          final c = PPColors.of(ctx);
          return Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
            child: SingleChildScrollView(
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
                  PPButton('Save note', kind: BtnKind.primary, onPressed: () => Navigator.pop(ctx, true)),
                ]),
              ]),
            ),
          );
        }),
      );
      if (ok != true) return;
      final bodyText = commentCtl.text.trim();
      final quoteText = quoteCtl.text.trim();
      if (bodyText.isEmpty) return;

      // The note's id is chosen here and sent with the first try, so a queued retry updates this same note
      // instead of adding a second one if the first try did reach the server.
      final localId = 'local_${DateTime.now().millisecondsSinceEpoch}_${Api.newIdempotencyKey().substring(0, 8)}';
      final payload = {
        'annotation_id': localId,
        'page_num': currentPage,
        'anchor_offset': currentPage * 1000000,
        'quote_text': quoteText,
        'body': bodyText,
        'color': color,
      };
      try {
        final r = asMap(await _app.write(() => _app.api.post('/api/notes/${_marksId}/annotations', payload)));
        if (!mounted) return;
        setState(() {
          if (r['annotations'] != null) {
            annotations = asList(r['annotations']).map(asMap).toList();
          } else if (r['annotation'] != null) {
            annotations.add(asMap(r['annotation']));
          }
        });
      } on ApiException catch (e) {
        if (e.shouldQueue) {
          await _app.queueOfflineWrite(
            method: 'POST',
            path: '/api/notes/${_marksId}/annotations',
            body: {...payload, 'annotation_id': localId},
            dedupeKey: 'note_ann:$localId',
          );
          if (mounted) {
            setState(() => annotations.add({...payload, 'annotation_id': localId}));
            toast(context, 'Saved on this phone. It is sent when you are online.');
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
      if (e.shouldQueue) {
        await _app.queueOfflineWrite(
          method: 'DELETE',
          path: '/api/notes/annotations/${Uri.encodeComponent(annId)}',
          dedupeKey: 'note_ann_del:$annId',
        );
        if (mounted) {
          setState(() => annotations.removeWhere((x) => _annotationId(x) == annId));
          toast(context, 'Removed on this phone. Other devices follow when you are online.');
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
    PPSheet.show<void>(
      context,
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
    PPSheet.show<void>(
      context,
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
                onTap: _pages.isNotEmpty && _annotationPage(a) > 0
                    ? () {
                        Navigator.pop(ctx);
                        _jumpToPage(_annotationPage(a));
                      }
                    : null,
                onDelete: () async {
                  await _deleteMarginNote(a);
                  if (ctx.mounted) setSt(() {});
                },
              ),
          ]);
        }),
      ),
    );
  }

  int _annotationPage(Map<String, dynamic> a) {
    final direct = asInt(a['page_num']);
    if (direct > 0) return direct;
    final off = asInt(a['anchor_offset']);
    return off >= 1000000 ? off ~/ 1000000 : 0;
  }

  Widget _marginCard(BuildContext context, PPColors c, Map<String, dynamic> a,
      {VoidCallback? onTap, VoidCallback? onDelete}) {
    final text = asStr(a['body'], asStr(a['comment_text']));
    final pg = _annotationPage(a);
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
        // Maps #FFFFFF -> #1F1F1E (lifted cleanly above #111110 scaffold so left text edges never crush)
        return const ColorFilter.matrix(<double>[
          -0.88, 0, 0, 0, 255, //
          0, -0.88, 0, 0, 255,
          0, 0, -0.88, 0, 254,
          0, 0, 0, 1, 0,
        ]);
      case 'ivory':
        return const ColorFilter.mode(Color(0xFFF6EBD3), BlendMode.multiply);
      default:
        return _lit ? const ColorFilter.mode(Color(0xFFF8E9C9), BlendMode.multiply) : null;
    }
  }

  void _showOptions() {
    PPSheet.show<void>(
      context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        void both(VoidCallback fn) {
          setState(fn);
          if (ctx.mounted) setSt(() {});
        }

        final c = PPColors.of(ctx);
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const SheetHandle(),
              if (_pages.isNotEmpty) ...[
                const MonoLabel('View'),
                const SizedBox(height: 8),
                WideSegmented<bool>(
                  options: const [(false, 'Scroll'), (true, 'Book')],
                  value: _book,
                  onChanged: (v) {
                    Navigator.pop(ctx);
                    _setBook(v);
                  },
                ),
                const SizedBox(height: 18),
              ],
              if (_flags.isNotEmpty) ...[
                const MonoLabel('Bookmarks'),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final p in _flags.toList()..sort())
                    PPChip('Page $p', selected: false, onTap: () {
                      Navigator.pop(ctx);
                      _jumpToPage(p);
                    }),
                ]),
                const SizedBox(height: 18),
              ],
              const MonoLabel('Page colour'),
              const SizedBox(height: 8),
              WideSegmented<String>(
                options: const [('paper', 'Paper'), ('ivory', 'Ivory'), ('night', 'Night')],
                value: comfort,
                onChanged: (v) => both(() => comfort = v),
              ),
              const SizedBox(height: 14),
              Semantics(
                button: true,
                toggled: _lit,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    _setLantern(!_lit);
                    setSt(() {});
                  },
                  child: Row(children: [
                    RouteLantern(lit: _lit, width: 34),
                    const SizedBox(width: 12),
                    Expanded(child: Text('Lantern', style: PPType.body(ctx, size: 15, weight: FontWeight.w600))),
                    Text(_lit ? 'Put it out' : 'Light it', style: PPType.body(ctx, size: 14, weight: FontWeight.w600, color: c.accent)),
                  ]),
                ),
              ),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: Text('Zoom (or pinch with 2 fingers)', style: PPType.body(ctx, size: 14))),
                Container(
                  decoration: BoxDecoration(color: c.paper, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(14)),
                  child: Row(children: [
                    IconButton(
                      tooltip: 'Smaller',
                      onPressed: zoom > _kMinZoom
                          ? () {
                              _setZoom(zoom - 0.25);
                              setSt(() {});
                            }
                          : null,
                      icon: PPIcon('zoom-out', size: 18, color: zoom > _kMinZoom ? c.ink : c.muted),
                    ),
                    SizedBox(
                      width: 48,
                      child: Text('${(zoom * 100).round()}%', textAlign: TextAlign.center, style: PPType.body(ctx, size: 14, weight: FontWeight.w600)),
                    ),
                    IconButton(
                      tooltip: 'Larger',
                      onPressed: zoom < _kMaxZoom
                          ? () {
                              _setZoom(zoom + 0.25);
                              setSt(() {});
                            }
                          : null,
                      icon: PPIcon('zoom-in', size: 18, color: zoom < _kMaxZoom ? c.ink : c.muted),
                    ),
                  ]),
                ),
              ]),
              if (note.hasPdf) ...[
                const SizedBox(height: 10),
                if (!savedOffline)
                  PPButton(
                    _savingOffline ? 'Downloading…' : 'Download for offline',
                    icon: 'download',
                    kind: BtnKind.outline,
                    expand: true,
                    height: 46,
                    busy: _savingOffline,
                    onPressed: _savingOffline
                        ? null
                        : () async {
                            await _downloadOffline(forceRedownload: false);
                            if (ctx.mounted) setSt(() {});
                          },
                  )
                else
                  Container(
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: c.surface2,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: c.line),
                    ),
                    child: Row(children: [
                      Icon(Icons.check_circle_rounded, size: 17, color: c.ok.withValues(alpha: 0.82)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _savingOffline ? 'Refreshing…' : 'Downloaded',
                          style: PPType.body(ctx, size: 14, weight: FontWeight.w600, color: c.muted),
                        ),
                      ),
                      Opacity(
                        opacity: _savingOffline ? 0.35 : 0.48,
                        child: IconButton(
                          tooltip: 'Force re-download fresh PDF',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                          onPressed: _savingOffline
                              ? null
                              : () async {
                                  await _downloadOffline(forceRedownload: true);
                                  if (ctx.mounted) setSt(() {});
                                },
                          icon: Icon(Icons.refresh_rounded, size: 18, color: c.ink),
                        ),
                      ),
                      Opacity(
                        opacity: _savingOffline ? 0.35 : 0.42,
                        child: IconButton(
                          tooltip: 'Remove offline copy',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                          onPressed: _savingOffline
                              ? null
                              : () async {
                                  await _removeOffline();
                                  if (ctx.mounted) setSt(() {});
                                },
                          icon: Icon(Icons.delete_outline_rounded, size: 17, color: c.muted),
                        ),
                      ),
                    ]),
                  ),
              ],
              if (note.keyTerms.isNotEmpty) ...[
                const SizedBox(height: 10),
                PPButton('Sections · ${note.keyTerms.length}', icon: 'toc', expand: true, height: 46, onPressed: () {
                  Navigator.pop(ctx);
                  _showToc();
                }),
              ],
              if (_videos.isNotEmpty) ...[
                const SizedBox(height: 10),
                PPButton('Video lessons · ${_videos.length}', icon: 'play', expand: true, height: 48, onPressed: () {
                  Navigator.pop(ctx);
                  _showVideosSheet();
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

  /// Same estimate as the website: about 1.3 minutes a page.
  String _minutesLeft() {
    final left = ((_pages.length - currentPage + 1) * 1.3).round().clamp(1, 999);
    return currentPage >= _pages.length ? 'last page' : '~$left min left';
  }

  Color get _sheetColor => switch (comfort) { 'night' => const Color(0xFF1F1F1E), 'ivory' => const Color(0xFFF6EBD3), _ => _lit ? const Color(0xFFF8E9C9) : Colors.white };

  /// Asks for a sharper picture of the page after this frame, when it needs one.
  void _want(_PageInfo p, double pageW) {
    final diff = (pageW - p.renderedWidth).abs();
    if (p.renderFailed || p.image != null && diff <= 48 && (p.renderedWidth <= 0 || diff / p.renderedWidth <= 0.12)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_disposed) _scheduleRender(p, pageW);
    });
  }

  /// One page: its picture, the tooth of the paper, what was drawn on it and its bookmark.
  Widget _sheet(_PageInfo p, double pageW) {
    final c = PPColors.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final h = pageW * p.height / p.width;
    Widget img = p.image == null
        ? Container(
            color: _sheetColor,
            child: Center(
              child: p.renderFailed
                  ? TextButton.icon(
                      onPressed: () {
                        setState(() => p.renderFailed = false);
                        _scheduleRender(p, pageW);
                      },
                      icon: Icon(Icons.refresh_rounded, size: 18, color: c.muted),
                      label: Text('Retry page ${p.number}', style: PPType.body(context, size: 13, color: c.muted)),
                    )
                  : const CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        : Image.memory(
            p.image!,
            width: pageW,
            height: h,
            cacheWidth: (pageW * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 4096),
            fit: BoxFit.fill,
            gaplessPlayback: true,
          );
    final f = _comfortFilter;
    if (f != null && p.image != null) img = ColorFiltered(colorFilter: f, child: img);
    if (comfort != 'night') {
      img = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: const BoxDecoration(image: DecorationImage(image: AssetImage('assets/paper.webp'), repeat: ImageRepeat.repeat, scale: 2)),
        child: img,
      );
    }
    return Container(
      width: pageW,
      height: h,
      decoration: BoxDecoration(
        color: _sheetColor,
        borderRadius: _book ? null : BorderRadius.circular(wide ? 6 : 4),
        border: comfort == 'night' ? Border.all(color: Colors.white.withValues(alpha: 0.08), width: 0.75) : null,
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 3, offset: const Offset(0, 1))],
      ),
      clipBehavior: _book ? Clip.hardEdge : Clip.antiAlias, // the paper's tint and a ribbon on its way in stay on the page
      child: Stack(fit: StackFit.expand, children: [
        InkLayer(doc: _docFor(p.number), tools: tools, nightInvert: comfort == 'night', child: img),
        Positioned(
          top: 0,
          right: pageW * .07,
          child: IgnorePointer(
            child: AnimatedSlide(
              offset: Offset(0, _flags.contains(p.number) ? 0 : -1.05),
              duration: PPMotion.of(context, const Duration(milliseconds: 380)),
              curve: Curves.easeOutCubic,
              child: CustomPaint(size: Size(pageW * .045, pageW * .13), painter: _Ribbon(c.accent)),
            ),
          ),
        ),
      ]),
    );
  }

  /// Book view: one page on a phone, two where there is room, and how to turn them.
  Widget _bookView(BuildContext context, BoxConstraints cons, PPColors c) {
    final first = _pages.first, ratio = first.height / first.width;
    _two = cons.maxWidth >= 880;
    final n = _two ? 2 : 1, pad = _two ? 24.0 : 8.0;
    final roomH = math.max(120.0, cons.maxHeight - (annotating ? 168 : 48) - 10);
    // up to one and a half screens tall, so the print stays large enough to read; the rest is a short scroll away
    _viewportW = cons.maxWidth;
    _basePageW = math.min((cons.maxWidth - pad * 2) / n, math.max(240, roomH * 1.5 / ratio));
    _pageW = _basePageW * zoom;
    final size = Size(_pageW, _pageW * ratio);
    final here = _open.first;
    for (var p = here - n; p < here + 2 * n; p++) {
      if (p >= 1 && p <= _pages.length) _want(_pages[p - 1], _pageW);
    }
    return AnimatedBuilder(
      animation: tools,
      builder: (context, _) {
        final drawing = annotating && tools.tool != InkTool.read;
        final locked = drawing && !tools.stylusOnly;
        final physics = locked ? const NeverScrollableScrollPhysics() : const ClampingScrollPhysics();
        final last = _open.last;
        Widget arrow(int dir) {
          final more = dir > 0 ? last < _pages.length : here > 1;
          final ok = more || _beside(dir) != null;
          return IconButton(
            tooltip: dir > 0 ? (more ? 'Next page' : 'Next note') : (more ? 'Previous page' : 'Previous note'),
            onPressed: ok ? () => _turner.turn(dir) : null,
            icon: PPIcon(dir > 0 ? 'chev-right' : 'chev-left', size: 20, color: ok ? c.ink : c.muted.withValues(alpha: .4)),
          );
        }

        final pages = Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _handleMultiTouchDown,
          onPointerMove: _handleMultiTouchMove,
          onPointerUp: _handleMultiTouchUp,
          onPointerCancel: _handleMultiTouchUp,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onDoubleTapDown: annotating ? null : (d) => _setZoom(zoom > 1.25 ? 1.0 : 2.0, focalViewport: d.localPosition),
            child: SingleChildScrollView(
              controller: _hScroll,
              scrollDirection: Axis.horizontal,
              physics: zoom > 1.01 ? physics : const NeverScrollableScrollPhysics(),
              child: SizedBox(
                width: math.max(cons.maxWidth, _pageW * n + pad * 2),
                height: roomH + 10,
                child: SingleChildScrollView(
                  controller: _scroll,
                  physics: physics,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: roomH + 10),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: BookPages(
                          controller: _turner,
                          page: currentPage,
                          count: _pages.length,
                          two: _two,
                          size: size,
                          paper: _sheetColor,
                          drag: !drawing && zoom <= 1.01,
                          onPage: _bookAt,
                          onPast: _past,
                          beyond: _titlePage,
                          builder: (context, p) => _sheet(_pages[p - 1], _pageW),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        return Column(children: [
          Expanded(child: pages),
          // stays in sight while a tall page is scrolled, above the pens while drawing
          SizedBox(
            height: 48,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              arrow(-1),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 92),
                child: Text(last > here ? '$here–$last of ${_pages.length}' : '$here of ${_pages.length}',
                    textAlign: TextAlign.center, style: PPType.body(context, size: 14, color: c.ink2, height: 1.2)),
              ),
              arrow(1),
            ]),
          ),
          if (annotating) const SizedBox(height: 120),
        ]);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_lit) return _screen(context, PPColors.of(context));
    // the lantern's room: dark and warm around lamplit paper
    final dark = PPColors.build(PPTheme.midnight, accentFor(PPTheme.midnight, 'clay'));
    return Theme(data: Theme.of(context).copyWith(extensions: [dark]), child: Builder(builder: (context) => _screen(context, dark)));
  }

  Widget _screen(BuildContext context, PPColors c) {
    final wide = MediaQuery.of(context).size.width >= 700;
    final pageBg = _lit ? const Color(0xFF1B140C) : comfort == 'night' ? const Color(0xFF111110) : (comfort == 'ivory' ? const Color(0xFFF3EDE1) : c.surface2);

    final bar = Container(
      decoration: BoxDecoration(color: c.bg, border: Border(bottom: BorderSide(color: c.line))),
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
      child: Row(children: [
        IconButton(tooltip: 'Back to ${shortSubject(note.subject).isEmpty ? 'notes' : '${shortSubject(note.subject)} shelf'}', onPressed: () => Navigator.of(context).pop(), icon: PPIcon('arrow-left', size: 21, color: c.ink)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(note.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 14.5, weight: FontWeight.w600, height: 1.2)),
            MonoLabel(
              _pages.isNotEmpty
                  ? 'p. $currentPage of ${_pages.length} · ${_minutesLeft()}${zoom > 1.02 ? ' · ${(zoom * 100).round()}%' : ''}'
                  : shortSubject(note.subject),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ]),
        ),
        if (_pages.isNotEmpty)
          IconButton(
            tooltip: _open.any(_flags.contains) ? 'Remove the bookmark' : 'Bookmark this page',
            isSelected: _open.any(_flags.contains),
            onPressed: _toggleFlag,
            icon: CustomPaint(size: const Size(13, 18), painter: _Ribbon(_open.any(_flags.contains) ? c.accent : c.ink, filled: _open.any(_flags.contains))),
          ),
        if (_videos.isNotEmpty && wide)
          IconButton(tooltip: 'Video lessons (${_videos.length})', onPressed: _showVideosSheet, icon: PPIcon('play', size: 19, color: c.accent)),
        if (note.keyTerms.isNotEmpty && _pages.isNotEmpty && wide)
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
                child: SizedBox(width: 48, height: 48, child: Center(child: PPIcon('pen', size: 20, color: annotating ? c.onPrimary : c.ink))),
              ),
            ),
          ),
        IconButton(tooltip: 'Reading options', onPressed: _showOptions, icon: PPIcon('more', size: 21, color: c.ink, stroke: 2.6)),
      ]),
    );

    Widget content;
    if (loading) {
      content = const LoadingView(label: 'Opening note');
    } else if (error != null && _pages.isEmpty && note.html.isEmpty) {
      content = MessageView(title: 'Couldn\'t open this note', body: error);
    } else if (_pages.isNotEmpty) {
      content = LayoutBuilder(builder: (context, cons) {
        if (_book) return _bookView(context, cons, c);
        final hPad = wide ? 24.0 : 8.0;
        final avail = cons.maxWidth - hPad * 2;
        _viewportW = cons.maxWidth;
        _basePageW = wide ? avail.clamp(320.0, 920.0).toDouble() : avail;
        final pageW = _basePageW * zoom;
        _pageW = pageW;

        return AnimatedBuilder(
          animation: tools,
          builder: (context, _) {
            // While drawing with finger (non-stylus-only), lock 1-finger ListView drag so strokes never fight scroll;
            // 2-finger pinch & pan works seamlessly at all times via our Listener above!
            // The hand (read) tool scrolls with one finger even while annotating.
            final lockFingerScroll = annotating && !tools.stylusOnly && tools.tool != InkTool.read;
            final vPhysics = lockFingerScroll ? const NeverScrollableScrollPhysics() : const ClampingScrollPhysics();
            final hPhysics = lockFingerScroll ? const NeverScrollableScrollPhysics() : const ClampingScrollPhysics();

            final list = ListView.builder(
              controller: _scroll,
              physics: vPhysics,
              padding: EdgeInsets.fromLTRB(hPad, 8, hPad, annotating ? 210 : 32),
              itemCount: _pages.length,
              itemBuilder: (context, i) {
                final p = _pages[i];
                _want(p, pageW);
                return Padding(padding: const EdgeInsets.only(bottom: 10), child: Center(child: _sheet(p, pageW)));
              },
            );

            final scrollable = SingleChildScrollView(
              controller: _hScroll,
              scrollDirection: Axis.horizontal,
              physics: zoom > 1.01 ? hPhysics : const NeverScrollableScrollPhysics(),
              child: SizedBox(
                width: math.max(cons.maxWidth, pageW + hPad * 2),
                height: cons.maxHeight,
                child: list,
              ),
            );

            return Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _handleMultiTouchDown,
              onPointerMove: _handleMultiTouchMove,
              onPointerUp: _handleMultiTouchUp,
              onPointerCancel: _handleMultiTouchUp,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onDoubleTapDown: annotating
                    ? null
                    : (d) => _setZoom(zoom > 1.25 ? 1.0 : 2.0, focalViewport: d.localPosition),
                child: ScrollConfiguration(
                  behavior: ScrollConfiguration.of(context).copyWith(
                    dragDevices: tools.stylusOnly && annotating
                        ? {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad}
                        : {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad, PointerDeviceKind.stylus},
                  ),
                  child: scrollable,
                ),
              ),
            );
          },
        );
      });
    } else {
      final htmlNight = comfort == 'night';
      final htmlIvory = comfort == 'ivory';
      final isPlum = _app.theme == PPTheme.plum;
      final htmlTheme = htmlNight ? (isPlum ? PPTheme.plum : PPTheme.midnight) : PPTheme.light;
      final htmlBg = htmlNight
          ? (isPlum ? const Color(0xFF221729) : const Color(0xFF1F1F1E))
          : (htmlIvory ? const Color(0xFFF6EBD3) : Colors.white);
      content = ListView(
        padding: EdgeInsets.fromLTRB(wide ? 40 : 10, 10, wide ? 40 : 10, 36),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Container(
                padding: EdgeInsets.all(wide ? 36 : 18),
                decoration: BoxDecoration(
                  color: htmlBg,
                  borderRadius: BorderRadius.circular(8),
                  border: htmlNight ? Border.all(color: Colors.white.withValues(alpha: 0.08)) : null,
                  boxShadow: [
                    BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 3, offset: const Offset(0, 1)),
                  ],
                ),
                child: Theme(
                  data: Theme.of(context).copyWith(extensions: [PPColors.build(htmlTheme, accentFor(htmlTheme, 'clay'))]),
                  child: Builder(builder: (ctx) => HtmlNoteView(note.html, scale: zoom)),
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
          if (_lit)
            const Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(gradient: RadialGradient(center: Alignment(.75, -.7), radius: 1.3, colors: [Color(0x66E9A24A), Color(0x22C97B2E), Color(0x00000000)], stops: [0, .45, 1])),
                ),
              ),
            ),
          Column(children: [
            bar,
            if (_pages.length > 1)
              Semantics(
                label: 'Read $currentPage of ${_pages.length} pages',
                child: LinearProgressIndicator(
                  value: currentPage / _pages.length,
                  minHeight: 3,
                  color: c.accent,
                  backgroundColor: c.line,
                ),
              ),
            Expanded(child: content),
            if (!annotating)
              ActionBar(border: true, children: [
                PPButton(
                  annotations.isEmpty ? 'Add note' : '${annotations.length} note${annotations.length == 1 ? '' : 's'}',
                  icon: 'note',
                  height: 48,
                  onPressed: annotations.isEmpty ? _addMarginNote : _showMarginNotes,
                ),
                const SizedBox(width: 10),
                Expanded(child: PPButton('Practise this topic', kind: BtnKind.primary, expand: true, height: 48, onPressed: _practise)),
              ]),
          ]),
          // Subtle floating Zoom Reset pill when zoomed in (bottom-right so it never collides with top header)
          if (_pages.isNotEmpty && zoom > 1.03)
            Positioned(
              bottom: annotating ? 132 : 76,
              right: 12,
              child: Material(
                color: const Color(0xDD1D1C1A),
                borderRadius: BorderRadius.circular(99),
                child: InkWell(
                  borderRadius: BorderRadius.circular(99),
                  onTap: () => _setZoom(1.0),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Text(
                      '${(zoom * 100).round()}% · Reset',
                      style: PPType.mono(context, size: 11, color: const Color(0xFFF1EEE8), weight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
            ),
          if (!annotating)
            DataBookletEdge(subject: note.subject, paper: 'Paper 2', year: 2025),
          if (annotating)
            Positioned(
              left: 10,
              right: 10,
              bottom: 14 + MediaQuery.of(context).padding.bottom,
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

/// A ribbon bookmark hanging from the top edge; [filled] false draws its outline for the button.
class _Ribbon extends CustomPainter {
  final Color color;
  final bool filled;
  const _Ribbon(this.color, {this.filled = true});

  @override
  void paint(Canvas canvas, Size s) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(s.width, 0)
      ..lineTo(s.width, s.height)
      ..lineTo(s.width / 2, s.height - s.width * .42)
      ..lineTo(0, s.height)
      ..close();
    if (!filled) {
      canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.7
            ..strokeJoin = StrokeJoin.round);
      return;
    }
    canvas.drawPath(path, Paint()..color = color);
    // the weave: a lighter thread along each side
    final thread = Paint()
      ..color = Colors.white.withValues(alpha: .28)
      ..strokeWidth = s.width * .06;
    for (final x in [s.width * .16, s.width * .84]) {
      canvas.drawLine(Offset(x, 0), Offset(x, s.height - s.width * .36), thread);
    }
  }

  @override
  bool shouldRepaint(_Ribbon old) => old.color != color || old.filled != filled;
}
