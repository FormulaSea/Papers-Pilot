import 'package:flutter/material.dart';

import '../core/topic_tree.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'common.dart';
import 'icons.dart';

/// The topic picker of the question filters and Packs: the website's list, several topics and subtopics at once.
/// Returns the new choice, or null when the sheet was dismissed.
Future<Set<String>?> showTopicTreeSheet({
  required BuildContext context,
  required String title,
  required List<TopicSubject> tree,
  required Set<String> initialSelected,
}) async {
  var selected = {...initialSelected};
  final open = <String>{};
  var query = '';
  final done = await PPSheet.show<bool>(
    context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
      final c = PPColors.of(ctx);
      final q = query.trim().toLowerCase();
      final rows = _rows(ctx, tree, selected, open, q,
          pick: (key) => setSt(() => selected = toggleTopic(selected, key, tree)),
          expand: (key) => setSt(() => open.remove(key) ? null : open.add(key)));
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85,
        minChildSize: 0.45,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => Column(children: [
          const SheetHandle(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 16, 8),
            child: Row(children: [
              Expanded(
                child: Text(selected.isEmpty ? title : '$title (${selected.length})',
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.display(ctx, size: 20, weight: FontWeight.w600)),
              ),
              if (selected.isNotEmpty) PPButton('Clear all', kind: BtnKind.ghost, onPressed: () => setSt(() => selected = {})),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: _SearchField(onChanged: (v) => setSt(() => query = v)),
          ),
          Expanded(
            child: rows.isEmpty
                ? Center(child: Text(q.isEmpty ? 'No topics for these filters.' : 'No topic matches.', style: PPType.body(ctx, size: 14, color: c.muted)))
                : ListView.builder(
                    controller: scroll,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                    itemCount: rows.length,
                    itemBuilder: (_, i) => rows[i],
                  ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
            child: SafeArea(
              top: false,
              child: PPButton(selected.isEmpty ? 'Done (All)' : 'Apply (${selected.length})',
                  kind: BtnKind.primary, expand: true, height: 48, onPressed: () => Navigator.pop(ctx, true)),
            ),
          ),
        ]),
      );
    }),
  );
  return done == true ? selected : null;
}

