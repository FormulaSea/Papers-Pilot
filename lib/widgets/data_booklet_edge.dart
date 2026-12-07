import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';

import '../core/api.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';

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

  factory DataBookletMeta.fromJson(Map<String, dynamic> j) => DataBookletMeta(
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
        pages: asInt(j['pages'], 1),
        version: asStr(j['v']),
        url: asStr(j['url']),
      );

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

/// Shared periodic manifest registry (refreshes silently every 10 minutes with zero UI flicker).
class DataBookletRegistry {
  DataBookletRegistry._();
  static final DataBookletRegistry instance = DataBookletRegistry._();

  Map<String, DataBookletMeta> _booklets = const {};
  DateTime? _lastFetch;
  Future<void>? _inflight;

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
    try {
      final raw = asMap(await Api.instance.get('/api/data-booklets/manifest'));
      final map = asMap(raw['booklets']);
      final next = <String, DataBookletMeta>{};
      for (final entry in map.entries) {
        final m = DataBookletMeta.fromJson(asMap(entry.value));
        if (m.id.isNotEmpty && m.url.isNotEmpty) next[m.id] = m;
      }
      if (next.isNotEmpty) {
        _booklets = next;
        _lastFetch = DateTime.now();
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
  Timer? _retractTimer;

  @override
  void initState() {
    super.initState();
    _turnCtl = AnimationController(vsync: this, duration: const Duration(milliseconds: 360));
    _syncMatch();
  }

  @override
  void didUpdateWidget(covariant DataBookletEdge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.subject != widget.subject || oldWidget.paper != widget.paper || oldWidget.year != widget.year) {
      _syncMatch();
    }
  }

  @override
  void dispose() {
    _retractTimer?.cancel();
    _turnCtl.dispose();
    _doc?.close();
    super.dispose();
  }

  Future<void> _syncMatch() async {
    await DataBookletRegistry.instance.ensureLoaded();
    if (!mounted) return;
    final next = DataBookletRegistry.instance.match(widget.subject, widget.paper, widget.year);
    final changed = next?.id != _meta?.id || next?.version != _meta?.version;
    setState(() {
      _meta = next;
      if (next == null) _expanded = false;
    });
    if (changed && _expanded && next != null) {
      unawaited(_openBooklet(next));
    }
  }

  void _setExpanded(bool next) {
    _retractTimer?.cancel();
    if (next == _expanded) return;
    setState(() => _expanded = next);
    if (next && _meta != null) {
      unawaited(_openBooklet(_meta!));
    }
  }

  void _scheduleRetract() {
    _retractTimer?.cancel();
    _retractTimer = Timer(const Duration(milliseconds: 340), () {
      if (mounted && !_turning) _setExpanded(false);
    });
  }

  Future<void> _openBooklet(DataBookletMeta meta) async {
    final key = '${meta.id}:${meta.version}';
    if (_loadedKey == key && _doc != null) {
      if (_frontBytes == null) {
        final b = await _renderPage(_page);
        if (mounted) setState(() => _frontBytes = b);
      }
      return;
    }
    setState(() {
      _loadingDoc = true;
      _failed = false;
    });
    final file = await DataBookletRegistry.instance.ensureLocalPdf(meta);
    if (!mounted) return;
    if (file == null) {
      setState(() {
        _loadingDoc = false;
        _failed = true;
      });
      return;
    }
    try {
      final oldDoc = _doc;
      final newDoc = await PdfDocument.openFile(file.path);
      if (!mounted) {
        await newDoc.close();
        return;
      }
      _doc = newDoc;
      unawaited(oldDoc?.close());
      _loadedKey = key;
      _totalPages = newDoc.pagesCount;
      _page = _page.clamp(1, math.max(1, _totalPages));
      _pageCache.clear();
      final bytes = await _renderPage(_page);
      if (!mounted) return;
      setState(() {
        _frontBytes = bytes;
        _loadingDoc = false;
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
    if (_doc == null || pageNum < 1 || pageNum > _totalPages) return null;
    if (_pageCache.containsKey(pageNum)) return _pageCache[pageNum];
    try {
      final p = await _doc!.getPage(pageNum);
      final targetW = (p.width * 2.0).clamp(720.0, 1400.0);
      final targetH = targetW * (p.height / math.max(1.0, p.width));
      final img = await p.render(
        width: targetW,
        height: targetH,
        format: PdfPageImageFormat.png,
        backgroundColor: '#FFFFFF',
      );
      await p.close();
      if (img == null || img.bytes.isEmpty) return null;
      _pageCache[pageNum] = img.bytes;
      if (_pageCache.length > 6) {
        _pageCache.remove(_pageCache.keys.first);
      }
      return img.bytes;
    } catch (_) {
      return null;
    }
  }

  void _prewarmNeighbors() {
    for (final p in [_page + 1, _page - 1]) {
      if (p >= 1 && p <= _totalPages && !_pageCache.containsKey(p)) {
        unawaited(_renderPage(p));
      }
    }
  }

  Future<void> _turnPage(int dir) async {
    if (_turning || _doc == null) return;
    final nextPage = _page + dir;
    if (nextPage < 1 || nextPage > _totalPages) return;
    _turning = true;
    try {
      final nextBytes = await _renderPage(nextPage);
      if (!mounted || nextBytes == null) return;
      setState(() {
        _turnDir = dir;
        if (dir > 0) {
          _underBytes = nextBytes;
        } else {
          _underBytes = _frontBytes;
          _frontBytes = nextBytes;
        }
      });
      _turnCtl.value = dir > 0 ? 0.0 : 1.0;
      if (dir > 0) {
        await _turnCtl.animateTo(1.0, curve: Curves.easeOutCubic);
        if (!mounted) return;
        setState(() {
          _page = nextPage;
          _frontBytes = nextBytes;
          _underBytes = null;
          _turnDir = 0;
        });
      } else {
        await _turnCtl.animateTo(0.0, curve: Curves.easeOutCubic);
        if (!mounted) return;
        setState(() {
          _page = nextPage;
          _underBytes = null;
          _turnDir = 0;
        });
      }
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
    final sz = MediaQuery.sizeOf(context);
    const spineW = 30.0;
    final panelW = (sz.width * (sz.width >= 760 ? 0.44 : 0.82)).clamp(280.0, 480.0);
    final panelH = (sz.height * 0.78).clamp(380.0, 700.0);
    final shortSubj = meta.id == 'math_aa' ? 'MATH AA' : meta.id.toUpperCase();

    return Stack(
      children: [
        if (_expanded)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => _setExpanded(false),
              child: const SizedBox.expand(),
            ),
          ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 360),
          curve: Curves.easeOutCubic,
          right: _expanded ? 0 : -panelW,
          top: math.max(12.0, (sz.height - panelH) * 0.44),
          width: spineW + panelW,
          height: panelH,
          child: MouseRegion(
            onEnter: (_) => _setExpanded(true),
            onExit: (_) => _scheduleRetract(),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Rear-edge physical spine handle
                GestureDetector(
                  onTap: () => _setExpanded(!_expanded),
                  onHorizontalDragEnd: (d) {
                    if ((d.primaryVelocity ?? 0) < -120) _setExpanded(true);
                    if ((d.primaryVelocity ?? 0) > 120) _setExpanded(false);
                  },
                  child: Container(
                    width: spineW,
                    decoration: BoxDecoration(
                      color: c.paper,
                      borderRadius: const BorderRadius.horizontal(left: Radius.circular(12)),
                      border: Border(
                        left: BorderSide(color: meta.accent, width: 3),
                        top: BorderSide(color: c.line2),
                        bottom: BorderSide(color: c.line2),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: c.dark ? 0.35 : 0.14),
                          blurRadius: 16,
                          offset: const Offset(-4, 6),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(color: meta.accent, shape: BoxShape.circle),
                        ),
                        const SizedBox(height: 10),
                        RotatedBox(
                          quarterTurns: 3,
                          child: Text(
                            '$shortSubj · ${meta.spineLabel}',
                            style: PPType.mono(context, size: 9.5, color: c.ink, weight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Rear-anchored full-page Data Booklet viewer
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: c.paper,
                      border: Border(
                        left: BorderSide(color: c.line),
                        top: BorderSide(color: c.line2),
                        bottom: BorderSide(color: c.line2),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: c.dark ? 0.45 : 0.2),
                          blurRadius: 28,
                          offset: const Offset(-8, 10),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: c.bg,
                            border: Border(bottom: BorderSide(color: c.line)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(meta.shortLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13, weight: FontWeight.w700)),
                                    if (meta.edition.isNotEmpty)
                                      Text(meta.edition, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 11, color: c.muted)),
                                  ],
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                onPressed: _page > 1 ? () => _turnPage(-1) : null,
                                icon: Icon(Icons.chevron_left_rounded, size: 20, color: _page > 1 ? c.ink : c.muted),
                              ),
                              Text('$_page / $_totalPages', style: PPType.mono(context, size: 11.5, color: c.ink)),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                onPressed: _page < _totalPages ? () => _turnPage(1) : null,
                                icon: Icon(Icons.chevron_right_rounded, size: 20, color: _page < _totalPages ? c.ink : c.muted),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Container(
                            color: c.surface2,
                            padding: const EdgeInsets.all(8),
                            alignment: Alignment.center,
                            child: _loadingDoc
                                ? CircularProgressIndicator(strokeWidth: 2, color: meta.accent)
                                : _failed || _frontBytes == null
                                    ? TextButton.icon(
                                        onPressed: () => _openBooklet(meta),
                                        icon: const Icon(Icons.refresh_rounded, size: 16),
                                        label: const Text('Tap to load booklet'),
                                      )
                                    : LayoutBuilder(builder: (ctx, cons) {
                                        return GestureDetector(
                                          onTapUp: (det) {
                                            final nx = det.localPosition.dx / math.max(1.0, cons.maxWidth);
                                            _turnPage(nx >= 0.44 ? 1 : -1);
                                          },
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              borderRadius: BorderRadius.circular(6),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Colors.black.withValues(alpha: 0.16),
                                                  blurRadius: 14,
                                                  offset: const Offset(0, 4),
                                                ),
                                              ],
                                            ),
                                            clipBehavior: Clip.antiAlias,
                                            child: Stack(
                                              fit: StackFit.passthrough,
                                              children: [
                                                if (_underBytes != null)
                                                  Image.memory(_underBytes!, fit: BoxFit.contain, gaplessPlayback: true),
                                                AnimatedBuilder(
                                                  animation: _turnCtl,
                                                  builder: (ctx, child) {
                                                    final t = _turnDir == 0 ? 0.0 : _turnCtl.value;
                                                    final angle = -t * (math.pi * 0.48);
                                                    final m = Matrix4.identity()
                                                      ..setEntry(3, 2, 0.0012)
                                                      ..rotateY(angle);
                                                    return Transform(
                                                      alignment: Alignment.centerLeft,
                                                      transform: m,
                                                      child: child,
                                                    );
                                                  },
                                                  child: Image.memory(_frontBytes!, fit: BoxFit.contain, gaplessPlayback: true),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      }),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: c.bg,
                            border: Border(top: BorderSide(color: c.line)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text('Tap left / right side to turn page', style: PPType.body(context, size: 11, color: c.muted)),
                              ),
                              GestureDetector(
                                onTap: () => _setExpanded(false),
                                child: Text('Tuck away', style: PPType.body(context, size: 11, weight: FontWeight.w600, color: c.accent)),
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
    );
  }
}
