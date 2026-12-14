import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/app_tour.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/icons.dart';
import 'notes_screen.dart';
import 'practice_screen.dart';
import 'today_screen.dart';
import 'you_screen.dart';

/// Four tabs — Today, Practice, Notes, You — as a bottom bar on phones
/// and a left rail on tablets.
class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final nav = NavController();
  final List<GlobalKey> _tabKeys = List.generate(4, (_) => GlobalKey());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final app = context.read<AppState>();
      AppTourController.instance.attach(app, nav);
      AppTourController.instance.maybePromptFirstLogin(app);
    });
  }

  @override
  void dispose() {
    AppTourController.instance.detach(nav);
    nav.dispose();
    super.dispose();
  }

  int _syncIndex(SyncState s) {
    switch (s) {
      case SyncState.syncing:
        return 1;
      case SyncState.offline:
        return 2;
      case SyncState.retry:
        return 3;
      case SyncState.synced:
        return 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: nav,
      child: Consumer2<AppState, NavController>(builder: (context, s, n, _) {
        final c = PPColors.of(context);
        final size = MediaQuery.of(context).size;
        final wide = size.width >= 700;
        final railWidth = size.width >= 1024 ? 96.0 : 84.0;
        final body = Column(children: [
          if (s.maintenance.isNotEmpty && !s.maintenanceDismissed)
            Container(
              width: double.infinity,
              color: c.warnSoft,
              padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
              child: Row(children: [
                Expanded(
                  child: Text(
                    s.maintenance,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: PPType.body(context, size: 13, weight: FontWeight.w500, color: c.warn),
                  ),
                ),
                IconButton(
                  tooltip: 'Dismiss',
                  visualDensity: VisualDensity.compact,
                  onPressed: s.dismissMaintenance,
                  icon: PPIcon('close', size: 16, color: c.warn),
                ),
              ]),
            ),
          if (s.outboxCount > 0)
            Container(
              width: double.infinity,
              color: c.surface2,
              padding: const EdgeInsets.fromLTRB(14, 6, 10, 6),
              child: Row(children: [
                PPIcon('wifi-off', size: 15, color: c.muted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${s.outboxCount} offline change${s.outboxCount == 1 ? '' : 's'} queued',
                    style: PPType.body(context, size: 12.5, color: c.ink2),
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    final synced = await s.drainOutbox(force: true);
                    if (context.mounted) {
                      toast(context, synced > 0 ? 'Synced $synced change${synced == 1 ? '' : 's'}' : 'Still offline. Changes stay queued.');
                    }
                  },
                  child: Text('Sync now', style: PPType.body(context, size: 12.5, weight: FontWeight.w600, color: c.accent)),
                ),
              ]),
            ),
          if (s.deadLetterCount > 0)
            Container(
              width: double.infinity,
              color: c.warnSoft,
              padding: const EdgeInsets.fromLTRB(14, 6, 10, 6),
              child: Row(children: [
                PPIcon('wifi-off', size: 15, color: c.warn),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    "Couldn't sync, ${s.deadLetterCount} change${s.deadLetterCount == 1 ? '' : 's'}",
                    style: PPType.body(context, size: 12.5, color: c.ink2),
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    final synced = await s.retryDeadLetters();
                    if (context.mounted) {
                      toast(context, synced > 0 ? 'Synced $synced change${synced == 1 ? '' : 's'}' : 'Queued again. We will keep trying.');
                    }
                  },
                  child: Text('Retry', style: PPType.body(context, size: 12.5, weight: FontWeight.w600, color: c.accent)),
                ),
              ]),
            ),
          Expanded(
            child: IndexedStack(index: n.index, children: const [
              TodayScreen(),
              PracticeScreen(),
              NotesScreen(),
              YouScreen(),
            ]),
          ),
        ]);
        final pdfReady = s.readyPdfs > 0;

        Widget icon(int i, bool on) {
          if (i == 3) {
            return AvatarCircle(
              avatarId: s.avatar,
              initial: s.user?.initial ?? 'U',
              size: 26,
              dot: syncColor(c, _syncIndex(s.sync)),
            );
          }
          const names = ['home', 'bank', 'notes'];
          return Stack(clipBehavior: Clip.none, children: [
            PPIcon(names[i], size: 22, color: on ? c.accent : c.ink, stroke: on ? 2 : 1.8),
            if (i == 1 && (pdfReady || s.pdfBuilding))
              Positioned(
                top: -3,
                right: -5,
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(color: pdfReady ? c.accent : c.warn, shape: BoxShape.circle, border: Border.all(color: c.bg, width: 2)),
                ),
              ),
          ]);
        }

        Widget item(int i) {
          const labels = ['Today', 'Practice', 'Notes', 'You'];
          final on = n.index == i;
          final semantic = i == 1 && pdfReady ? 'Practice, PDF ready' : labels[i];
          return Semantics(
            key: _tabKeys[i],
            button: true,
            selected: on,
            label: semantic,
            excludeSemantics: true,
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: () {
                n.go(i);
                AppTourController.instance.notifyTabTapped(i);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                height: 54,
                decoration: ShapeDecoration(shape: const StadiumBorder(), color: on ? c.ink.withValues(alpha: c.dark ? .14 : .07) : Colors.transparent),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  icon(i, on),
                  const SizedBox(height: 2),
                  Text(labels[i],
                      maxLines: 1,
                      overflow: TextOverflow.fade,
                      softWrap: false,
                      style: PPType.body(context, size: 10.5, weight: on ? FontWeight.w600 : FontWeight.w500, color: on ? c.accent : c.ink, height: 1.1)),
                ]),
              ),
            ),
          );
        }

        // Tablet rail: every section, like the website. Practice's Questions, Cards and
        // Packs get their own entries; You sits at the bottom.
        Widget railItem({required int tab, int? practice, required String label, String iconName = '', Key? key}) {
          final on = n.index == tab && (practice == null || n.practiceTab == practice);
          final Widget glyph;
          if (tab == 3) {
            glyph = icon(3, on);
          } else if (practice == null) {
            glyph = icon(tab, on);
          } else if (practice == 0) {
            glyph = PPIcon('bank', size: 22, color: on ? c.accent : c.ink, stroke: on ? 2 : 1.8);
          } else if (practice == 2 && (s.pdfBuilding || pdfReady)) {
            glyph = Stack(clipBehavior: Clip.none, children: [
              PPIcon(iconName, size: 22, color: on ? c.accent : c.ink, stroke: on ? 2 : 1.8),
              Positioned(
                right: -3,
                top: -2,
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(color: pdfReady ? c.accent : c.warn, shape: BoxShape.circle, border: Border.all(color: c.bg, width: 2)),
                ),
              ),
            ]);
          } else {
            glyph = PPIcon(iconName, size: 22, color: on ? c.accent : c.ink, stroke: on ? 2 : 1.8);
          }
          return Semantics(
            key: key,
            button: true,
            selected: on,
            label: label,
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () {
                if (practice != null) {
                  n.goPractice(practice);
                } else {
                  n.go(tab);
                }
                AppTourController.instance.notifyTabTapped(tab);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 72,
                padding: const EdgeInsets.symmetric(vertical: 9),
                decoration: BoxDecoration(color: on ? c.ink.withValues(alpha: c.dark ? .14 : .07) : Colors.transparent, borderRadius: BorderRadius.circular(18)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  glyph,
                  const SizedBox(height: 4),
                  Text(label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: PPType.body(context, size: 11, weight: on ? FontWeight.w600 : FontWeight.w500, color: on ? c.accent : c.ink, height: 1.1)),
                ]),
              ),
            ),
          );
        }

        final Widget shellScaffold;
        if (wide) {
          // Tablets: a floating glass rail with every section, like the iPad app.
          shellScaffold = Scaffold(
            body: Stack(children: [
              Positioned.fill(
                left: railWidth + 24,
                child: SafeArea(left: false, child: body),
              ),
              Positioned(
                left: 12,
                top: 0,
                bottom: 0,
                width: railWidth,
                child: SafeArea(
                  right: false,
                  minimum: const EdgeInsets.symmetric(vertical: 14),
                  child: PPGlass(
                    borderRadius: BorderRadius.circular(30),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Column(children: [
                        BrandMark(size: 40, tile: c.primary, plane: c.onPrimary, fold: c.brandFold),
                        const SizedBox(height: 14),
                        railItem(tab: 0, label: 'Today', key: _tabKeys[0]),
                        const SizedBox(height: 4),
                        railItem(tab: 1, practice: 0, label: 'Questions', key: _tabKeys[1]),
                        const SizedBox(height: 4),
                        railItem(tab: 1, practice: 1, label: 'Cards', iconName: 'cards'),
                        const SizedBox(height: 4),
                        railItem(tab: 1, practice: 2, label: 'Packs', iconName: 'pack'),
                        const SizedBox(height: 4),
                        railItem(tab: 2, label: 'Notes', key: _tabKeys[2]),
                        const SizedBox(height: 4),
                        Semantics(
                          button: true,
                          label: 'Search',
                          excludeSemantics: true,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: n.openSearch,
                            child: SizedBox(
                              width: 72,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 9),
                                child: Column(children: [
                                  PPIcon('search', size: 22, color: c.ink, stroke: 1.8),
                                  const SizedBox(height: 4),
                                  Text('Search', style: PPType.body(context, size: 11, weight: FontWeight.w500, color: c.ink, height: 1.1)),
                                ]),
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Container(width: 32, height: 1, color: c.line),
                        ),
                        railItem(tab: 3, label: 'You', key: _tabKeys[3]),
                      ]),
                    ),
                  ),
                ),
              ),
            ]),
          );
        } else {
          // Phones: content runs under a floating glass tab bar with a search button beside it.
          shellScaffold = Scaffold(
            extendBody: true,
            body: SafeArea(bottom: false, child: body),
            bottomNavigationBar: SafeArea(
              top: false,
              minimum: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                child: Row(children: [
                  Expanded(
                    child: PPGlass(
                      padding: const EdgeInsets.all(4),
                      child: Row(children: [for (var i = 0; i < 4; i++) Expanded(child: item(i))]),
                    ),
                  ),
                  const SizedBox(width: 10),
                  PPGlass.circle(
                    context: context,
                    size: 62,
                    label: 'Search questions',
                    icon: PPIcon('search', size: 22, color: c.ink),
                    onTap: n.openSearch,
                  ),
                ]),
              ),
            ),
          );
        }
        return AppTourOverlay(tabKeys: _tabKeys, child: shellScaffold);
      }),
    );
  }
}
