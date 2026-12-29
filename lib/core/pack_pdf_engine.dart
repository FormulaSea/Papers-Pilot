import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'api.dart';
import 'offline_store.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/rich_question.dart';

/// Editorial paper palette matching PaperPilot web (`pdf_client_engine.js`).
class PdfPaperPalette {
  final String id;
  final String label;
  final Color swatch;
  final bool isDark;
  final bool isTintedLight;
  final PdfColor bg;
  final PdfColor coverBg;
  final PdfColor coverAccent;
  final PdfColor qBanner;
  final PdfColor msBanner;
  final PdfColor ink;
  final PdfColor muted;
  final PdfColor dotGrid;
  final PdfColor lineGrid;
  final PdfColor rule;
  final List<int>? lutBg;
  final List<int>? lutFg;

  const PdfPaperPalette({
    required this.id,
    required this.label,
    required this.swatch,
    required this.isDark,
    required this.isTintedLight,
    required this.bg,
    required this.coverBg,
    required this.coverAccent,
    required this.qBanner,
    required this.msBanner,
    required this.ink,
    required this.muted,
    required this.dotGrid,
    required this.lineGrid,
    required this.rule,
    this.lutBg,
    this.lutFg,
  });
}

PdfColor _rgb(double r, double g, double b) => PdfColor(r, g, b);

final List<PdfPaperPalette> kPdfPalettes = [
  PdfPaperPalette(
    id: 'classic',
    label: 'White',
    swatch: const Color(0xFFFFFFFF),
    isDark: false,
    isTintedLight: false,
    bg: PdfColors.white,
    coverBg: _rgb(0.13, 0.16, 0.22),
    coverAccent: _rgb(0.55, 0.75, 1.0),
    qBanner: _rgb(0.15, 0.35, 0.60),
    msBanner: _rgb(0.72, 0.34, 0.09),
    ink: _rgb(0.10, 0.11, 0.13),
    muted: _rgb(0.45, 0.47, 0.52),
    dotGrid: _rgb(0.78, 0.81, 0.85),
    lineGrid: _rgb(0.85, 0.87, 0.91),
    rule: _rgb(0.75, 0.78, 0.82),
  ),
  PdfPaperPalette(
    id: 'warm_ivory',
    label: 'Cream',
    swatch: const Color(0xFFFAF5EA),
    isDark: false,
    isTintedLight: true,
    bg: _rgb(0.980, 0.961, 0.918),
    coverBg: _rgb(0.141, 0.125, 0.102),
    coverAccent: _rgb(0.922, 0.761, 0.541),
    qBanner: _rgb(0.149, 0.286, 0.478),
    msBanner: _rgb(0.659, 0.290, 0.102),
    ink: _rgb(0.137, 0.122, 0.094),
    muted: _rgb(0.427, 0.384, 0.322),
    dotGrid: _rgb(0.784, 0.749, 0.659),
    lineGrid: _rgb(0.867, 0.831, 0.757),
    rule: _rgb(0.675, 0.631, 0.545),
  ),
  PdfPaperPalette(
    id: 'botanical_sage',
    label: 'Sage',
    swatch: const Color(0xFFEFF5F1),
    isDark: false,
    isTintedLight: true,
    bg: _rgb(0.937, 0.961, 0.945),
    coverBg: _rgb(0.090, 0.157, 0.133),
    coverAccent: _rgb(0.529, 0.808, 0.686),
    qBanner: _rgb(0.118, 0.322, 0.259),
    msBanner: _rgb(0.600, 0.353, 0.133),
    ink: _rgb(0.106, 0.157, 0.133),
    muted: _rgb(0.353, 0.439, 0.396),
    dotGrid: _rgb(0.714, 0.788, 0.737),
    lineGrid: _rgb(0.808, 0.859, 0.824),
    rule: _rgb(0.620, 0.706, 0.655),
  ),
  PdfPaperPalette(
    id: 'dusty_plum',
    label: 'Plum Mist',
    swatch: const Color(0xFFF6F1F7),
    isDark: false,
    isTintedLight: true,
    bg: _rgb(0.965, 0.945, 0.969),
    coverBg: _rgb(0.133, 0.094, 0.161),
    coverAccent: _rgb(0.824, 0.655, 0.847),
    qBanner: _rgb(0.365, 0.196, 0.388),
    msBanner: _rgb(0.549, 0.247, 0.369),
    ink: _rgb(0.141, 0.102, 0.161),
    muted: _rgb(0.439, 0.365, 0.471),
    dotGrid: _rgb(0.784, 0.722, 0.792),
    lineGrid: _rgb(0.867, 0.820, 0.871),
    rule: _rgb(0.690, 0.616, 0.706),
  ),
  PdfPaperPalette(
    id: 'night',
    label: 'Night',
    swatch: const Color(0xFF1E2533),
    isDark: true,
    isTintedLight: false,
    bg: _rgb(0.118, 0.145, 0.20),
    coverBg: _rgb(0.13, 0.16, 0.22),
    coverAccent: _rgb(0.55, 0.75, 1.0),
    qBanner: _rgb(0.15, 0.35, 0.60),
    msBanner: _rgb(0.72, 0.34, 0.09),
    ink: _rgb(0.93, 0.95, 0.98),
    muted: _rgb(0.67, 0.73, 0.83),
    dotGrid: _rgb(0.26, 0.31, 0.42),
    lineGrid: _rgb(0.22, 0.27, 0.37),
    rule: _rgb(0.32, 0.38, 0.50),
    lutBg: const [30, 37, 51],
    lutFg: const [238, 243, 250],
  ),
  PdfPaperPalette(
    id: 'midnight_plum',
    label: 'Dusk Plum',
    swatch: const Color(0xFF1B1626),
    isDark: true,
    isTintedLight: false,
    bg: _rgb(0.106, 0.086, 0.149),
    coverBg: _rgb(0.129, 0.094, 0.180),
    coverAccent: _rgb(0.780, 0.604, 0.839),
    qBanner: _rgb(0.325, 0.196, 0.420),
    msBanner: _rgb(0.510, 0.239, 0.384),
    ink: _rgb(0.949, 0.929, 0.973),
    muted: _rgb(0.722, 0.659, 0.788),
    dotGrid: _rgb(0.278, 0.224, 0.365),
    lineGrid: _rgb(0.220, 0.176, 0.294),
    rule: _rgb(0.365, 0.298, 0.455),
    lutBg: const [27, 22, 38],
    lutFg: const [242, 237, 248],
  ),
];