List<Widget> _rows(BuildContext context, List<TopicSubject> tree, Set<String> selected, Set<String> open, String q,
    {required ValueChanged<String> pick, required ValueChanged<String> expand}) {
  final c = PPColors.of(context);
  bool hit(String code, String name) => q.isEmpty || '$code $name'.toLowerCase().contains(q);
  Widget heading(String text, {String note = ''}) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 14, 8, 4),
        child: Semantics(
          header: true,
          child: Text([text, note].where((x) => x.isNotEmpty).join(' · '), style: PPType.body(context, size: 12.5, weight: FontWeight.w700, color: c.muted)),
        ),
      );
  _TopicRow row(String key, String label, {String code = '', int? count, bool sub = false, bool hl = false, bool partial = false, Widget? trailing}) =>
      _TopicRow(
        key: ValueKey(key),
        code: code,
        label: hl ? '$label (HL)' : label,
        count: count,
        sub: sub,
        on: selected.contains(key),
        partial: partial,
        trailing: trailing,
        onTap: () => pick(key),
      );
  Widget chevron(String key, bool isOpen, String what) => IconButton(
        key: ValueKey('open $key'),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        tooltip: what,
        onPressed: () => expand(key),
        icon: PPIcon(isOpen ? 'chev-down' : 'chev-right', size: 16, color: c.muted),
      );

  List<Widget> topicsOf(Syllabus y) {
    final out = <Widget>[];
    final anySubs = y.topics.any((t) => t.subs.isNotEmpty);
    for (final t in y.topics) {
      final subs = t.shownSubs(selected);
      final hits = [for (final x in subs) if (hit(x.code, x.name)) x];
      if (!hit(t.code, t.name) && hits.isEmpty) continue;
      final picked = subs.any((x) => selected.contains(x.key));
      final shown = subs.isNotEmpty && (open.contains(t.key) || picked || (q.isNotEmpty && hits.isNotEmpty));
      out.add(row(t.key, t.name,
          code: t.code,
          count: t.count,
          partial: picked,
          trailing: subs.isNotEmpty ? chevron(t.key, shown, 'Subtopics of ${t.name}') : (anySubs ? const SizedBox(width: 48) : null)));
      if (!shown) continue;
      for (final x in q.isEmpty ? subs : hits) {
        out.add(row(x.key, x.name, code: x.code, count: x.count, sub: true, hl: x.hl));
      }
    }
    return out;
  }

  final out = <Widget>[
    // names picked elsewhere or saved earlier, so that they can be removed
    for (final k in selected)
      if (!isTopicKey(k)) row(k, k),
  ];
  for (final s in tree) {
    final block = <Widget>[];
    final hasCurrent = s.syllabi.any((y) => y.current);
    for (final y in s.syllabi) {
      final body = topicsOf(y);
      if (body.isEmpty && !(q.isNotEmpty && hit('', y.label))) continue;
      if (y.current || !hasCurrent) {
        if (s.syllabi.length > 1 || !y.current) block.add(heading(y.label, note: y.note));
        block.addAll(body);
        continue;
      }
      // a previous syllabus: closed unless opened, something in it is picked, or the search finds something
      final id = 'prev ${y.key}';
      final isOpen = open.contains(id) || selected.any((k) => k == y.key || k.startsWith('${y.key}:')) || (q.isNotEmpty && body.isNotEmpty);
      block.add(InkWell(
        key: ValueKey(id),
        borderRadius: BorderRadius.circular(10),
        onTap: () => expand(id),
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(y.label, style: PPType.body(context, size: 14, weight: FontWeight.w600)),
                if (y.note.isNotEmpty) Text(y.note, style: PPType.body(context, size: 12, color: c.muted)),
              ]),
            ),
            Text('${y.count}', style: PPType.mono(context, size: 11.5, color: c.muted)),
            SizedBox(width: 48, child: Center(child: PPIcon(isOpen ? 'chev-down' : 'chev-right', size: 16, color: c.muted))),
          ]),
        ),
      ));
      if (!isOpen) continue;
      block.add(row(y.key, 'All ${y.label.toLowerCase()} questions', count: y.count));
      block.addAll(body);
    }
    if (block.isEmpty) continue;
    if (tree.length > 1) out.add(heading(shortSubject(s.subject)));
    out.addAll(block);
  }
  return out;
}

/// Keeps its own text controller, which has to live until the sheet has finished closing.
class _SearchField extends StatefulWidget {
  final ValueChanged<String> onChanged;
  const _SearchField({required this.onChanged});
  @override
  State<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<_SearchField> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _text,
        textInputAction: TextInputAction.search,
        decoration: ppInput(context,
            hint: 'Search topics…', prefix: Padding(padding: const EdgeInsets.all(11), child: PPIcon('search', size: 17, color: PPColors.of(context).muted))),
        onChanged: widget.onChanged,
      );
}

class _TopicRow extends StatelessWidget {
  final String code, label;
  final int? count;
  final bool sub, on, partial;
  final Widget? trailing;
  final VoidCallback onTap;
  const _TopicRow({super.key, required this.code, required this.label, required this.count, required this.sub, required this.on, required this.partial, required this.trailing, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final mark = on || partial;
    return Row(children: [
      Expanded(
        child: Semantics(
          checked: on,
          button: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: EdgeInsets.fromLTRB(sub ? 30 : 8, 7, 4, 7),
                child: Row(children: [
                  Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: on ? c.accent : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: mark ? c.accent : c.line2, width: 1.4),
                    ),
                    child: on
                        ? Center(child: PPIcon('check', size: 13, color: c.onAccent))
                        : (partial ? Center(child: Container(width: 10, height: 2, color: c.accent)) : null),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text.rich(
                      TextSpan(children: [
                        if (code.isNotEmpty) TextSpan(text: '$code  ', style: PPType.mono(context, size: 12, color: c.muted)),
                        TextSpan(text: label),
                      ]),
                      style: PPType.body(context, size: sub ? 13.5 : 14, weight: mark ? FontWeight.w600 : FontWeight.w400, color: c.ink, height: 1.3),
                    ),
                  ),
                  if (count != null) ...[const SizedBox(width: 8), Text('$count', style: PPType.mono(context, size: 11.5, color: c.muted))],
                ]),
              ),
            ),
          ),
        ),
      ),
      if (trailing != null) trailing!,
    ]);
  }
}
