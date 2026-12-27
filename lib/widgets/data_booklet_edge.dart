import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';

import '../core/api.dart';
import '../core/offline_store.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';

class DataBookletSection {
  final String label;
  final int page;
  const DataBookletSection({required this.label, required this.page});

  factory DataBookletSection.fromJson(Map<String, dynamic> j) => DataBookletSection(
        label: asStr(j['label'], 'Section'),
        page: asInt(j['page'], 1),
      );
}

/// Metadata for an official IB Data or Formula Booklet from `/api/data-booklets/manifest`.
class DataBookletMeta {
  final String id;
  final String title;
  final String shortLabel;
  final String spineLabel;
  final String edition;
  final Color accent;
  final List<String> subjectKeywords;
  final List<String> excludeKeywords;
  final List<String> allowedPapers;
  final int paper1MinYear;
  final int defaultPage;
  final List<DataBookletSection> sections;
  final int pages;
  final String version;
  final String url;

  const DataBookletMeta({
    required this.id,
    required this.title,
    required this.shortLabel,
    required this.spineLabel,
    required this.edition,
    required this.accent,
    required this.subjectKeywords,
    required this.excludeKeywords,
    required this.allowedPapers,
    required this.paper1MinYear,
    required this.defaultPage,
    required this.sections,
    required this.pages,
    required this.version,
    required this.url,
  });

  static Color _parseHex(String raw, Color fallback) {
    final s = raw.trim().replaceFirst('#', '');
    if (s.length == 6) {
      final v = int.tryParse('FF$s', radix: 16);
      if (v != null) return Color(v);
    }
    return fallback;
  }

  factory DataBookletMeta.fromJson(Map<String, dynamic> j) {
    final pages = math.max(1, asInt(j['pages'], 1));
    final defPg = asInt(j['default_page'], 1).clamp(1, pages);
    return DataBookletMeta(
      id: asStr(j['id']),
      title: asStr(j['title'], 'IB Data Booklet'),
      shortLabel: asStr(j['short_label'], 'Data Booklet'),
      spineLabel: asStr(j['spine_label'], 'DATA BOOKLET'),
      edition: asStr(j['edition']),
      accent: _parseHex(asStr(j['accent']), const Color(0xFF2563EB)),
      subjectKeywords: asList(j['subject_keywords']).map((e) => '$e'.toLowerCase()).toList(),
      excludeKeywords: asList(j['exclude_keywords']).map((e) => '$e'.toLowerCase()).toList(),
      allowedPapers: asList(j['allowed_papers']).map((e) => '$e'.toLowerCase()).toList(),
      paper1MinYear: asInt(j['paper1_min_year']),
      defaultPage: defPg,
      sections: asList(j['sections']).map((e) => DataBookletSection.fromJson(asMap(e))).toList(),
      pages: pages,
      version: asStr(j['v']),
      url: asStr(j['url']),
    );
  }

  bool matches(String subject, String paper, int year) {
    final subj = ' ${subject.trim().toLowerCase()} ';
    if (subj.trim().isEmpty) return false;
    if (!subjectKeywords.any(subj.contains)) return false;
    if (excludeKeywords.any(subj.contains)) return false;
    final pNorm = paper.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    if (pNorm.isNotEmpty) {
      final isP1Only = pNorm == 'paper 1' || pNorm == 'p1' || pNorm == '1' || pNorm == 'paper 1a' || pNorm == 'p1a';
      if (isP1Only && paper1MinYear > 0 && year > 0 && year < paper1MinYear) return false;
      if (allowedPapers.isNotEmpty && !allowedPapers.any((ap) => pNorm.contains(ap) || ap.contains(pNorm))) {
        if (!RegExp(r'\b(?:paper\s*)?[123][ab]?\b').hasMatch(pNorm)) return false;
      }
    }
    return true;
  }
}

/// Shared periodic manifest registry (refreshes silently every 10 minutes with zero UI flicker,
/// and persists to OfflineStore so offline exam sessions keep booklets available).
class DataBookletRegistry {
  DataBookletRegistry._();
  static final DataBookletRegistry instance = DataBookletRegistry._();

