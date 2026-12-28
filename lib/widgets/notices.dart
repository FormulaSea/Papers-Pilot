import 'package:flutter/material.dart';

import '../core/api.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import 'icons.dart';
import 'lanterns.dart';

/// News about the app: an announcement from the site's admin page.
@immutable
class Notice {
  final String id, title, body, severity, at;
  final bool pinned;
  const Notice({required this.id, required this.title, this.body = '', this.severity = '', this.at = '', this.pinned = false});

  factory Notice.fromJson(Map<String, dynamic> a) => Notice(
        id: asStr(a['id']),
        title: asStr(a['title']),
        body: asStr(a['body']),
        severity: asStr(a['severity']).toLowerCase(),
        at: asStr(a['created_at'], asStr(a['updated_at'])),
        pinned: asBool(a['pinned']),
      );

  /// Pinned first, then the newest.
  static List<Notice> list(Object? json) => [
        for (final a in asList(json).map(asMap))
          if (a['active'] != false && asStr(a['id']).isNotEmpty) Notice.fromJson(a),
      ]..sort((x, y) => x.pinned != y.pinned ? (y.pinned ? 1 : -1) : y.at.compareTo(x.at));

  bool get critical => severity == 'critical';

  String meta(DateTime now) {
    final kind = switch (severity) { 'critical' => 'Critical', 'warning' => 'Notice', 'update' => 'Update', _ => 'Info' };
    final d = DateTime.tryParse(at)?.toLocal();
    if (d == null) return kind;
    if (DateUtils.isSameDay(d, now)) return '$kind · Today, ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    return '$kind · ${d.day} ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][d.month - 1]}';
  }
}

/// The bell beside the profile picture: grey, with a dot when there is something new.
class NoticeBell extends StatelessWidget {
  final int unread;
  final VoidCallback onPressed;
  const NoticeBell({super.key, required this.unread, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Semantics(
      button: true,
      label: unread > 0 ? 'Notifications, $unread unread' : 'Notifications',
      excludeSemantics: true,
      child: Tooltip(
        message: 'Notifications',
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: 40,
            height: 44,
            child: Stack(alignment: Alignment.center, children: [
              PPIcon('bell', size: 21, color: c.muted),
              if (unread > 0)
                Positioned(
                  top: 10,
                  right: 8,
                  child: Container(
                    width: 11,
                    height: 11,
                    decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle, border: Border.all(color: c.bg, width: 2)),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The list: every notification hangs on a rope as a lantern, lit until it is read. [onRead] gets the ones just read.
Future<void> showNotices(BuildContext context, List<Notice> notices, {required Set<String> read, required ValueChanged<Set<String>> onRead}) => PPSheet.show<void>(
      context,
      backgroundColor: PPColors.of(context).paper,
      builder: (_) => _NoticeSheet(notices: notices, read: read, onRead: onRead),
    );

class _NoticeSheet extends StatefulWidget {
  final List<Notice> notices;
  final Set<String> read;
  final ValueChanged<Set<String>> onRead;
  const _NoticeSheet({required this.notices, required this.read, required this.onRead});
  @override
  State<_NoticeSheet> createState() => _NoticeSheetState();
}

class _NoticeSheetState extends State<_NoticeSheet> {
  late final Set<String> _read = {...widget.read};
  String _open = '';

  void _putOut(Iterable<String> ids) {
    final lit = ids.where((id) => !_read.contains(id)).toSet();
    if (lit.isEmpty) return;
    setState(() => _read.addAll(lit));
    widget.onRead(lit);
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final all = widget.notices;
    final unread = all.any((n) => !_read.contains(n.id));
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .82),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 10, 8),
          child: Row(children: [
            Expanded(child: Semantics(header: true, child: Text('Notifications', style: PPType.display(context, size: 20, weight: FontWeight.w600)))),
            if (unread)
              TextButton(
                onPressed: () => _putOut([for (final n in all) n.id]),
                child: Text('Mark all read', style: PPType.body(context, size: 14, weight: FontWeight.w600, color: c.accent, height: 1.2)),
              ),
            IconButton(tooltip: 'Close', onPressed: () => Navigator.of(context).pop(), icon: PPIcon('close', size: 18, color: c.muted)),
          ]),
        ),
        Divider(height: 1, color: c.muted),
        Flexible(
          child: all.isEmpty
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(32, 0, 32, 40),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const RouteLantern(lit: false, width: 56),
                    const SizedBox(height: 6),
                    Text('Nothing new', style: PPType.body(context, size: 18, weight: FontWeight.w600, height: 1.3)),
                    const SizedBox(height: 4),
                    Text('News about Studylantern shows up here.', textAlign: TextAlign.center, style: PPType.body(context, size: 14.5, color: c.ink2, height: 1.45)),
                  ]),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
                  itemCount: all.length,
                  itemBuilder: (context, i) => _row(context, c, all[i], last: i == all.length - 1),
                ),
        ),
      ]),
    );
  }

  Widget _row(BuildContext context, PPColors c, Notice n, {required bool last}) {
    final lit = !_read.contains(n.id), open = _open == n.id && n.body.isNotEmpty;
    return Semantics(
      button: true,
      expanded: n.body.isEmpty ? null : open,
      value: lit ? 'Unread' : null,
      child: InkWell(
        onTap: () {
          if (n.body.isNotEmpty) setState(() => _open = open ? '' : n.id);
          _putOut([n.id]);
        },
        child: Stack(children: [
          // the rope goes down to the next lantern
          if (!last) Positioned(left: 34.5, top: 0, bottom: 0, child: Container(width: 1, color: c.muted)),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              AnimatedCrossFade(
                duration: PPMotion.reduced(context) ? Duration.zero : const Duration(milliseconds: 420),
                crossFadeState: lit ? CrossFadeState.showFirst : CrossFadeState.showSecond,
                firstChild: const RouteLantern(lit: true, width: 30),
                secondChild: const RouteLantern(lit: false, width: 30),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 9, bottom: 6),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(n.title, style: PPType.body(context, size: 16, weight: lit ? FontWeight.w700 : FontWeight.w500, height: 1.35)),
                    if (open) ...[
                      const SizedBox(height: 3),
                      Text(n.body, style: PPType.body(context, size: 14.5, color: c.ink2, height: 1.5)),
                    ],
                    const SizedBox(height: 3),
                    Text(n.meta(DateTime.now()), style: PPType.body(context, size: 13, color: c.muted, height: 1.4)),
                  ]),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
