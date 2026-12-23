import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image/image.dart' as img;

import '../core/api.dart';
import '../core/offline_store.dart';
import '../theme/tokens.dart';

/// Runs in a background isolate: trims wasted A4 whitespace margins from scanned IB exam PNG/JPGs
/// so mobile screens display exam text ~1.5x-1.9x larger and edge-to-edge readable without zooming.
Uint8List smartTrimExamImageBytes(Uint8List raw) {
  try {
    final decoded = img.decodeImage(raw);
    if (decoded == null) return raw;
    final w = decoded.width;
    final h = decoded.height;
    if (w < 140 || h < 48) return raw;

    var minX = w;
    var minY = h;
    var maxX = -1;
    var maxY = -1;

    // 2px stride scan is ~4x faster and accurate within 2px for crisp exam scans.
    const step = 2;
    for (var y = 0; y < h; y += step) {
      for (var x = 0; x < w; x += step) {
        final p = decoded.getPixel(x, y);
        if (p.a > 24 && (p.r < 240 || p.g < 240 || p.b < 240)) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }

    if (maxX <= minX || maxY <= minY) return raw;

    const padX = 12;
    const padY = 10;
    var left = (minX - padX).clamp(0, w - 1);
    var top = (minY - padY).clamp(0, h - 1);
    var right = (maxX + padX + step).clamp(left + 1, w);
    var bottom = (maxY + padY + step).clamp(top + 1, h);

    // Guardrail: never over-zoom tiny narrow snippets beyond ~2.3x.
    final minAllowedW = math.min(w, math.max(360, (w * 0.42).round()));
    var cropW = right - left;
    if (cropW < minAllowedW) {
      final extra = minAllowedW - cropW;
      // Keep left-aligned text anchored near the left edge so options don't float right.
      final addLeft = math.min(left, (extra * 0.15).round());
      left -= addLeft;
      right = math.min(w, left + minAllowedW);
      left = math.max(0, right - minAllowedW);
      cropW = right - left;
    }
    final cropH = bottom - top;

    // Skip re-encoding if margins were already tight.
    if (cropW >= (w * 0.93) && cropH >= (h * 0.92)) return raw;

    final cropped = img.copyCrop(decoded, x: left, y: top, width: cropW, height: cropH);
    final encoded = Uint8List.fromList(img.encodePng(cropped, level: 3));
    return encoded.length > raw.length * 2 ? raw : encoded;
  } catch (_) {
    return raw;
  }
}

/// Question / markscheme image from the server (PNG, JPG, SVG, or data: URI),
/// cached on disk for offline speed, automatically smart-trimmed of wasted A4 margins,
/// and rendered crisp edge-to-edge on a clean white exam sheet.
class NetImage extends StatefulWidget {
  final String url;
  final bool allowZoom;

  /// Full-bleed mode removes inner box padding/border so scanned text uses the full phone width.
  final bool bleed;

  /// Automatically trims excessive white margins from scanned exam PNGs/JPGs.
  final bool smartTrim;

  const NetImage(
    this.url, {
    super.key,
    this.allowZoom = true,
    this.bleed = false,
    this.smartTrim = true,
  });

  /// Evicts in-memory image bytes and aspect ratios (called on sign-out, account switch, or memory pressure).
  static void clearCache() => _NetImageState._clearStaticCache();

  @override
  State<NetImage> createState() => _NetImageState();
}

class _NetImageState extends State<NetImage> {
  Uint8List? _bytes;
  String? _svgText;
  bool _loading = false;
  bool _failed = false;

  // Images that scroll back into view must come back at their full height at once.
  // Otherwise a card above the viewport reloads small, then grows, and pushes the
  // list down: scrolling up feels stuck. So keep recent bytes and each image's
  // aspect ratio in memory.
  static final Map<String, Uint8List> _memBytes = <String, Uint8List>{};
  static final Map<String, double> _aspect = <String, double>{};
  static const int _memLimit = 64;
  static const int _memMaxBytes = 24 * 1024 * 1024;
  static int _memTotalBytes = 0;
  int _gen = 0;

  static void _clearStaticCache() {
    _memBytes.clear();
    _aspect.clear();
    _memTotalBytes = 0;
  }

  String get _key => '${widget.url.trim()}#${widget.smartTrim}';

  void _remember(Uint8List bytes) {
    final k = _key;
    final prev = _memBytes.remove(k);
    if (prev != null) _memTotalBytes -= prev.length;
    if (bytes.length <= _memMaxBytes ~/ 2) {
      _memBytes[k] = bytes;
      _memTotalBytes += bytes.length;
      while (_memBytes.length > _memLimit || _memTotalBytes > _memMaxBytes) {
        final oldestKey = _memBytes.keys.first;
        final removed = _memBytes.remove(oldestKey);
        if (removed != null) _memTotalBytes -= removed.length;
      }
    }
    if (!_aspect.containsKey(k)) unawaited(_measure(k, bytes));
  }

  Future<void> _measure(String k, Uint8List bytes) async {
    ui.ImmutableBuffer? buf;
    ui.ImageDescriptor? desc;
    try {
      buf = await ui.ImmutableBuffer.fromUint8List(bytes);
      desc = await ui.ImageDescriptor.encoded(buf);
      if (desc.width > 0 && desc.height > 0) _aspect[k] = desc.width / desc.height;
      if (mounted && k == _key) setState(() {});
    } catch (_) {
    } finally {
      desc?.dispose();
      buf?.dispose();
    }
  }

  @override
  void initState() {
    super.initState();
    final hit = _memBytes[_key];
    if (hit != null) {
      _bytes = hit;
    } else {
      _resolve();
    }
  }

  @override
  void didUpdateWidget(covariant NetImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.smartTrim != widget.smartTrim) {
      _gen++;
      _svgText = null;
      _failed = false;
      final hit = _memBytes[_key];
      if (hit != null) {
        _bytes = hit;
        _loading = false;
      } else {
        _bytes = null;
        _resolve();
      }
    }
  }

  Future<void> _resolve() async {
    final myGen = ++_gen;
    final url = widget.url.trim();
    if (url.isEmpty) {
      setState(() => _failed = true);
      return;
    }
    final lower = url.toLowerCase();
    if (lower.startsWith('data:')) {
      try {
        final comma = url.indexOf(',');
        if (comma < 0) throw const FormatException('Invalid data URI');
        final meta = url.substring(5, comma);
        final data = url.substring(comma + 1);
        if (meta.contains('svg')) {
          final txt = meta.contains('base64') ? utf8.decode(base64Decode(data)) : Uri.decodeComponent(data);
          if (mounted && myGen == _gen) setState(() => _svgText = txt);
        } else {
          var decoded = base64Decode(data);
          if (widget.smartTrim) {
            decoded = await compute(smartTrimExamImageBytes, decoded);
          }
          if (mounted && myGen == _gen) setState(() => _bytes = decoded);
        }
      } catch (_) {
        if (mounted && myGen == _gen) setState(() => _failed = true);
      }
      return;
    }

    setState(() => _loading = true);
    final store = OfflineStore.instance;
    final api = Api.instance;
    final trimKey = '$url#trim_v1';
    try {
      // Fast path: already trimmed & cached on disk!
      if (widget.smartTrim) {
        final trimmedCached = await store.readCachedImage(trimKey);
        if (trimmedCached != null && trimmedCached.isNotEmpty) {
          if (!mounted || myGen != _gen) return;
          setState(() {
            _bytes = trimmedCached;
            _loading = false;
          });
          return;
        }
      }

      var raw = await store.readCachedImage(url);
      if (raw == null) {
        raw = await api.bytes(url, withAuth: api.isSameOrigin(url));
        unawaited(store.writeCachedImage(url, raw));
      }
      if (!mounted || myGen != _gen) return;

      final isSvg = lower.split('?').first.endsWith('.svg') ||
          (raw.length > 5 && utf8.decode(raw.take(64).toList(), allowMalformed: true).contains('<svg'));
      if (isSvg) {
        setState(() {
          _svgText = utf8.decode(raw!, allowMalformed: true);
          _loading = false;
        });
        return;
      }

      Uint8List displayBytes = raw;
      if (widget.smartTrim) {
        displayBytes = await compute(smartTrimExamImageBytes, raw);
        unawaited(store.writeCachedImage(trimKey, displayBytes));
      }
      if (!mounted || myGen != _gen) return;
      setState(() {
        _bytes = displayBytes;
        _loading = false;
      });
    } catch (_) {
      if (mounted && myGen == _gen) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Widget _buildMedia(BuildContext context, {bool fullRes = false}) {
    final c = PPColors.of(context);
    if (_failed) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        child: Center(
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              setState(() {
                _failed = false;
                _loading = true;
              });
              _resolve();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: c.surface2,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.line),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.refresh_rounded, size: 15, color: c.accent),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Image temporarily unavailable · Tap to retry',
                      style: TextStyle(fontFamily: 'Inter', fontSize: 12.5, color: c.ink2),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (_svgText != null) {
      return SvgPicture.string(_svgText!, fit: BoxFit.contain);
    }
    if (_bytes != null) {
      if (!identical(_memBytes[_key], _bytes)) _remember(_bytes!);
      final sz = MediaQuery.sizeOf(context);
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
      final isTablet = sz.width >= 680;
      final cw = fullRes ? 2600 : (sz.width * dpr * 1.15).round().clamp(720, 2200);
      final image = Image.memory(
        _bytes!,
        width: (fullRes || isTablet) ? null : double.infinity,
        fit: (fullRes || isTablet) ? BoxFit.contain : BoxFit.fitWidth,
        cacheWidth: cw,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Image could not decode', style: TextStyle(fontFamily: 'Inter', color: Color(0xFF555550))),
        ),
      );
      if (!fullRes && isTablet) {
        final maxH = (sz.height * 0.54).clamp(260.0, 560.0);
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH),
          child: Center(child: image),
        );
      }
      final a = _aspect[_key];
      // Known shape: reserve the final height before the picture decodes.
      if (!fullRes && a != null && a > 0) return AspectRatio(aspectRatio: a, child: image);
      return image;
    }
    if (_loading) {
      final a = _aspect[_key];
      if (a != null && a > 0) {
        final sz = MediaQuery.sizeOf(context);
        if (!fullRes && sz.width >= 680) {
          final maxH = (sz.height * 0.54).clamp(260.0, 560.0);
          return ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxH),
            child: AspectRatio(aspectRatio: a, child: const SizedBox.shrink()),
          );
        }
        return AspectRatio(aspectRatio: a, child: const SizedBox.shrink());
      }
      return const SizedBox(
        height: 110,
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    return const SizedBox(height: 70);
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final media = _buildMedia(context);
    final box = widget.bleed
        ? Container(
            width: double.infinity,
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: media,
          )
        : Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: c.line),
            ),
            child: media,
          );
    if (!widget.allowZoom || _failed || (_bytes == null && _svgText == null)) return box;
    return GestureDetector(
      onTap: () => showDialog(
        context: context,
        builder: (ctx) => Dialog.fullscreen(
          backgroundColor: Colors.white,
          child: Stack(children: [
            Positioned.fill(
              child: InteractiveViewer(
                minScale: 1,
                maxScale: 5,
                child: Center(child: _buildMedia(ctx, fullRes: true)),
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: SafeArea(
                child: IconButton.filled(
                  onPressed: () => Navigator.of(ctx).pop(),
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFF181817),
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.close),
                  tooltip: 'Close',
                ),
              ),
            ),
          ]),
        ),
      ),
      child: box,
    );
  }
}