  static const _kManifestCache = 'data_booklets_manifest_v1';

  Map<String, DataBookletMeta> _booklets = const {};
  final Map<String, int> _lastPages = {};
  DateTime? _lastFetch;
  Future<void>? _inflight;

  int initialPageFor(DataBookletMeta meta) {
    final saved = _lastPages[meta.id];
    if (saved != null && saved >= 1 && saved <= meta.pages) return saved;
    return meta.defaultPage.clamp(1, meta.pages);
  }

  void rememberPage(String bookletId, int page) {
    if (bookletId.isNotEmpty && page >= 1) _lastPages[bookletId] = page;
  }

  @visibleForTesting
  void debugSeed(Map<String, dynamic> manifest) {
    _parseManifestMap(manifest);
    _lastFetch = DateTime.now();
  }

  void _parseManifestMap(Map<String, dynamic> raw) {
    final map = asMap(raw['booklets']);
    final next = <String, DataBookletMeta>{};
    for (final entry in map.entries) {
      final m = DataBookletMeta.fromJson(asMap(entry.value));
      if (m.id.isNotEmpty && m.url.isNotEmpty) next[m.id] = m;
    }
    if (next.isNotEmpty) {
      _booklets = next;
    }
  }

  Future<void> ensureLoaded({bool force = false}) async {
    final now = DateTime.now();
    if (!force && _lastFetch != null && now.difference(_lastFetch!) < const Duration(minutes: 10) && _booklets.isNotEmpty) {
      return;
    }
    if (_inflight != null) return _inflight;
    _inflight = _load();
    try {
      await _inflight;
    } finally {
      _inflight = null;
    }
  }

  Future<void> _load() async {
    // Seed from offline disk cache first so offline study sessions still match booklets
    if (_booklets.isEmpty) {
      try {
        final cached = await OfflineStore.instance.readJson(_kManifestCache);
        if (cached is Map) _parseManifestMap(asMap(cached));
      } catch (_) {}
    }
    try {
      final raw = asMap(await Api.instance.get('/api/data-booklets/manifest'));
      _parseManifestMap(raw);
      if (_booklets.isNotEmpty) {
        _lastFetch = DateTime.now();
        unawaited(OfflineStore.instance.writeJson(_kManifestCache, raw));
      }
    } catch (_) {
      // Silently ignore offline / unauthenticated manifest checks
    }
  }

  DataBookletMeta? match(String subject, String paper, int year) {
    for (final m in _booklets.values) {
      if (m.matches(subject, paper, year)) return m;
    }
    return null;
  }

  Future<File?> ensureLocalPdf(DataBookletMeta meta) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final folder = Directory('${dir.path}/pp_data_booklets');
      if (!await folder.exists()) await folder.create(recursive: true);
      final safeVer = meta.version.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
      final file = File('${folder.path}/${meta.id}_$safeVer.pdf');
      if (await file.exists() && await file.length() > 1024) return file;
      final bytes = await Api.instance.bytes(meta.url, withAuth: true, expectPdf: true);
      if (bytes.length <= 1024) return null;
      final tmp = File('${file.path}.tmp.${DateTime.now().microsecondsSinceEpoch}');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(file.path);
      return file;
    } catch (_) {
      return null;
    }
  }
}

/// Non-persistent, rear-right edge-docked IB Data & Formula Booklet overlay.
/// Only mounts when the active question's `{subject, paper, year}` officially allows a booklet.
/// At rest, displays a compact non-blocking rear-edge bookmark tab; on tap/hover/swipe,
/// slides out cleanly along the rear right edge with Section TOC jump, pinch-zoom & 3D page turns.
class DataBookletEdge extends StatefulWidget {
  final String subject;
  final String paper;
  final int year;
  const DataBookletEdge({
    super.key,
    required this.subject,
    required this.paper,
    required this.year,
  });

  @override
  State<DataBookletEdge> createState() => _DataBookletEdgeState();
}

