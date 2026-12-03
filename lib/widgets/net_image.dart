import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/api.dart';
import '../theme/tokens.dart';

/// Question / markscheme image from the server (PNG, JPG or SVG, or a data: URI),
/// sent with the session cookie and shown on a white sheet like the site.
class NetImage extends StatelessWidget {
  final String url;
  const NetImage(this.url, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final api = Api.instance;
    Widget img;
    final lower = url.toLowerCase();
    if (lower.startsWith('data:')) {
      final comma = url.indexOf(',');
      final meta = comma > 0 ? url.substring(5, comma) : '';
      final data = comma > 0 ? url.substring(comma + 1) : '';
      if (meta.contains('svg')) {
        final svgText = meta.contains('base64') ? utf8.decode(base64Decode(data)) : Uri.decodeComponent(data);
        img = SvgPicture.string(svgText, fit: BoxFit.contain);
      } else {
        img = Image.memory(base64Decode(data), fit: BoxFit.contain);
      }
    } else if (lower.split('?').first.endsWith('.svg')) {
      img = SvgPicture.network(api.absolute(url), headers: api.authHeaders, fit: BoxFit.contain,
          placeholderBuilder: (_) => const SizedBox(height: 120));
    } else {
      img = Image.network(
        api.absolute(url),
        headers: api.authHeaders,
        fit: BoxFit.contain,
        loadingBuilder: (ctx, child, progress) =>
            progress == null ? child : const SizedBox(height: 120, child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
        errorBuilder: (ctx, err, st) => Padding(
          padding: const EdgeInsets.all(16),
          child: Text('Image could not load', style: TextStyle(color: c.muted)),
        ),
      );
    }
    return GestureDetector(
      onTap: () => showDialog(
        context: context,
        builder: (_) => Dialog.fullscreen(
          backgroundColor: Colors.white,
          child: Stack(children: [
            Positioned.fill(child: InteractiveViewer(minScale: 1, maxScale: 5, child: Center(child: img))),
            Positioned(
              top: 12,
              right: 12,
              child: SafeArea(
                child: IconButton.filled(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                  tooltip: 'Close',
                ),
              ),
            ),
          ]),
        ),
      ),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.line)),
        child: img,
      ),
    );
  }
}
