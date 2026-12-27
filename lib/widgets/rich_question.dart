import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';

/// Studylantern originals: questions written for the site (not taken from a past paper), stored as structured
/// content (stem, figure, parts, options, markscheme) and drawn here, like the website's ppRichQuestionHtml.

String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

String _esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

double _num(Object? x) {
  final v = x is num ? x.toDouble() : double.tryParse('$x');
  return v != null && v.isFinite ? v : 0;
}

int _niceStep(double max) {
  if (max <= 8) return 1;
  if (max <= 20) return 2;
  if (max <= 40) return 5;
  return 10;
}

String _fmt(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

/// The figure as SVG (same drawings as the website), or '' when the type is unknown.
String richFigureSvg(Map<String, dynamic> fig, PPColors c) {
  final ink = _hex(c.ink), ink2 = _hex(c.ink2), line = _hex(c.line), muted = _hex(c.muted);
  final primary = _hex(c.primary), accent = _hex(c.accent), surface2 = _hex(c.surface2);
  const font = 'font-family="Inter, Arial, sans-serif"';
  final type = asStr(fig['type']);
  if (type == 'vt_graph') {
    final pts = asList(fig['points']).map((p) {
      final l = asList(p);
      return [l.isNotEmpty ? _num(l[0]) : 0.0, l.length > 1 ? _num(l[1]) : 0.0];
    }).toList();
    if (pts.length < 2) return '';
    final tMax = pts.map((p) => p[0]).reduce(math.max);
    final vMax = pts.map((p) => p[1]).reduce(math.max);
    if (tMax <= 0 || vMax <= 0) return '';
    final xs = tMax <= 30 ? 5 : 10;
    final ys = _niceStep(vMax);
    final xMax = (tMax / xs).ceil() * xs;
    final yMax = ((vMax / ys).floor() + 1) * ys;
    const l = 62.0, t = 22.0, w = 500.0, h = 270.0;
    double px(num v) => l + (v / xMax) * w;
    double py(num v) => t + h - (v / yMax) * h;
    final grid = StringBuffer(), lab = StringBuffer();
    for (var x = 0; x <= xMax; x += xs) {
      grid.write('<line x1="${px(x)}" y1="$t" x2="${px(x)}" y2="${t + h}"/>');
      lab.write('<text x="${px(x)}" y="${t + h + 20}" text-anchor="middle">$x</text>');
    }
    for (var v = 0; v <= yMax; v += ys) {
      grid.write('<line x1="$l" y1="${py(v)}" x2="${l + w}" y2="${py(v)}"/>');
      lab.write('<text x="${l - 10}" y="${py(v) + 4}" text-anchor="end">$v</text>');
    }
    final poly = pts.map((p) => '${px(p[0]).toStringAsFixed(1)},${py(p[1]).toStringAsFixed(1)}').join(' ');
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 600 340" $font>'
        '<g stroke="$line" stroke-width="1">$grid</g>'
        '<g stroke="$ink" stroke-width="1.5" fill="none"><line x1="$l" y1="${t + h}" x2="${l + w + 10}" y2="${t + h}"/>'
        '<line x1="$l" y1="${t + h}" x2="$l" y2="${t - 8}"/></g>'
        '<polyline points="$poly" fill="none" stroke="$primary" stroke-width="3" stroke-linejoin="round"/>'
        '<g font-size="13" fill="$ink2">$lab'
        '<text x="${l + w / 2}" y="${t + h + 42}" text-anchor="middle">${_esc(asStr(fig['x_label']))}</text>'
        '<text x="16" y="${t + h / 2}" text-anchor="middle" transform="rotate(-90 16 ${t + h / 2})">${_esc(asStr(fig['y_label']))}</text></g>'
        '</svg>';
  }
  if (type == 'horizontal_launch') {
    final hgt = math.max(0.01, _num(fig['height']));
    final rng = math.max(0.01, _num(fig['range']));
    const top = 64.0, gy = 290.0, x0 = 120.0;
    final span = math.max(140.0, math.min(430.0, (gy - top) * (rng / hgt)));
    final x1 = x0 + span;
    final ground = asStr(fig['ground']);
    final platform = asStr(fig['platform']);
    final sea = ground == 'sea'
        ? '<path d="M$x0,${gy + 6} ${List.filled(16, 'q15,6 30,0').join(' ')}" fill="none" stroke="$primary" stroke-opacity=".45" stroke-width="1.5"/>'
        : '';
    final solid = 'fill="$surface2" stroke="$muted" stroke-width="1.5"';
    final thin = 'stroke="$ink2" stroke-width="1.2" fill="none"';
    var plat = '';
    if (platform == 'cliff') {
      plat = '<path $solid d="M24,$top L$x0,$top L$x0,$gy L24,$gy Z"/>';
    } else if (platform == 'table') {
      plat = '<path $solid d="M24,$top H$x0 V${top + 12} H24 Z"/><path $thin d="M40,${top + 12} V$gy M${x0 - 16},${top + 12} V$gy"/>';
    } else if (platform == 'drone') {
      plat = '<rect $solid x="${x0 - 26}" y="${top - 14}" width="34" height="10" rx="4"/>'
          '<path $thin d="M${x0 - 34},${top - 18} h16 M${x0 - 2},${top - 18} h16 M${x0 - 26},${top - 14} v-4 M${x0 + 6},${top - 14} v-4"/>';
    }
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 600 330" $font>'
        '$plat'
        '<path d="M20,$gy L585,$gy" stroke="$ink" stroke-width="1.5" fill="none"/>$sea'
        '<path d="M$x0,$top Q${(x0 + x1) / 2},$top $x1,$gy" fill="none" stroke="$accent" stroke-width="2.5" stroke-dasharray="7 6"/>'
        '<circle cx="$x0" cy="$top" r="6" fill="$ink"/>'
        '<path d="M${x0 + 8},$top h58" stroke="$ink" stroke-width="2"/><path d="M${x0 + 68},$top l-10,-5 v10 z" fill="$ink"/>'
        '<text x="${x0 + 14}" y="${top - 12}" font-size="14" fill="$ink">${_esc(asStr(fig['speed_label']))}</text>'
        '<path $thin d="M${x0 + 10},${top + 18} V${gy - 8}"/>'
        '<path d="M${x0 + 10},${top + 14} l-5,10 h10 z M${x0 + 10},${gy - 4} l-5,-10 h10 z" fill="$ink"/>'
        '<text x="${x0 + 20}" y="${(top + gy) / 2 + 5}" font-size="14" fill="$ink">${_esc(asStr(fig['height_label']))}</text>'
        '<text x="${math.min(585, x1 + 40)}" y="${gy + 24}" text-anchor="end" font-size="13" fill="$ink2">${_esc(ground)}</text>'
        '</svg>';
  }
  return '';
}

/// "Studylantern original" chip for questions written for the site.
class OriginChip extends StatelessWidget {
  final Question q;
  const OriginChip(this.q, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final label = q.origin.replaceAll('PaperPilot', 'Studylantern');
    return Tooltip(
      message: 'Written for Studylantern, not taken from a past paper',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(999)),
        child: Text(label, style: PPType.body(context, size: 12, weight: FontWeight.w600, color: c.accent, height: 1.2)),
      ),
    );
  }
}

