import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/app_tour.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/icons.dart';
import 'flashcards_screen.dart';
import 'notes_screen.dart';
import 'practice_screen.dart';
import 'today_screen.dart';
import 'you_screen.dart';

/// Five tabs — Today, Practice, Cards, Notes, You — as a bottom bar on phones
/// and a left rail on tablets. Tab numbers: see [NavController] (Cards is 4).
class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final nav = NavController();
  final List<GlobalKey> _tabKeys = List.generate(5, (_) => GlobalKey());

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

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 700;
    final railWidth = size.width >= 1024 ? 96.0 : 84.0;
    const body = Column(children: [
      _ShellBanners(),
      Expanded(child: _ShellStack()),
    ]);

    final Widget shellScaffold;
    if (wide) {
      // Tablets: a floating glass rail with every section, like the iPad app.
      shellScaffold = Scaffold(
        body: Stack(children: [
          Positioned.fill(
            left: railWidth + 24,
            child: const SafeArea(left: false, child: body),
          ),
          Positioned(
            left: 12,
            top: 0,
            bottom: 0,
            width: railWidth,
            child: SafeArea(
              right: false,
              minimum: const EdgeInsets.symmetric(vertical: 14),
              child: _ShellRail(tabKeys: _tabKeys),
            ),
          ),
        ]),
      );
    } else {
      // Phones: content runs under a five-tab floating glass bar (search lives inside Questions & Notes).
      shellScaffold = Scaffold(
        extendBody: true,
        body: const SafeArea(bottom: false, child: body),
        bottomNavigationBar: SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: _ShellBottomBar(tabKeys: _tabKeys),
          ),
        ),
      );
    }

    return ChangeNotifierProvider.value(
      value: nav,
      child: AppTourOverlay(tabKeys: _tabKeys, child: shellScaffold),
    );
  }
}

