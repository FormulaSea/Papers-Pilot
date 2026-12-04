import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/api.dart';
import '../core/offline_store.dart';
import '../theme/tokens.dart';

/// Question / markscheme image from the server (PNG, JPG, SVG, or data: URI),
/// cached on disk for offline speed, decoded with a safe `cacheWidth` cap,
/// and rendered on a crisp white paper sheet.
class NetImage extends StatefulWidget {
  final String url;
  final bool allowZoom;
  const NetImage(this.url, {super.key, this.allowZoom = true});

  @override
  State<NetImage> createState() => _NetImageState();
}

class _NetImageState extends State<NetImage> {
  Uint8List? _bytes;
  String? _svgText;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant NetImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _bytes = null;
      _svgText = null;
      _failed = false;
      _resolve();
    }
  }

  Future<void> _resolve() async {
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
          if (mounted) setState(() => _svgText = txt);
        } else {
          final decoded = base64Decode(data);
          if (mounted) setState(() => _bytes = decoded);
        }
      } catch (_) {
        if (mounted) setState(() => _failed = true);
      }
      return;
    }

    setState(() => _loading = true);
    final store = OfflineStore.instance;
    final api = Api.instance;
    try {
      var raw = await store.readCachedImage(url);
      if (raw == null) {
        final isExternal = url.startsWith('http://') || url.startsWith('https://');
        raw = await api.bytes(url, withAuth: !isExternal || url.startsWith(api.baseUrl));
        unawaited(store.writeCachedImage(url, raw));
      }
      if (!mounted) return;
      final isSvg = lower.split('?').first.endsWith('.svg') ||
          (raw.length > 5 && utf8.decode(raw.take(64).toList(), allowMalformed: true).contains('<svg'));
      setState(() {
        if (isSvg) {
          _svgText = utf8.decode(raw!, allowMalformed: true);
        } else {
          _bytes = raw;
        }
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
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
        padding: const EdgeInsets.all(16),
        child: Text('Image could not load', style: TextStyle(fontFamily: 'Inter', color: c.muted)),
      );
    }
    if (_svgText != null) {
      return SvgPicture.string(_svgText!, fit: BoxFit.contain);
    }
    if (_bytes != null) {
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
      final cw = fullRes ? null : (MediaQuery.sizeOf(context).width * dpr).round().clamp(600, 1800);
      return Image.memory(
        _bytes!,
        fit: BoxFit.contain,
        cacheWidth: cw,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => Padding(
          padding: const EdgeInsets.all(16),
          child: Text('Image could not decode', style: TextStyle(fontFamily: 'Inter', color: c.muted)),
        ),
      );
    }
    if (_loading) {
      return const SizedBox(
        height: 120,
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    return const SizedBox(height: 80);
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final media = _buildMedia(context);
    final box = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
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