PdfPaperPalette pdfPaletteById(String? raw) {
  final key = (raw ?? 'classic').trim().toLowerCase();
  const aliases = {
    'white': 'classic',
    'cream': 'warm_ivory',
    'sage': 'botanical_sage',
    'plum': 'dusty_plum',
    'slate': 'night',
    'midnight': 'night',
    'dusk_plum': 'midnight_plum',
  };
  final normalized = aliases[key] ?? key;
  for (final p in kPdfPalettes) {
    if (p.id == normalized) return p;
  }
  return kPdfPalettes.first;
}

class _ImagePrepArgs {
  final Uint8List bytes;
  final List<int>? lutBg;
  final List<int>? lutFg;
  const _ImagePrepArgs(this.bytes, this.lutBg, this.lutFg);
}

/// One picture, in pieces where it is longer than a page.
class _PreparedImage {
  final List<Uint8List> parts;
  final int origWidth;
  const _PreparedImage(this.parts, {this.origWidth = 1060});
}

/// Strip raw internal scraper path prefixes (e.g. "Phy2025/21_HL_Summer_2026_Q7 — ") for readable PDF titles.
String _cleanPackTitle(String rawTitle, [String topic = '', String tocMeta = '']) {
  final s = rawTitle.trim();
  String stripTopic(String t) =>
      t.trim().replaceFirst(RegExp(r'^(?:[A-Z]\d?(?:\.\d+)?|\d+(?:\.\d+)?)\s*(?:·|\.|:|-)\s*', caseSensitive: false), '').trim();
  final stripped = s.replaceFirst(RegExp(r'^[A-Za-z0-9._-]+/[A-Za-z0-9_ .-]+?(?:\s*[—–-]\s*|$)'), '').trim();
  if (stripped.isNotEmpty) return stripped;
  if (s.contains('/')) {
    final ct = stripTopic(topic);
    if (ct.isNotEmpty) return ct;
    if (tocMeta.trim().isNotEmpty) return tocMeta.trim();
  }
  return s.isNotEmpty ? s : (stripTopic(topic).isNotEmpty ? stripTopic(topic) : tocMeta.trim());
}

/// Cuts a tall scan into pieces that keep their width on the page, at the emptiest row near each cut.
List<img.Image> _slices(img.Image im) {
  // Keep 1.20 aspect ratio so normal full-page scans stay intact while 800x2400 tall scans split into 3 clean pieces.
  final most = (im.width * 1.20).floor().clamp(64, 1 << 20);
  final out = <img.Image>[];
  var top = 0;
  while (im.height - top > most) {
    var best = top + most, bestInk = 1 << 30;
    for (var y = top + most; y > top + most * 0.6; y--) {
      var ink = 0;
      for (var x = 0; x < im.width; x += 3) {
        if (im.getPixel(x, y).luminance < 200) ink++;
      }
      if (ink < bestInk) {
        bestInk = ink;
        best = y;
      }
      if (ink == 0) break;
    }
    out.add(img.copyCrop(im, x: 0, y: top, width: im.width, height: best - top));
    top = best;
  }
  out.add(top == 0 ? im : img.copyCrop(im, x: 0, y: top, width: im.width, height: im.height - top));
  return out;
}

/// Runs in a background isolate: decodes, caps width to 1200px, and applies dark-palette LUT
/// inversion for crisp scanned exam diagrams on Night / Dusk Plum paper.
@visibleForTesting
List<Uint8List>? preparedForTest(Uint8List bytes, {List<int>? bg, List<int>? fg}) => _prepImageIsolate(_ImagePrepArgs(bytes, bg, fg))?.parts;