int _shellSyncIndex(SyncState s) {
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

class _ShellBanners extends StatelessWidget {
  const _ShellBanners();

  @override
  Widget build(BuildContext context) {
    final (maintenance, maintenanceDismissed, outboxCount, deadLetterCount) =
        context.select<AppState, (String, bool, int, int)>(
      (s) => (s.maintenance, s.maintenanceDismissed, s.outboxCount, s.deadLetterCount),
    );
    final showMaintenance = maintenance.isNotEmpty && !maintenanceDismissed;
    if (!showMaintenance && outboxCount == 0 && deadLetterCount == 0) {
      return const SizedBox.shrink();
    }
    final c = PPColors.of(context);
    final s = context.read<AppState>();
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (showMaintenance)
        Container(
          width: double.infinity,
          color: c.warnSoft,
          padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
          child: Row(children: [
            Expanded(
              child: Text(
                maintenance,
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
      if (outboxCount > 0)
        Container(
          width: double.infinity,
          color: c.surface2,
          padding: const EdgeInsets.fromLTRB(14, 6, 10, 6),
          child: Row(children: [
            PPIcon('wifi-off', size: 15, color: c.muted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                s.store.outboxUnstored
                    ? 'No space left on this phone. Keep the app open until $outboxCount change${outboxCount == 1 ? ' is' : 's are'} sent.'
                    : '$outboxCount offline change${outboxCount == 1 ? '' : 's'} queued',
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
      if (deadLetterCount > 0)
        Container(
          width: double.infinity,
          color: c.warnSoft,
          padding: const EdgeInsets.fromLTRB(14, 6, 10, 6),
          child: Row(children: [
            PPIcon('wifi-off', size: 15, color: c.warn),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                "Couldn't sync, $deadLetterCount change${deadLetterCount == 1 ? '' : 's'}",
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
    ]);
  }
}

class _ShellStack extends StatelessWidget {
  const _ShellStack();

  @override
  Widget build(BuildContext context) {
    final index = context.select<NavController, int>((n) => n.index);
    return IndexedStack(index: index, children: [
      TickerMode(enabled: index == 0, child: const TodayScreen()),
      TickerMode(enabled: index == 1, child: const PracticeScreen()),
      TickerMode(enabled: index == 2, child: const NotesScreen()),
      TickerMode(enabled: index == 3, child: const YouScreen()),
      TickerMode(enabled: index == NavController.cardsTab, child: const FlashcardsScreen()),
    ]);
  }
}

Widget _shellTabIcon(
  PPColors c,
  int i,
  bool on, {
  required bool pdfReady,
  required bool pdfBuilding,
  required String? avatar,
  required String initial,
  required SyncState sync,
}) {
  if (i == 3) {
    return AvatarCircle(
      avatarId: avatar,
      initial: initial,
      size: 22,
      dot: syncColor(c, _shellSyncIndex(sync)),
    );
  }
  final name = switch (i) { 0 => 'home', 1 => 'bank', 2 => 'notes', _ => 'cards' };
  return Stack(clipBehavior: Clip.none, children: [
    PPIcon(name, size: 22, color: on ? c.accent : c.ink, stroke: on ? 2 : 1.8),
    if (i == 1 && (pdfReady || pdfBuilding))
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

class _ShellBottomBar extends StatelessWidget {
  final List<GlobalKey> tabKeys;
  const _ShellBottomBar({required this.tabKeys});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final navIndex = context.select<NavController, int>((n) => n.index);
    final (pdfReady, pdfBuilding, avatar, initial, sync) =
        context.select<AppState, (bool, bool, String?, String, SyncState)>(
      (s) => (s.readyPdfs > 0, s.pdfBuilding, s.avatar, s.user?.initial ?? 'U', s.sync),
    );
    final n = context.read<NavController>();
    // Bar order; the numbers are the tabs' NavController numbers.
    const order = [0, 1, NavController.cardsTab, 2, 3];
    const labels = {0: 'Today', 1: 'Practice', NavController.cardsTab: 'Cards', 2: 'Notes', 3: 'You'};
    final animDur = PPMotion.of(context, PPMotion.short);

    Widget item(int i) {
      final on = navIndex == i;
      final semantic = i == 1 && pdfReady ? 'Practice, PDF ready' : labels[i]!;
      return Semantics(
        key: tabKeys[i],
        button: true,
        selected: on,
        label: semantic,
        excludeSemantics: true,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () {
            // Practice again while the pack builder is open goes back to the questions.
            if (i == 1 && n.index == 1 && n.practiceTab != 0) {
              n.goPractice(0);
            } else if (i == 2 && n.index == 2) {
              n.goNotesLibrary();
            } else {
              n.go(i);
            }
            AppTourController.instance.notifyTabTapped(i);
          },
          child: AnimatedContainer(
            duration: animDur,
            curve: PPMotion.easeOut,
            constraints: const BoxConstraints(minHeight: 54),
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
            decoration: ShapeDecoration(shape: const StadiumBorder(), color: on ? c.ink.withValues(alpha: c.dark ? .14 : .07) : Colors.transparent),
            child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              _shellTabIcon(c, i, on, pdfReady: pdfReady, pdfBuilding: pdfBuilding, avatar: avatar, initial: initial, sync: sync),
              const SizedBox(height: 3),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(labels[i]!,
                    maxLines: 1,
                    softWrap: false,
                    style: PPType.body(context, size: 10.5, weight: on ? FontWeight.w600 : FontWeight.w500, color: on ? c.accent : c.ink, height: 1.1)),
              ),
            ]),
          ),
        ),
      );
    }

    return PPGlass(
      padding: const EdgeInsets.all(4),
      child: Row(children: [for (final i in order) Expanded(child: item(i))]),
    );
  }
}

class _ShellRail extends StatelessWidget {
  final List<GlobalKey> tabKeys;
  const _ShellRail({required this.tabKeys});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final (navIndex, practiceTab, notesShelf) =
        context.select<NavController, (int, int, int)>((n) => (n.index, n.practiceTab, n.notesShelf));
    final (pdfReady, pdfBuilding, avatar, initial, sync) =
        context.select<AppState, (bool, bool, String?, String, SyncState)>(
      (s) => (s.readyPdfs > 0, s.pdfBuilding, s.avatar, s.user?.initial ?? 'U', s.sync),
    );
    final n = context.read<NavController>();
    final animDur = PPMotion.of(context, PPMotion.short);

    Widget railItem({required int tab, int? practice, int? shelf, required String label, String iconName = '', Key? key}) {
      final on = navIndex == tab &&
          (practice == null || practiceTab == practice) &&
          (shelf == null || notesShelf == shelf);
      final Widget glyph;
      if (tab == 3) {
        glyph = _shellTabIcon(c, 3, on, pdfReady: pdfReady, pdfBuilding: pdfBuilding, avatar: avatar, initial: initial, sync: sync);
      } else if (iconName.isNotEmpty) {
        if (practice == 2 && (pdfBuilding || pdfReady)) {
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
      } else if (practice == null) {
        glyph = _shellTabIcon(c, tab, on, pdfReady: pdfReady, pdfBuilding: pdfBuilding, avatar: avatar, initial: initial, sync: sync);
      } else {
        glyph = PPIcon('bank', size: 22, color: on ? c.accent : c.ink, stroke: on ? 2 : 1.8);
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
            } else if (shelf == 0 && navIndex == 2 && notesShelf == 0) {
              n.goNotesLibrary();
            } else if (shelf != null) {
              n.setNotesShelf(shelf);
            } else if (tab == 1) {
              n.goPractice(0);
            } else {
              n.go(tab);
            }
            AppTourController.instance.notifyTabTapped(tab);
          },
          child: AnimatedContainer(
            duration: animDur,
            curve: PPMotion.easeOut,
            width: 72,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
            decoration: BoxDecoration(color: on ? c.ink.withValues(alpha: c.dark ? .14 : .07) : Colors.transparent, borderRadius: BorderRadius.circular(18)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              glyph,
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label,
                    maxLines: 1,
                    softWrap: false,
                    style: PPType.body(context, size: 11, weight: on ? FontWeight.w600 : FontWeight.w500, color: on ? c.accent : c.ink, height: 1.1)),
              ),
            ]),
          ),
        ),
      );
    }

    return PPGlass(
      borderRadius: BorderRadius.circular(30),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Column(children: [
          const BrandMark(size: 40),
          const SizedBox(height: 14),
          railItem(tab: 0, label: 'Today', key: tabKeys[0]),
          const SizedBox(height: 4),
          railItem(tab: 1, label: 'Questions', key: tabKeys[1]),
          const SizedBox(height: 4),
          railItem(tab: NavController.cardsTab, label: 'Cards', iconName: 'cards', key: tabKeys[NavController.cardsTab]),
          const SizedBox(height: 4),
          railItem(tab: 2, shelf: 0, label: 'Notes', key: tabKeys[2]),
          const SizedBox(height: 4),
          railItem(tab: 2, shelf: 1, label: 'IA & EE', iconName: 'coursework'),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Container(width: 32, height: 1, color: c.line),
          ),
          railItem(tab: 3, label: 'You', key: tabKeys[3]),
        ]),
      ),
    );
  }
}