class _DataBookletEdgeState extends State<DataBookletEdge> with SingleTickerProviderStateMixin {
  DataBookletMeta? _meta;
  bool _expanded = false;
  bool _pinned = false;
  bool _tocOpen = false;
  bool _loadingDoc = false;
  bool _failed = false;

  PdfDocument? _doc;
  String _loadedKey = '';
  int _page = 1;
  int _totalPages = 1;
  final Map<int, Uint8List> _pageCache = {};

  Uint8List? _frontBytes;
  Uint8List? _underBytes;
  int _turnDir = 0; // 1 = forward, -1 = backward
  bool _turning = false;
  late final AnimationController _turnCtl;
  final TransformationController _zoomCtl = TransformationController();
  double _zoomScale = 1.0;
  Timer? _retractTimer;

  @override
  void initState() {
    super.initState();
    _turnCtl = AnimationController(vsync: this, duration: PPMotion.long);
    _zoomCtl.addListener(_onZoomChanged);
    _syncMatch();
  }

  void _onZoomChanged() {
    final s = _zoomCtl.value.getMaxScaleOnAxis();
    if ((s - _zoomScale).abs() > 0.04 && mounted) {
      setState(() => _zoomScale = s);
    }
  }

  @override
  void didUpdateWidget(covariant DataBookletEdge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.subject != widget.subject || oldWidget.paper != widget.paper || oldWidget.year != widget.year) {
      _syncMatch();
    }
  }

  bool _disposed = false;
  Future<void> _pdfLock = Future.value();

  Future<T> _serializedPdf<T>(Future<T> Function() op) {
    final next = _pdfLock.then((_) => op());
    _pdfLock = next.then((_) {}, onError: (_) {});
    return next;
  }

  @override
  void dispose() {
    _disposed = true;
    _retractTimer?.cancel();
    _turnCtl.dispose();
    _zoomCtl.removeListener(_onZoomChanged);
    _zoomCtl.dispose();
    final closing = _doc;
    _doc = null;
    if (closing != null) {
      unawaited(_serializedPdf(() => closing.close().catchError((_) {})));
    }
    super.dispose();
  }

  void _resetZoom() {
    _zoomCtl.value = Matrix4.identity();
    if (_zoomScale != 1.0 && mounted) setState(() => _zoomScale = 1.0);
  }

  Future<void> _syncMatch() async {
    await DataBookletRegistry.instance.ensureLoaded();
    if (!mounted) return;
    final next = DataBookletRegistry.instance.match(widget.subject, widget.paper, widget.year);
    final changed = next?.id != _meta?.id || next?.version != _meta?.version;
    setState(() {
      _meta = next;
      if (next == null) {
        _expanded = false;
        _pinned = false;
        _tocOpen = false;
      } else if (changed) {
        _page = DataBookletRegistry.instance.initialPageFor(next);
        _totalPages = next.pages;
        _tocOpen = false;
      }
    });
    if (changed && _expanded && next != null) {
      unawaited(_openBooklet(next));
    }
  }

  void _setExpanded(bool next) {
    _retractTimer?.cancel();
    if (next == _expanded) return;
    setState(() {
      _expanded = next;
      if (!next) _tocOpen = false;
    });
    if (next && _meta != null) {
      unawaited(_openBooklet(_meta!));
    }
  }

  void _scheduleRetract() {
    _retractTimer?.cancel();
    if (_pinned || _tocOpen) return;
    _retractTimer = Timer(const Duration(milliseconds: 420), () {
      if (mounted && !_turning && !_pinned && !_tocOpen) _setExpanded(false);
    });
  }

  int _openGen = 0;

  Future<void> _openBooklet(DataBookletMeta meta) async {
    final myGen = ++_openGen;
    final key = '${meta.id}:${meta.version}';
    if (_loadedKey == key && _doc != null) {
      if (_loadingDoc || _failed) {
        // Back before the other booklet was open: that one no longer ends the waiting
        setState(() {
          _loadingDoc = false;
          _failed = false;
        });
      }
      if (_frontBytes == null) {
        final b = await _renderPage(_page);
        if (mounted && myGen == _openGen) setState(() => _frontBytes = b);
      }
      return;
    }
    setState(() {
      _loadingDoc = true;
      _failed = false;
    });
    final file = await DataBookletRegistry.instance.ensureLocalPdf(meta);
    if (!mounted || myGen != _openGen) return;
    if (file == null) {
      setState(() {
        _loadingDoc = false;
        _failed = true;
      });
      return;
    }
    try {
      final oldDoc = _doc;
      final opened = await PdfDocument.openFile(file.path);
      if (!mounted || myGen != _openGen) {
        await opened.close();
        return;
      }
      if (oldDoc != null) {
        // From here on the old booklet is gone: going back to it opens it again
        _doc = null;
        _loadedKey = '';
        await _serializedPdf(() => oldDoc.close());
        if (!mounted || myGen != _openGen) {
          await opened.close();
          return;
        }
      }
      _doc = opened;
      _loadedKey = key;
      _pageCache.clear();
      _totalPages = math.max(1, opened.pagesCount);
      _page = DataBookletRegistry.instance.initialPageFor(meta).clamp(1, _totalPages);
      _resetZoom();
      final first = await _renderPage(_page);
      if (!mounted || myGen != _openGen) return;
      setState(() {
        _frontBytes = first;
        _loadingDoc = false;
        _failed = first == null;
      });
      _prewarmNeighbors();
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingDoc = false;
          _failed = true;
        });
      }
    }
  }

  Future<Uint8List?> _renderPage(int pageNum) async {
    if (_disposed || _doc == null || pageNum < 1 || pageNum > _totalPages) return null;
    if (_pageCache.containsKey(pageNum)) {
      final hit = _pageCache.remove(pageNum)!;
      _pageCache[pageNum] = hit;
      return hit;
    }
    final dpr = mounted ? (MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0) : 2.0;
    return _serializedPdf(() async {
      final doc = _doc;
      if (_disposed || doc == null) return null;
      if (_pageCache.containsKey(pageNum)) return _pageCache[pageNum];
      PdfPage? p;
      try {
        p = await doc.getPage(pageNum);
        if (_disposed) return null;
        final targetW = (520 * dpr.clamp(1.75, 3.0)).clamp(980.0, 1650.0);
        final targetH = targetW * (p.height / math.max(1.0, p.width));
        final img = await p.render(
          width: targetW,
          height: targetH,
          format: PdfPageImageFormat.png,
          backgroundColor: '#FFFFFF',
        );
        final bytes = img?.bytes;
        if (!identical(doc, _doc)) return null; // another booklet was opened meanwhile
        if (bytes != null && !_disposed) {
          _pageCache[pageNum] = bytes;
          while (_pageCache.length > 6) {
            _pageCache.remove(_pageCache.keys.first);
          }
        }
        return bytes;
      } catch (_) {
        return null;
      } finally {
        try {
          await p?.close();
        } catch (_) {}
      }
    });
  }

  void _prewarmNeighbors() {
    for (final p in [_page + 1, _page - 1]) {
      if (p >= 1 && p <= _totalPages && !_pageCache.containsKey(p)) {
        unawaited(_renderPage(p));
      }
    }
  }

  Future<void> _jumpToPage(int targetPage) async {
    if (_turning || _doc == null) return;
    final clamped = targetPage.clamp(1, _totalPages);
    if (clamped == _page) {
      if (_tocOpen) setState(() => _tocOpen = false);
      return;
    }
    setState(() => _tocOpen = false);
    _resetZoom();
    final dir = clamped > _page ? 1 : -1;
    await _animateToPage(clamped, dir);
  }

  Future<void> _turnPage(int dir) async {
    if (_turning || _doc == null) return;
    final nextPage = _page + dir;
    if (nextPage < 1 || nextPage > _totalPages) return;
    _resetZoom();
    await _animateToPage(nextPage, dir);
  }

  Future<void> _animateToPage(int nextPage, int dir) async {
    if (_turning || _doc == null) return;
    _turning = true;
    final key = _loadedKey;
    // The subject changed during the turn: the new booklet's page stays
    bool changed() {
      if (_loadedKey == key) return false;
      setState(() {
        _underBytes = null;
        _turnDir = 0;
      });
      _turnCtl.value = 0;
      return true;
    }

    try {
      final nextBytes = await _renderPage(nextPage);
      if (!mounted || nextBytes == null || changed()) return;

      final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (reduceMotion) {
        setState(() {
          _page = nextPage;
          _frontBytes = nextBytes;
        });
        if (_meta != null) DataBookletRegistry.instance.rememberPage(_meta!.id, nextPage);
        _prewarmNeighbors();
        return;
      }

      if (dir > 0) {
        setState(() {
          _turnDir = 1;
          _underBytes = nextBytes;
        });
        await _turnCtl.forward(from: 0);
        if (!mounted || changed()) return;
        setState(() {
          _page = nextPage;
          _frontBytes = nextBytes;
          _underBytes = null;
          _turnDir = 0;
        });
        _turnCtl.value = 0;
      } else {
        final curBytes = _frontBytes;
        setState(() {
          _turnDir = -1;
          _underBytes = curBytes;
          _frontBytes = nextBytes;
        });
        await _turnCtl.forward(from: 0);
        if (!mounted || changed()) return;
        setState(() {
          _page = nextPage;
          _underBytes = null;
          _turnDir = 0;
        });
        _turnCtl.value = 0;
      }
      if (_meta != null) DataBookletRegistry.instance.rememberPage(_meta!.id, nextPage);
      _prewarmNeighbors();
    } finally {
      _turning = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final meta = _meta;
    if (meta == null) return const SizedBox.shrink();

    final c = PPColors.of(context);
    final mq = MediaQuery.of(context);
    final size = mq.size;
    final isShortLandscape = size.height < 520;
    final isWide = size.width >= 760;

    final availH = math.max(220.0, size.height - mq.padding.top - mq.padding.bottom - 16);
    final panelH = isShortLandscape ? availH.clamp(220.0, 520.0) : (availH * 0.84).clamp(320.0, 680.0);
    final panelW = isWide
        ? (size.width * 0.46).clamp(360.0, 520.0)
        : (size.width * 0.86).clamp(284.0, 440.0);
    const expandedSpineW = 26.0;
    const restingTabW = 28.0;
    const restingTabH = 112.0;

    final shortSubj = meta.id == 'math_aa' ? 'MATH' : meta.id.toUpperCase().substring(0, math.min(4, meta.id.length));

    return Stack(
      children: [
        // Tap anywhere outside the rear booklet smoothly glides it back to its resting bookmark tab
        if (_expanded && !_pinned)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => _setExpanded(false),
              child: const SizedBox.expand(),
            ),
          ),

        // Compact non-blocking resting rear-edge bookmark tab (never covers Next button or full question height!)
        if (!_expanded)
          Positioned(
            right: 0,
            top: mq.padding.top + math.max(56.0, (availH - restingTabH) * 0.56),
            child: MouseRegion(
              onEnter: (_) => _setExpanded(true),
              child: GestureDetector(
                onTap: () => _setExpanded(true),
                onHorizontalDragEnd: (details) {
                  if ((details.primaryVelocity ?? 0) < -120) _setExpanded(true);
                },
                child: PPPressable(
                  pressedScale: PPMotion.pressScaleSmall,
                  child: Container(
                  width: restingTabW,
                  height: restingTabH,
                  clipBehavior: Clip.antiAlias,
                  // One colour all round: a border of several colours is painted with square corners.
                  decoration: BoxDecoration(
                    color: c.paper.withValues(alpha: 0.94),
                    border: Border.all(color: c.line2),
                    borderRadius: const BorderRadius.horizontal(left: Radius.circular(14)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: c.dark ? 0.36 : 0.14),
                        blurRadius: 12,
                        offset: const Offset(-3, 4),
                      ),
                    ],
                  ),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Container(width: 3, color: meta.accent),
                    Expanded(child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(color: meta.accent, shape: BoxShape.circle),
                      ),
                      const SizedBox(height: 6),
                      RotatedBox(
                        quarterTurns: 3,
                        child: Text(
                          '$shortSubj DATA',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textScaler: TextScaler.noScaling,
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.9,
                            color: c.ink,
                          ),
                        ),
                      ),
                    ],
                  )),
                  ]),
                ),
                ),
              ),
            ),
          ),

        // Expanded rear-anchored full-page Data Booklet drawer
        if (_expanded)
          Positioned(
            right: 0,
            top: mq.padding.top + math.max(8.0, (availH - panelH) / 2),
            height: panelH,
            width: expandedSpineW + panelW,
            child: MouseRegion(
              onEnter: (_) => _retractTimer?.cancel(),
              onExit: (_) => _scheduleRetract(),
              child: Material(
                color: Colors.transparent,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Tuck-back spine handle
                    GestureDetector(
                      onTap: () {
                        _pinned = false;
                        _setExpanded(false);
                      },
                      onHorizontalDragEnd: (details) {
                        if ((details.primaryVelocity ?? 0) > 140) {
                          _pinned = false;
                          _setExpanded(false);
                        }
                      },
                      child: Container(
                        width: expandedSpineW,
                        clipBehavior: Clip.antiAlias,
                        // One colour all round: a border of several colours is painted with square corners.
                        decoration: BoxDecoration(
                          color: c.paper,
                          border: Border.all(color: c.line2),
                          borderRadius: const BorderRadius.horizontal(left: Radius.circular(14)),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: c.dark ? 0.42 : 0.18),
                              blurRadius: 20,
                              offset: const Offset(-6, 8),
                            ),
                          ],
                        ),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Container(width: 3, color: meta.accent),
                    Expanded(child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.chevron_right_rounded, size: 17, color: c.muted),
                            const SizedBox(height: 6),
                            RotatedBox(
                              quarterTurns: 3,
                              child: Text(
                                meta.spineLabel,
                                style: TextStyle(
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.0,
                                  color: c.muted,
                                ),
                              ),
                            ),
                          ],
                        )),
                  ]),
                      ),
                    ),

                    // Rear-anchored full-page panel
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: c.paper,
                          border: Border(
                            top: BorderSide(color: c.line),
                            bottom: BorderSide(color: c.line),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: c.dark ? 0.5 : 0.22),
                              blurRadius: 32,
                              offset: const Offset(-10, 12),
                            ),
                          ],
                        ),
                        child: Stack(
                          children: [
                            Column(
                              children: [
                                // Compact Header with TOC jump + Pin
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: c.bg,
                                    border: Border(bottom: BorderSide(color: c.line)),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              meta.shortLabel,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: PPType.body(context, size: 12.5, weight: FontWeight.w700),
                                            ),
                                            if (meta.edition.isNotEmpty && !isShortLandscape)
                                              Text(
                                                meta.edition,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: PPType.body(context, size: 10.5, color: c.muted),
                                              ),
                                          ],
                                        ),
                                      ),
                                      _NavBtn(
                                        icon: Icons.chevron_left_rounded,
                                        enabled: _page > 1 && !_turning,
                                        onTap: () => _turnPage(-1),
                                      ),
                                      const SizedBox(width: 4),
                                      InkWell(
                                        onTap: () => setState(() => _tocOpen = !_tocOpen),
                                        borderRadius: BorderRadius.circular(7),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: _tocOpen ? meta.accent.withValues(alpha: 0.16) : c.paper,
                                            borderRadius: BorderRadius.circular(7),
                                            border: Border.all(color: _tocOpen ? meta.accent : c.line),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                '$_page/$_totalPages',
                                                style: PPType.mono(context, size: 11, weight: FontWeight.w700),
                                              ),
                                              const SizedBox(width: 2),
                                              Icon(
                                                _tocOpen ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                                                size: 14,
                                                color: c.muted,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      _NavBtn(
                                        icon: Icons.chevron_right_rounded,
                                        enabled: _page < _totalPages && !_turning,
                                        onTap: () => _turnPage(1),
                                      ),
                                      const SizedBox(width: 4),
                                      _NavBtn(
                                        icon: _pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                                        enabled: true,
                                        active: _pinned,
                                        accent: meta.accent,
                                        onTap: () => setState(() => _pinned = !_pinned),
                                      ),
                                    ],
                                  ),
                                ),

                                // High-DPI Zoomable Page Stage with pixel-calculated click & swipe 3D turns
                                Expanded(
                                  child: Container(
                                    color: c.surface2,
                                    padding: const EdgeInsets.all(6),
                                    child: _loadingDoc
                                        ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                                        : _failed || _frontBytes == null
                                            ? Center(
                                                child: Column(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Text('Could not load booklet', style: PPType.body(context, size: 13, color: c.muted)),
                                                    const SizedBox(height: 8),
                                                    TextButton(
                                                      onPressed: () => _openBooklet(meta),
                                                      child: const Text('Try again'),
                                                    ),
                                                  ],
                                                ),
                                              )
                                            : LayoutBuilder(
                                                builder: (ctx, box) {
                                                  final isZoomed = _zoomScale > 1.05;
                                                  return Stack(
                                                    children: [
                                                      Center(
                                                        child: InteractiveViewer(
                                                          transformationController: _zoomCtl,
                                                          minScale: 1.0,
                                                          maxScale: 3.2,
                                                          panEnabled: isZoomed,
                                                          child: Builder(builder: (tapCtx) => GestureDetector(
                                                            behavior: HitTestBehavior.opaque,
                                                            onTapUp: isZoomed
                                                                ? null
                                                                : (details) {
                                                                    if (_tocOpen) {
                                                                      setState(() => _tocOpen = false);
                                                                      return;
                                                                    }
                                                                    final nx = details.localPosition.dx / math.max(1.0, tapCtx.size?.width ?? box.maxWidth);
                                                                    _turnPage(nx >= 0.50 ? 1 : -1);
                                                                  },
                                                            onHorizontalDragEnd: isZoomed
                                                                ? null
                                                                : (details) {
                                                                    final vx = details.primaryVelocity ?? 0;
                                                                    if (vx < -180) _turnPage(1);
                                                                    if (vx > 180) _turnPage(-1);
                                                                  },
                                                            child: Container(
                                                              decoration: BoxDecoration(
                                                                color: Colors.white,
                                                                borderRadius: BorderRadius.circular(5),
                                                                boxShadow: [
                                                                  BoxShadow(
                                                                    color: Colors.black.withValues(alpha: 0.14),
                                                                    blurRadius: 12,
                                                                    offset: const Offset(0, 4),
                                                                  ),
                                                                ],
                                                              ),
                                                              clipBehavior: Clip.antiAlias,
                                                              child: AnimatedBuilder(
                                                                animation: _turnCtl,
                                                                builder: (_, __) {
                                                                  final t = PPMotion.easeInOut.transform(_turnCtl.value);
                                                                  final angle = _turnDir == 1
                                                                      ? -math.pi * 0.48 * t
                                                                      : (_turnDir == -1 ? -math.pi * 0.48 * (1 - t) : 0.0);
                                                                  final dpr = MediaQuery.devicePixelRatioOf(ctx);
                                                                  final imgCacheW = (math.max(1.0, box.maxWidth) * dpr).round().clamp(1, 4096);
                                                                  return Stack(
                                                                    alignment: Alignment.center,
                                                                    children: [
                                                                      if (_underBytes != null)
                                                                        Image.memory(
                                                                          _underBytes!,
                                                                          cacheWidth: imgCacheW,
                                                                          fit: BoxFit.contain,
                                                                          gaplessPlayback: true,
                                                                        ),
                                                                      Transform(
                                                                        alignment: Alignment.centerLeft,
                                                                        transform: Matrix4.identity()
                                                                          ..setEntry(3, 2, 0.0009)
                                                                          ..rotateY(angle),
                                                                        child: Image.memory(
                                                                          _frontBytes!,
                                                                          cacheWidth: imgCacheW,
                                                                          fit: BoxFit.contain,
                                                                          gaplessPlayback: true,
                                                                        ),
                                                                      ),
                                                                    ],
                                                                  );
                                                                },
                                                              ),
                                                            ),
                                                          )),
                                                        ),
                                                      ),
                                                      if (isZoomed)
                                                        Positioned(
                                                          right: 8,
                                                          bottom: 8,
                                                          child: Material(
                                                            color: c.ink.withValues(alpha: 0.85),
                                                            borderRadius: BorderRadius.circular(999),
                                                            child: InkWell(
                                                              onTap: _resetZoom,
                                                              borderRadius: BorderRadius.circular(999),
                                                              child: Padding(
                                                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                                                child: Text(
                                                                  'Reset zoom (${_zoomScale.toStringAsFixed(1)}×)',
                                                                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.paper),
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                    ],
                                                  );
                                                },
                                              ),
                                  ),
                                ),

                                // Compact Footer
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: c.bg,
                                    border: Border(top: BorderSide(color: c.line)),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          _zoomScale > 1.05
                                              ? 'Drag to pan · Pinch to zoom'
                                              : 'Tap sides / swipe to turn · Pinch to zoom',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: PPType.body(context, size: 10.5, color: c.muted),
                                        ),
                                      ),
                                      GestureDetector(
                                        onTap: () {
                                          _pinned = false;
                                          _setExpanded(false);
                                        },
                                        child: Text(
                                          'Tuck',
                                          style: PPType.body(context, size: 11, weight: FontWeight.w700, color: meta.accent),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),

                            // Inline Section / TOC Quick-Jump overlay
                            if (_tocOpen)
                              Positioned(
                                top: 44,
                                left: 8,
                                right: 8,
                                bottom: 36,
                                child: Material(
                                  color: c.paper,
                                  elevation: 10,
                                  borderRadius: BorderRadius.circular(12),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: BorderSide(color: c.line),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Column(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: c.bg,
                                          border: Border(bottom: BorderSide(color: c.line)),
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                'JUMP TO SECTION',
                                                style: PPType.mono(context, size: 10.5, weight: FontWeight.w700, color: c.muted),
                                              ),
                                            ),
                                            InkWell(
                                              onTap: () => setState(() => _tocOpen = false),
                                              child: Icon(Icons.close_rounded, size: 16, color: c.muted),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Expanded(
                                        child: ListView(
                                          padding: const EdgeInsets.all(6),
                                          children: [
                                            for (final sec in meta.sections.isNotEmpty
                                                ? meta.sections
                                                : List.generate(_totalPages, (i) => DataBookletSection(label: 'Page ${i + 1}', page: i + 1)))
                                              InkWell(
                                                onTap: () => _jumpToPage(sec.page),
                                                borderRadius: BorderRadius.circular(8),
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                                  decoration: BoxDecoration(
                                                    color: sec.page == _page ? meta.accent.withValues(alpha: 0.14) : Colors.transparent,
                                                    borderRadius: BorderRadius.circular(8),
                                                  ),
                                                  child: Row(
                                                    children: [
                                                      Expanded(
                                                        child: Text(
                                                          sec.label,
                                                          style: PPType.body(
                                                            context,
                                                            size: 12.5,
                                                            weight: sec.page == _page ? FontWeight.w700 : FontWeight.w500,
                                                          ),
                                                        ),
                                                      ),
                                                      Text(
                                                        'p. ${sec.page}',
                                                        style: PPType.mono(context, size: 11, color: c.muted),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _NavBtn extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final bool active;
  final Color? accent;
  final VoidCallback onTap;
  const _NavBtn({
    required this.icon,
    required this.enabled,
    required this.onTap,
    this.active = false,
    this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final tint = active ? (accent ?? c.accent) : c.ink;
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          color: active ? tint.withValues(alpha: 0.15) : c.paper,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: active ? tint : c.line),
        ),
        child: Icon(icon, size: 16, color: enabled ? tint : c.muted.withValues(alpha: 0.35)),
      ),
    );
  }
}
