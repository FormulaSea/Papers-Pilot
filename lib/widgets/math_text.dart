import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';

import 'net_image.dart';

/// Renders text containing LaTeX the way the website's MathJax does:
/// `$...$` / `\(...\)` inline, `$$...$$` / `\[...\]` on their own line,
/// and `[[IMG:/api/notes/asset/...]]` embedded diagram tokens used in Concept Cards.
class MathText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final TextAlign textAlign;
  const MathText(this.text, {super.key, required this.style, this.textAlign = TextAlign.start});

  static final RegExp _token = RegExp(r'\$\$([\s\S]+?)\$\$|\\\[([\s\S]+?)\\\]|\$([^\$\n]+?)\$|\\\(([\s\S]+?)\\\)');
  static final RegExp _imgToken = RegExp(r'\[\[IMG:([^\]]+)\]\]');

  @override
  Widget build(BuildContext context) {
    if (!_imgToken.hasMatch(text)) {
      return Text.rich(TextSpan(style: style, children: buildSpans(text, style)), textAlign: textAlign);
    }
    final children = <Widget>[];
    var last = 0;
    for (final m in _imgToken.allMatches(text)) {
      if (m.start > last) {
        final chunk = text.substring(last, m.start).trim();
        if (chunk.isNotEmpty) {
          children.add(Text.rich(TextSpan(style: style, children: buildSpans(chunk, style)), textAlign: textAlign));
          children.add(const SizedBox(height: 10));
        }
      }
      final url = (m.group(1) ?? '').trim();
      if (url.isNotEmpty) {
        children.add(NetImage(url));
        children.add(const SizedBox(height: 10));
      }
      last = m.end;
    }
    if (last < text.length) {
      final tail = text.substring(last).trim();
      if (tail.isNotEmpty) {
        children.add(Text.rich(TextSpan(style: style, children: buildSpans(tail, style)), textAlign: textAlign));
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }

  static List<InlineSpan> buildSpans(String text, TextStyle style) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _token.allMatches(text)) {
      if (m.start > last) spans.add(TextSpan(text: text.substring(last, m.start)));
      final display = m.group(1) ?? m.group(2);
      final inline = m.group(3) ?? m.group(4);
      final tex = (display ?? inline ?? '').trim();
      final isDisplay = display != null;
      final mathWidget = Math.tex(
        tex,
        mathStyle: isDisplay ? MathStyle.display : MathStyle.text,
        textStyle: style.copyWith(fontSize: (style.fontSize ?? 16) * (isDisplay ? 1.05 : 1.0)),
        onErrorFallback: (err) => Text(m.group(0) ?? '', style: style),
      );
      if (isDisplay) {
        spans.add(const TextSpan(text: '\n'));
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: mathWidget),
        ));
        spans.add(const TextSpan(text: '\n'));
      } else {
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          baseline: TextBaseline.alphabetic,
          child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: mathWidget),
        ));
      }
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    return spans;
  }
}