_PreparedImage? _prepImageIsolate(_ImagePrepArgs args) {
  try {
    var decoded = img.decodeImage(args.bytes);
    if (decoded == null) return null;
    final origW = decoded.width;
    if (decoded.width > 1200) {
      decoded = img.copyResize(decoded, width: 1200, interpolation: img.Interpolation.linear);
    }
    // Composite RGBA over pure white first so transparent PNG diagrams never turn
    // solid black on JPEG encode or solid white boxes under Night/Plum dark LUT inversion.
    final rgba = decoded.convert(numChannels: 4);
    for (final p in rgba) {
      final a = p.a.toDouble() / 255.0;
      if (a < 0.999) {
        p
          ..r = (p.r.toDouble() * a + 255.0 * (1.0 - a)).round().clamp(0, 255)
          ..g = (p.g.toDouble() * a + 255.0 * (1.0 - a)).round().clamp(0, 255)
          ..b = (p.b.toDouble() * a + 255.0 * (1.0 - a)).round().clamp(0, 255)
          ..a = 255;
      }
    }
    final parts = _slices(rgba); // before the colours of dark paper, while empty rows are still white
    if (args.lutBg != null && args.lutFg != null) {
      final bg = args.lutBg!;
      final fg = args.lutFg!;
      // As on the website: a figure that is dark already stays as it is, and colours keep their hue.
      var lum = 0.0, seen = 0, colours = false;
      final step = math.max(1, rgba.width * rgba.height ~/ 16384);
      for (var i = 0; i < rgba.width * rgba.height; i += step, seen++) {
        final p = rgba.getPixel(i % rgba.width, i ~/ rgba.width);
        lum += 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
        colours = colours || (p.r - p.g).abs() > 18 || (p.g - p.b).abs() > 18 || (p.r - p.b).abs() > 18;
      }
      final dark = lum / math.max(1, seen) < 145;
      for (final p in dark ? const <img.Pixel>[] : parts.expand((e) => e)) {
        final r = p.r.toInt();
        final g = p.g.toInt();
        final b = p.b.toInt();
        if (colours) {
          final lo = math.min(r, math.min(g, b)), hi = math.max(r, math.max(g, b));
          int on(int i, int v) => (bg[i] + (fg[i] - bg[i]) * math.min(255, 255 - hi + v - lo) / 255).round().clamp(0, 255);
          p
            ..r = on(0, r)
            ..g = on(1, g)
            ..b = on(2, b)
            ..a = 255;
          continue;
        }
        final luma = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;
        final t = (1.0 - luma).clamp(0.0, 1.0);
        p
          ..r = (bg[0] + (fg[0] - bg[0]) * t).round().clamp(0, 255)
          ..g = (bg[1] + (fg[1] - bg[1]) * t).round().clamp(0, 255)
          ..b = (bg[2] + (fg[2] - bg[2]) * t).round().clamp(0, 255)
          ..a = 255;
      }
    }
    return _PreparedImage([for (final e in parts) Uint8List.fromList(img.encodeJpg(e, quality: 88))], origWidth: origW);
  } catch (_) {
    return null;
  }
}

typedef PdfProgressCallback = void Function(double progress, String stage);

/// 100% client-side Practice Pack PDF generator for mobile (zero server RAM on Render Free).
/// Consumes `POST /api/export/pack-manifest` and `/api/assets/{id}`.
class PackPdfEngine {
  static pw.Font? _fontRegular;
  static pw.Font? _fontBold;
  static pw.Font? _fontMono;

  static Future<void> _ensureFonts() async {
    if (_fontRegular != null && _fontBold != null && _fontMono != null) return;
    final reg = await rootBundle.load('assets/fonts/Inter-Regular.ttf');
    final bold = await rootBundle.load('assets/fonts/Inter-Bold.ttf');
    final mono = await rootBundle.load('assets/fonts/JetBrainsMono-Regular.ttf');
    _fontRegular = pw.Font.ttf(reg);
    _fontBold = pw.Font.ttf(bold);
    _fontMono = pw.Font.ttf(mono);
  }

  static Future<Uint8List?> _drawSvg(String svg) async {
    final info = await vg.loadPicture(SvgStringLoader(svg), null);
    ui.Image? im;
    try {
      if (info.size.width <= 0 || info.size.height <= 0) return null;
      const width = 1200.0;
      final scale = width / info.size.width;
      final outH = math.max(1, (info.size.height * scale).round());
      final rec = ui.PictureRecorder();
      ui.Canvas(rec)
        ..scale(scale)
        ..drawPicture(info.picture);
      im = await rec.endRecording().toImage(width.round(), outH);
      final png = await im.toByteData(format: ui.ImageByteFormat.png);
      return png?.buffer.asUint8List();
    } finally {
      im?.dispose();
      info.picture.dispose();
    }
  }

