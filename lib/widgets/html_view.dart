import 'package:flutter/material.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'math_text.dart';

/// Renders the revision-note HTML the server stores (headings, paragraphs, lists,
/// bold/italic, tables as text) with LaTeX support. Caches the parsed DOM fragment
/// so parent rebuilds don't re-parse HTML on every frame.
class HtmlNoteView extends StatefulWidget {
  final String html;
  final double scale;
  const HtmlNoteView(this.html, {super.key, this.scale = 1});

  @override
  State<HtmlNoteView> createState() => _HtmlNoteViewState();
}

class _HtmlNoteViewState extends State<HtmlNoteView> {
  late dom.DocumentFragment _doc;

  @override
  void initState() {
    super.initState();
    _doc = html_parser.parseFragment(widget.html);
  }

  @override
  void didUpdateWidget(covariant HtmlNoteView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.html != widget.html) {
      _doc = html_parser.parseFragment(widget.html);
    }
  }

  @override
  Widget build(BuildContext context) {
    final blocks = <Widget>[];
    for (final n in _doc.nodes) {
      _block(context, n, blocks, 0);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: blocks);
  }

  double get scale => widget.scale;
  TextStyle _base(BuildContext c) => PPType.serif(c, size: 17 * scale);

  void _block(BuildContext context, dom.Node n, List<Widget> out, int depth) {
    final c = PPColors.of(context);
    if (n is dom.Text) {
      final t = n.text.trim();
      if (t.isNotEmpty) out.add(Padding(padding: const EdgeInsets.only(bottom: 10), child: MathText(t, style: _base(context))));
      return;
    }
    if (n is! dom.Element) return;
    final tag = n.localName ?? '';
    switch (tag) {
      case 'h1':
      case 'h2':
        out.add(Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 8),
          child: Text.rich(TextSpan(children: _inline(context, n, PPType.display(context, size: (tag == 'h1' ? 26 : 21) * scale)))),
        ));
        return;
      case 'h3':
      case 'h4':
        out.add(Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 6),
          child: Text.rich(TextSpan(children: _inline(context, n, PPType.body(context, size: 16.5 * scale, weight: FontWeight.w600)))),
        ));
        return;
      case 'p':
      case 'div':
      case 'section':
      case 'article':
        if (n.children.any((e) => const ['p', 'ul', 'ol', 'h2', 'h3', 'div', 'table'].contains(e.localName))) {
          for (final ch in n.nodes) {
            _block(context, ch, out, depth);
          }
          return;
        }
        out.add(Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text.rich(TextSpan(children: _inline(context, n, _base(context)))),
        ));
        return;
      case 'ul':
      case 'ol':
        var i = 0;
        for (final li in n.children.where((e) => e.localName == 'li')) {
          i++;
          final bullet = tag == 'ol' ? '$i.' : '•';
          out.add(Padding(
            padding: EdgeInsets.only(left: 6.0 + depth * 18, bottom: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 22, child: Text(bullet, style: _base(context).copyWith(color: c.muted))),
              Expanded(child: Text.rich(TextSpan(children: _inline(context, li, _base(context))))),
            ]),
          ));
        }
        out.add(const SizedBox(height: 6));
        return;
      case 'aside':
        out.add(Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: c.surface2,
            borderRadius: BorderRadius.circular(8),
            border: Border(left: BorderSide(color: c.accent, width: 3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final ch in n.nodes) ...(() {
                final sub = <Widget>[];
                _block(context, ch, sub, depth + 1);
                return sub;
              })(),
            ],
          ),
        ));
        return;
      case 'figure':
        for (final ch in n.nodes) {
          _block(context, ch, out, depth);
        }
        return;
      case 'img':
        final src = (n.attributes['src'] ?? '').trim();
        if (src.isNotEmpty) {
          out.add(Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.network(
                src,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          ));
        }
        return;
      case 'blockquote':
        out.add(Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.only(left: 14),
          decoration: BoxDecoration(border: Border(left: BorderSide(color: c.accent, width: 3))),
          child: Text.rich(TextSpan(children: _inline(context, n, _base(context).copyWith(color: c.ink2)))),
        ));
        return;
      case 'table':
        final rows = n.querySelectorAll('tr');
        out.add(Container(
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(8)),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              border: TableBorder.symmetric(inside: BorderSide(color: c.line)),
              children: [
                for (final r in rows)
                  TableRow(children: [
                    for (final cell in r.children)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text.rich(TextSpan(
                            children: _inline(
                                context,
                                cell,
                                PPType.body(context,
                                    size: 14 * scale, weight: cell.localName == 'th' ? FontWeight.w600 : FontWeight.w400)))),
                      ),
                  ]),
              ],
            ),
          ),
        ));
        return;
      case 'br':
        return;
      default:
        out.add(Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text.rich(TextSpan(children: _inline(context, n, _base(context)))),
        ));
    }
  }

  List<InlineSpan> _inline(BuildContext context, dom.Node n, TextStyle style) {
    final out = <InlineSpan>[];
    for (final ch in n.nodes) {
      if (ch is dom.Text) {
        out.addAll(MathText.buildSpans(ch.text.replaceAll(RegExp(r'\s+'), ' '), style));
      } else if (ch is dom.Element) {
        final t = ch.localName;
        var st = style;
        if (t == 'strong' || t == 'b') st = style.copyWith(fontWeight: FontWeight.w700);
        if (t == 'em' || t == 'i') st = style.copyWith(fontStyle: FontStyle.italic);
        if (t == 'code') st = PPType.mono(context, size: (style.fontSize ?? 16) * 0.85, color: style.color);
        if (t == 'mark') st = style.copyWith(backgroundColor: const Color(0x66FDE047));
        if (t == 'br') {
          out.add(const TextSpan(text: '\n'));
          continue;
        }
        if (t == 'sup' || t == 'sub') {
          out.add(WidgetSpan(
            alignment: t == 'sup' ? PlaceholderAlignment.top : PlaceholderAlignment.bottom,
            child: Text(ch.text, style: style.copyWith(fontSize: (style.fontSize ?? 16) * 0.7)),
          ));
          continue;
        }
        out.add(TextSpan(children: _inline(context, ch, st), style: st));
      }
    }
    return out;
  }
}