/// The question: stem paragraphs, the figure, then the parts with their marks.
class RichQuestionBody extends StatelessWidget {
  final Question q;
  final bool showParts;
  const RichQuestionBody(this.q, {super.key, this.showParts = true});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final content = q.content!;
    final serif = PPType.serif(context, size: 17).copyWith(color: c.ink, height: 1.6);
    final fig = content['figure'] is Map ? richFigureSvg(asMap(content['figure']), c) : '';
    final parts = asList(content['parts']).map(asMap).toList();
    final options = asList(content['options']).map(asMap).where((o) => asStr(o['letter']).isNotEmpty).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final t in asList(content['stem'])) ...[
        Text('$t', style: serif),
        const SizedBox(height: 10),
      ],
      if (fig.isNotEmpty) ...[
        Semantics(
          label: asStr(asMap(content['figure'])['alt'], 'Diagram'),
          image: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: SvgPicture.string(fig, fit: BoxFit.contain, excludeFromSemantics: true),
          ),
        ),
        const SizedBox(height: 10),
      ],
      if (showParts)
        for (final p in parts)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 34,
                child: Text('(${asStr(p['label'])})', style: PPType.body(context, size: 14, weight: FontWeight.w700, height: 1.75)),
              ),
              Expanded(child: Text(asStr(p['text']), style: PPType.serif(context, size: 16).copyWith(color: c.ink, height: 1.55))),
              const SizedBox(width: 8),
              Text('[${asInt(p['marks'])}]', style: PPType.mono(context, size: 12.5, color: c.muted).copyWith(height: 1.9)),
            ]),
          ),
      for (final o in options)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 30, child: Text(asStr(o['letter']), style: PPType.body(context, size: 15, weight: FontWeight.w700, height: 1.55))),
            Expanded(child: Text(asStr(o['text']), style: PPType.serif(context, size: 16).copyWith(color: c.ink, height: 1.55))),
          ]),
        ),
    ]);
  }
}

/// The markscheme: per part, its lines with their marks, and examiner notes.
class RichMarkscheme extends StatelessWidget {
  final Question q;
  const RichMarkscheme(this.q, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final content = q.content!;
    final body = PPType.body(context, size: 14.5, color: c.ink2, height: 1.5);
    final secs = asList(content['markscheme']).map(asMap).toList();
    final options = asList(content['options']).map(asMap).toList();
    final why = q.isMcq ? options.firstWhere((o) => asStr(o['letter']).toUpperCase() == q.mcqAnswer, orElse: () => const {}) : const <String, dynamic>{};
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (q.isMcq && RegExp(r'^[ABCD]$').hasMatch(q.mcqAnswer)) ...[
        Text('Answer: ${q.mcqAnswer}', style: PPType.body(context, size: 15, weight: FontWeight.w700, color: c.ok)),
        if (asStr(why['why']).isNotEmpty) Text(asStr(why['why']), style: body),
        const SizedBox(height: 10),
      ],
      for (final sec in secs) ...[
        if (asStr(sec['label']).isNotEmpty)
          Text('(${asStr(sec['label'])})', style: PPType.body(context, size: 14.5, weight: FontWeight.w700, color: c.ink)),
        for (final ln in asList(sec['lines']).map(asMap))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(asStr(ln['text']), style: body)),
              if (asStr(ln['mark']).isNotEmpty) ...[
                const SizedBox(width: 12),
                Text(asStr(ln['mark']), style: PPType.mono(context, size: 13, weight: FontWeight.w600, color: c.primary).copyWith(height: 1.7)),
              ],
            ]),
          ),
        for (final n in asList(sec['notes']))
          Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(color: c.warnSoft, borderRadius: BorderRadius.circular(8)),
            child: Text('$n', style: PPType.body(context, size: 13, color: c.warn, height: 1.4)),
          ),
        const SizedBox(height: 12),
      ],
    ]);
  }
}