  /// In place of a picture that could not be loaded, so nobody takes the question for complete.
  static pw.Widget _missingImage(PdfPaperPalette p) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 8),
        child: pw.Text(
          'A picture is missing here. Build the pack again with a good connection.',
          style: pw.TextStyle(fontSize: 10.5, color: p.muted),
        ),
      );

  static Future<LocalPackPdf> buildAndSave({
    required Api api,
    required OfflineStore store,
    required List<int> questionIds,
    required Map<String, dynamic> meta,
    List<Map<String, dynamic>>? fallbackQuestions,
    PdfProgressCallback? onProgress,
    void Function(List<int> questions)? onMissing,
  }) async {
    final owner = store.userScope;
    onProgress?.call(0.04, 'Preparing pack manifest…');
    await _ensureFonts();

    final normalizedPalette = pdfPaletteById(asStr(meta['theme'], 'classic'));
    final cleanMeta = {
      ...meta,
      'theme': normalizedPalette.id,
    };

    Map<String, dynamic> manifest;
    try {
      manifest = asMap(await api.post('/api/export/pack-manifest', {
        'question_ids': questionIds,
        'meta': cleanMeta,
      }));
    } on ApiException catch (e) {
      if (e.status == 401) rethrow;
      if (fallbackQuestions != null && fallbackQuestions.isNotEmpty) {
        manifest = {
          ...cleanMeta,
          'questions': fallbackQuestions,
        };
      } else {
        rethrow;
      }
    }

    final questions = asList(manifest['questions']).map(asMap).toList();
    if (questions.isEmpty) {
      throw ApiException(400, 'Pack manifest returned no questions.');
    }

    final title = asStr(manifest['pack_title'], asStr(meta['pack_title'], 'IB Practice Pack'));
    final subtitle = asStr(manifest['pack_subtitle'], asStr(meta['pack_subtitle'], 'Past-Paper Practice Pack'));
    final subjectHeader = asStr(manifest['subject_header'], asStr(meta['subject_header'], 'IB Practice Pack'));
    final studentName = asStr(manifest['student_name'], asStr(meta['student_name']));
    final dotStyle = asStr(manifest['dot_style'], asStr(meta['dot_style'], 'grid_5mm'));
    final workingSpace = manifest['include_working_space'] == null
        ? asBool(meta['include_working_space'] ?? true)
        : asBool(manifest['include_working_space']);
    final includeLinks = manifest['link_continuation_pages'] == null
        ? asBool(meta['link_continuation_pages'] ?? true)
        : asBool(manifest['link_continuation_pages']);

    // Collect all unique asset URLs and fetch with bounded concurrency (4) + disk cache.
    final assetUrls = <String>[];
    final seenUrls = <String>{};
    for (final q in questions) {
      for (final u in [...asList(q['question_urls']), ...asList(q['markscheme_urls'])]) {
        final s = '$u';
        if (s.isNotEmpty && seenUrls.add(s)) assetUrls.add(s);
      }
    }

    final prepared = <String, _PreparedImage>{};
    var fetched = 0;
    const batchSize = 4;
    Future<void> load(List<String> urls, {bool bypassCache = false}) async {
      for (var i = 0; i < urls.length; i += batchSize) {
        final slice = urls.sublist(i, math.min(i + batchSize, urls.length));
      await Future.wait(slice.map((url) async {
        try {
          Uint8List? raw;
          if (url.startsWith('data:')) {
            final comma = url.indexOf(',');
            if (comma > 0 && !url.substring(0, comma).toLowerCase().contains('svg')) {
              raw = base64Decode(url.substring(comma + 1));
            }
          } else {
            if (!bypassCache) raw = await store.readCachedImage(url);
            raw ??= await api.bytes(url, withAuth: api.isSameOrigin(url));
          }
          if (raw != null && raw.isNotEmpty) {
            final prep = await compute(
              _prepImageIsolate,
              _ImagePrepArgs(raw, normalizedPalette.lutBg, normalizedPalette.lutFg),
            );
            if (prep != null) {
              prepared[url] = prep;
              if (!url.startsWith('data:')) {
                unawaited(store.writeCachedImage(url, raw));
              }
            }
          }
        } on ApiException catch (e) {
          if (e.status == 401) rethrow; // signed out: not a pack full of holes
        } catch (_) {}
        fetched++;
        final pct = 0.10 + (assetUrls.isEmpty ? 0.55 : (fetched / assetUrls.length) * 0.55);
        onProgress?.call(pct, 'Loading diagrams ($fetched/${assetUrls.length})…');
      }));
      }
    }

    await load(assetUrls);
    // Those that failed get a second try bypassing disk cache (in case a cached entry was corrupt).
    final failed = [for (final u in assetUrls) if (!prepared.containsKey(u)) u];
    fetched -= failed.length;
    if (failed.isNotEmpty) await load(failed, bypassCache: true);

    onProgress?.call(0.72, 'Typesetting A4 PDF…');
    // Studylantern's own questions have no scan: their figure is drawn, as on the screen
    final colours = buildTheme(normalizedPalette.isDark ? PPTheme.midnight : PPTheme.light,
            accentFor(normalizedPalette.isDark ? PPTheme.midnight : PPTheme.light, 'clay'))
        .extension<PPColors>()!;
    final figures = <int, Uint8List>{};
    for (var i = 0; i < questions.length; i++) {
      final fig = asMap(asMap(questions[i]['content'])['figure']);
      final svg = fig.isEmpty ? '' : richFigureSvg(fig, colours);
      if (svg.isNotEmpty) {
        final png = await _drawSvg(svg);
        if (png != null) figures[i] = png;
      }
    }
    // An estimate is never printed as a question's marks; a total that contains one says "about"
    bool known(Map q) => q['marks_known'] != false && q['marks_verified'] != false;
    String marksOf(Map q) => known(q) && asInt(q['marks']) > 0 ? '${asInt(q['marks'])} mark${asInt(q['marks']) == 1 ? '' : 's'}' : '';
    final totalMarks = questions.fold<int>(0, (sum, q) => sum + asInt(q['marks']));
    final marksEstimated = !questions.every(known);
    final topics = <String>[];
    for (final q in questions) {
      final t = asStr(q['topic']);
      if (t.isNotEmpty && !topics.contains(t)) topics.add(t);
    }

    final doc = pw.Document(
      title: title,
      author: studentName.isNotEmpty ? studentName : 'Studylantern',
      creator: 'Studylantern Mobile',
    );

    final baseTheme = pw.ThemeData.withFont(
      base: _fontRegular!,
      bold: _fontBold!,
    );

    // 1. Cover Page
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        theme: baseTheme,
        build: (ctx) => _buildCover(
          p: normalizedPalette,
          title: title,
          subtitle: subtitle,
          subject: subjectHeader,
          studentName: studentName,
          questionCount: questions.length,
          totalMarks: totalMarks,
          marksEstimated: marksEstimated,
          topics: topics,
        ),
      ),
    );

    // 2. Table of Contents
    doc.addPage(
      pw.MultiPage(
        maxPages: 20 + questions.length ~/ 5, // the list of questions; 20 pages hold about 400

        pageTheme: _pageTheme(normalizedPalette, baseTheme),
        build: (ctx) => [
          pw.Text(
            'CONTENTS',
            style: pw.TextStyle(font: _fontMono, fontSize: 10, color: normalizedPalette.muted, letterSpacing: 1.4),
          ),
          pw.SizedBox(height: 6),
          pw.Text(
            'Questions & Markschemes',
            style: pw.TextStyle(font: _fontBold, fontSize: 20, color: normalizedPalette.ink),
          ),
          pw.SizedBox(height: 14),
          for (var qi = 0; qi < questions.length; qi++)
            _tocRow(
              p: normalizedPalette,
              qNum: qi + 1,
              title: _cleanPackTitle(asStr(questions[qi]['title']), asStr(questions[qi]['topic']), asStr(questions[qi]['toc_meta'])),
              meta: asStr(questions[qi]['toc_meta'], '${asStr(questions[qi]['topic'])}${known(questions[qi]) ? ' · ${asInt(questions[qi]['marks'])}m' : ''}'),
              includeLinks: includeLinks,
            ),
        ],
      ),
    );

    // 3. Questions Section (each question starts cleanly with optional working space; strict sequential 1..N)
    for (var qi = 0; qi < questions.length; qi++) {
      final q = questions[qi];
      final qNum = qi + 1;
      final qUrls = asList(q['question_urls']).map((e) => '$e').where((e) => e.isNotEmpty).toList();
      final qText = asStr(q['question_text']).isNotEmpty ? asStr(q['question_text']) : asStr(q['reconstructed_text']);

      doc.addPage(
        pw.MultiPage(
          pageTheme: _pageTheme(normalizedPalette, baseTheme),
          footer: (ctx) => _footer(normalizedPalette, title, ctx.pageNumber, ctx.pagesCount),
          build: (ctx) {
            final widgets = <pw.Widget>[
              pw.Anchor(
                name: 'q_$qNum',
                child: _sectionBanner(
                  p: normalizedPalette,
                  bg: normalizedPalette.qBanner,
                  left: 'Question $qNum',
                  right: marksOf(q),
                ),
              ),
              pw.SizedBox(height: 6),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Expanded(
                    child: pw.Text(
                      asStr(q['subheader_question'], asStr(q['topic'])),
                      style: pw.TextStyle(font: _fontMono, fontSize: 9, color: normalizedPalette.muted),
                    ),
                  ),
                  if (includeLinks)
                    pw.Link(
                      destination: 'ms_$qNum',
                      child: pw.Text(
                        'Markscheme →',
                        style: pw.TextStyle(font: _fontBold, fontSize: 9.5, color: normalizedPalette.qBanner),
                      ),
                    ),
                ],
              ),
              pw.SizedBox(height: 10),
            ];

            var renderedImgs = 0;
            for (final u in qUrls) {
              final pi = prepared[u];
              if (pi != null) {
                for (final part in pi.parts) {
                  widgets.add(_diagramWidget(normalizedPalette, part, origWidth: pi.origWidth));
                  widgets.add(pw.SizedBox(height: 8));
                }
                renderedImgs++;
              } else {
                widgets.add(_missingImage(normalizedPalette));
              }
            }
            if (figures[qi] != null && qUrls.isEmpty) {
              widgets.add(pw.Center(child: pw.Image(pw.MemoryImage(figures[qi]!), width: 400)));
              widgets.add(pw.SizedBox(height: 8));
            }
            if (renderedImgs == 0 && qText.isNotEmpty) {
              widgets.add(
                pw.Text(
                  qText,
                  style: pw.TextStyle(fontSize: 11, color: normalizedPalette.ink, lineSpacing: 3),
                ),
              );
              widgets.add(pw.SizedBox(height: 10));
            }

            if (workingSpace && dotStyle != 'blank') {
              final isMcq = q['is_mcq'] == true || asStr(q['mcq_answer']).trim().isNotEmpty;
              final wsHeight = isMcq ? 90.0 : (qUrls.length > 1 ? 150.0 : 210.0);
              widgets.add(pw.SizedBox(height: 6));
              widgets.add(_workingSpaceBox(normalizedPalette, dotStyle, wsHeight));
            }
            return widgets;
          },
        ),
      );
    }

    // 3b. Dedicated Answer Key Divider Page (clean separation between Questions and Markschemes)
    doc.addPage(
      pw.Page(
        pageTheme: _pageTheme(normalizedPalette, baseTheme),
        build: (ctx) => pw.Center(
          child: pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            children: [
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                decoration: pw.BoxDecoration(
                  color: normalizedPalette.msBanner,
                  borderRadius: pw.BorderRadius.circular(20),
                ),
                child: pw.Text(
                  'ANSWER KEY & MARKSCHEMES',
                  style: pw.TextStyle(font: _fontBold, fontSize: 10.5, color: PdfColors.white, letterSpacing: 1.2),
                ),
              ),
              pw.SizedBox(height: 16),
              pw.Text(
                title,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(font: _fontBold, fontSize: 22, color: normalizedPalette.ink),
              ),
              pw.SizedBox(height: 8),
              pw.Text(
                '${questions.length} official markschemes · ordered Q1 to Q${questions.length}',
                style: pw.TextStyle(font: _fontMono, fontSize: 10, color: normalizedPalette.muted),
              ),
            ],
          ),
        ),
      ),
    );

    // 4. Markschemes Section (strict sequential 1..N matching Questions section)
    for (var qi = 0; qi < questions.length; qi++) {
      final q = questions[qi];
      final qNum = qi + 1;
      final mUrls = asList(q['markscheme_urls']).map((e) => '$e').where((e) => e.isNotEmpty).toList();
      final mcqAns = asStr(q['mcq_answer']).trim().toUpperCase();
      final ansText = asStr(q['answer_text']);

      doc.addPage(
        pw.MultiPage(
          pageTheme: _pageTheme(normalizedPalette, baseTheme),
          footer: (ctx) => _footer(normalizedPalette, '$title · Markscheme', ctx.pageNumber, ctx.pagesCount),
          build: (ctx) {
            final widgets = <pw.Widget>[
              pw.Anchor(
                name: 'ms_$qNum',
                child: _sectionBanner(
                  p: normalizedPalette,
                  bg: normalizedPalette.msBanner,
                  left: 'Markscheme · Question $qNum',
                  right: marksOf(q),
                ),
              ),
              pw.SizedBox(height: 6),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Expanded(
                    child: pw.Text(
                      _cleanPackTitle(asStr(q['subheader_markscheme'], asStr(q['topic'])), asStr(q['topic']), asStr(q['toc_meta'])),
                      style: pw.TextStyle(font: _fontMono, fontSize: 9, color: normalizedPalette.muted),
                    ),
                  ),
                  if (includeLinks)
                    pw.Link(
                      destination: 'q_$qNum',
                      child: pw.Text(
                        '← Back to Question',
                        style: pw.TextStyle(font: _fontBold, fontSize: 9.5, color: normalizedPalette.msBanner),
                      ),
                    ),
                ],
              ),
              pw.SizedBox(height: 10),
            ];

            if (mcqAns.isNotEmpty) {
              widgets.add(
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: pw.BoxDecoration(
                    color: normalizedPalette.isDark ? _rgb(0.11, 0.25, 0.16) : _rgb(0.90, 0.96, 0.91),
                    borderRadius: pw.BorderRadius.circular(8),
                    border: pw.Border.all(color: _rgb(0.18, 0.55, 0.32), width: 1),
                  ),
                  child: pw.Row(
                    mainAxisSize: pw.MainAxisSize.min,
                    children: [
                      pw.Text(
                        'OFFICIAL ANSWER:  ',
                        style: pw.TextStyle(
                          font: _fontMono,
                          fontSize: 9.5,
                          color: normalizedPalette.isDark ? _rgb(0.70, 0.95, 0.78) : _rgb(0.12, 0.42, 0.22),
                        ),
                      ),
                      pw.Text(
                        mcqAns,
                        style: pw.TextStyle(
                          font: _fontBold,
                          fontSize: 15,
                          color: normalizedPalette.isDark ? PdfColors.white : _rgb(0.08, 0.34, 0.18),
                        ),
                      ),
                    ],
                  ),
                ),
              );
              widgets.add(pw.SizedBox(height: 10));
            }

            var renderedMs = 0;
            for (final u in mUrls) {
              final pi = prepared[u];
              if (pi != null) {
                for (final part in pi.parts) {
                  widgets.add(_diagramWidget(normalizedPalette, part, origWidth: pi.origWidth));
                  widgets.add(pw.SizedBox(height: 8));
                }
                renderedMs++;
              } else {
                widgets.add(_missingImage(normalizedPalette));
              }
            }

            if (ansText.isNotEmpty) {
              widgets.add(
                pw.Text(
                  ansText,
                  style: pw.TextStyle(fontSize: 11, color: normalizedPalette.ink, lineSpacing: 3),
                ),
              );
            } else if (renderedMs == 0 && mcqAns.isEmpty && mUrls.isEmpty) {
              widgets.add(
                pw.Text(
                  'Markscheme not available for this question yet.',
                  style: pw.TextStyle(fontSize: 10.5, color: normalizedPalette.muted),
                ),
              );
            }
            return widgets;
          },
        ),
      );
    }

    onProgress?.call(0.92, 'Saving PDF to device…');
    final pdfBytes = await doc.save();
    if (store.userScope != owner) throw ApiException(401, 'You signed out while the PDF was being made.');
    final missing = [
      for (var i = 0; i < questions.length; i++)
        if ([...asList(questions[i]['question_urls']), ...asList(questions[i]['markscheme_urls'])].any((u) => '$u'.isNotEmpty && !prepared.containsKey('$u')))
          i + 1,
    ];
    if (missing.isNotEmpty) onMissing?.call(missing);
    final saved = await store.saveLocalPdf(
      title: title,
      palette: normalizedPalette.id,
      questionCount: questions.length,
      totalMarks: totalMarks,
      bytes: pdfBytes,
    );
    onProgress?.call(1.0, 'Ready');
    return saved;
  }

  static pw.PageTheme _pageTheme(PdfPaperPalette p, pw.ThemeData theme) => pw.PageTheme(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 34, 36, 34),
        theme: theme,
        buildBackground: (ctx) => pw.FullPage(
          ignoreMargins: true,
          child: pw.Container(color: p.bg),
        ),
      );

  static pw.Widget _buildCover({
    required PdfPaperPalette p,
    required String title,
    required String subtitle,
    required String subject,
    required String studentName,
    required int questionCount,
    required int totalMarks,
    bool marksEstimated = false,
    required List<String> topics,
  }) {
    const lightText = PdfColors.white;
    final mutedText = _rgb(0.78, 0.81, 0.87);
    return pw.Container(
      color: p.coverBg,
      padding: const pw.EdgeInsets.fromLTRB(48, 56, 48, 48),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Container(width: 52, height: 4, color: p.coverAccent),
          pw.SizedBox(height: 18),
          pw.Text(
            subject.toUpperCase(),
            style: pw.TextStyle(font: _fontMono, fontSize: 10.5, color: p.coverAccent, letterSpacing: 1.3),
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            title,
            style: pw.TextStyle(font: _fontBold, fontSize: 32, color: lightText, lineSpacing: 4),
          ),
          if (subtitle.trim().isNotEmpty && subtitle.trim().toLowerCase() != 'past-paper practice pack') ...[
            pw.SizedBox(height: 8),
            pw.Text(
              subtitle.trim(),
              style: pw.TextStyle(fontSize: 14, color: mutedText),
            ),
          ],
          if (studentName.isNotEmpty) ...[
            pw.SizedBox(height: 16),
            pw.Text(
              'Prepared for $studentName',
              style: pw.TextStyle(font: _fontBold, fontSize: 12, color: p.coverAccent),
            ),
          ],
          pw.SizedBox(height: 28),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: p.coverAccent, width: 0.8),
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                _coverStat('QUESTIONS', '$questionCount', lightText, mutedText),
                _coverStat('TOTAL MARKS', totalMarks > 0 ? '${marksEstimated ? 'about ' : ''}$totalMarks' : '—', lightText, mutedText),
                _coverStat('EST. TIME', totalMarks > 0 ? '${math.max(1, (totalMarks * 1.2).round())} min' : '—', lightText, mutedText),
                _coverStat('PAPER', p.label, lightText, mutedText),
              ],
            ),
          ),
          pw.SizedBox(height: 28),
          if (topics.isNotEmpty) ...[
            pw.Text(
              'TOPICS COVERED',
              style: pw.TextStyle(font: _fontMono, fontSize: 9.5, color: mutedText, letterSpacing: 1.1),
            ),
            pw.SizedBox(height: 10),
            pw.Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final t in topics.take(18))
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: pw.BoxDecoration(
                      border: pw.Border.all(color: mutedText, width: 0.4),
                      borderRadius: pw.BorderRadius.circular(12),
                    ),
                    child: pw.Text(t, style: pw.TextStyle(fontSize: 9.5, color: lightText)),
                  ),
              ],
            ),
          ],
          pw.Spacer(),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('Studylantern Mobile', style: pw.TextStyle(font: _fontMono, fontSize: 9, color: mutedText)),
              pw.Text(
                DateTime.now().toIso8601String().substring(0, 10),
                style: pw.TextStyle(font: _fontMono, fontSize: 9, color: mutedText),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static pw.Widget _coverStat(String label, String value, PdfColor fg, PdfColor muted) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(label, style: pw.TextStyle(font: _fontMono, fontSize: 8, color: muted)),
          pw.SizedBox(height: 4),
          pw.Text(value, style: pw.TextStyle(font: _fontBold, fontSize: 15, color: fg)),
        ],
      );

  static pw.Widget _tocRow({
    required PdfPaperPalette p,
    required int qNum,
    required String title,
    required String meta,
    required bool includeLinks,
  }) {
    final labelCol = pw.Row(
      children: [
        pw.SizedBox(
          width: 30,
          child: pw.Text('Q$qNum', style: pw.TextStyle(font: _fontBold, fontSize: 10.5, color: p.qBanner)),
        ),
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(title.isNotEmpty ? title : 'Question $qNum',
                  maxLines: 1, style: pw.TextStyle(fontSize: 10.5, color: p.ink)),
              pw.Text(meta, maxLines: 1, style: pw.TextStyle(font: _fontMono, fontSize: 8.5, color: p.muted)),
            ],
          ),
        ),
      ],
    );
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(vertical: 7),
      decoration: pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: p.rule, width: 0.5))),
      child: pw.Row(
        children: [
          pw.Expanded(child: includeLinks ? pw.Link(destination: 'q_$qNum', child: labelCol) : labelCol),
          if (includeLinks) ...[
            pw.SizedBox(width: 8),
            pw.Link(
              destination: 'ms_$qNum',
              child: pw.Text('MS', style: pw.TextStyle(font: _fontMono, fontSize: 9, color: p.msBanner)),
            ),
          ],
        ],
      ),
    );
  }

  static pw.Widget _sectionBanner({
    required PdfPaperPalette p,
    required PdfColor bg,
    required String left,
    required String right,
  }) =>
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: pw.BoxDecoration(color: bg, borderRadius: pw.BorderRadius.circular(7)),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(left, style: pw.TextStyle(font: _fontBold, fontSize: 12.5, color: PdfColors.white)),
            pw.Text(right, style: pw.TextStyle(font: _fontMono, fontSize: 10, color: PdfColors.white)),
          ],
        ),
      );

  static pw.Widget _diagramWidget(PdfPaperPalette p, Uint8List bytes, {int origWidth = 1060}) {
    final memImg = pw.MemoryImage(bytes);
    // Full-width exam scans (>=620px) span the printable width cleanly; genuinely narrow snippets (<620px) cap at ~148 DPI.
    final maxW = origWidth >= 620 ? 515.0 : (origWidth * (72.0 / 148.0)).clamp(60.0, 515.0);
    final imgWidget = pw.ConstrainedBox(
      constraints: pw.BoxConstraints(maxWidth: maxW, maxHeight: p.isTintedLight ? 540 : 560),
      child: pw.Image(memImg, fit: pw.BoxFit.contain),
    );
    if (p.isTintedLight) {
      return pw.Container(
        padding: const pw.EdgeInsets.all(6),
        decoration: pw.BoxDecoration(
          color: PdfColors.white,
          borderRadius: pw.BorderRadius.circular(6),
          border: pw.Border.all(color: p.rule, width: 0.6),
        ),
        child: imgWidget,
      );
    }
    return imgWidget;
  }

  static pw.Widget _workingSpaceBox(PdfPaperPalette p, String dotStyle, double height) {
    return pw.Container(
      height: height,
      width: double.infinity,
      decoration: pw.BoxDecoration(
        borderRadius: pw.BorderRadius.circular(6),
        border: pw.Border.all(color: p.rule, width: 0.6),
      ),
      child: dotStyle == 'blank'
          ? pw.SizedBox.expand()
          : pw.CustomPaint(
              size: PdfPoint(520, height),
              painter: (PdfGraphics canvas, PdfPoint size) {
                const step = 14.17; // ~5mm
                const linedStep = 19.84; // ~7mm
                if (dotStyle == 'squared_5mm') {
                  canvas.setStrokeColor(p.lineGrid);
                  canvas.setLineWidth(0.35);
                  for (var x = step; x < size.x; x += step) {
                    canvas.drawLine(x, 0, x, size.y);
                  }
                  for (var y = step; y < size.y; y += step) {
                    canvas.drawLine(0, y, size.x, y);
                  }
                  canvas.strokePath();
                } else if (dotStyle == 'lined' || dotStyle == 'lined_7mm') {
                  canvas.setStrokeColor(p.lineGrid);
                  canvas.setLineWidth(0.45);
                  for (var y = linedStep; y < size.y; y += linedStep) {
                    canvas.drawLine(8, y, size.x - 8, y);
                  }
                  canvas.strokePath();
                } else {
                  // Default dotted 5mm
                  canvas.setFillColor(p.dotGrid);
                  for (var x = step; x < size.x; x += step) {
                    for (var y = step; y < size.y; y += step) {
                      canvas.drawEllipse(x, y, 0.7, 0.7);
                    }
                  }
                  canvas.fillPath();
                }
              },
            ),
    );
  }

  static pw.Widget _footer(PdfPaperPalette p, String title, int page, int total) => pw.Container(
        margin: const pw.EdgeInsets.only(top: 8),
        padding: const pw.EdgeInsets.only(top: 6),
        decoration: pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: p.rule, width: 0.4))),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(title, style: pw.TextStyle(fontSize: 8.5, color: p.muted)),
            pw.Text('Page $page / $total', style: pw.TextStyle(font: _fontMono, fontSize: 8.5, color: p.muted)),
          ],
        ),
      );
}
