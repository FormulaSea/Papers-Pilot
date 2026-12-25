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
import '../widgets/web_ui.dart';
import 'flashcards_screen.dart';
import 'notes_screen.dart';
import 'practice_screen.dart';
import 'today_screen.dart';
import 'you_screen.dart';

/// Today, Questions, Packs, Cards, Notes and Progress as a bottom bar on phones
/// and a left rail on tablets. Tab numbers: see [NavController] (Cards is 4).
class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final nav = NavController();
  final List<GlobalKey> _tabKeys = List.generate(6, (_) => GlobalKey());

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
        body: ThemeBackdrop(child: Stack(children: [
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
        ])),
      );
    } else {
      // Phones: content runs under a floating glass bar (search lives inside Questions & Notes).
      shellScaffold = Scaffold(
        extendBody: true,
        body: const SafeArea(bottom: false, child: ThemeBackdrop(child: body)),
        bottomNavigationBar: SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: 10),
          child: Padding(
            // Six labels need the width on small phones.
            padding: size.width < 400 ? const EdgeInsets.fromLTRB(8, 0, 8, 6) : const EdgeInsets.fromLTRB(16, 0, 16, 6),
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
}) {
  final name = switch (i) { 0 => 'home', 1 => 'bank', 2 => 'notes', 3 => 'progress', NavController.packsButton => 'pack', _ => 'cards' };
  return Stack(clipBehavior: Clip.none, children: [
    PPIcon(name, size: 22, color: on ? c.accent : c.ink, stroke: on ? 2 : 1.8),
    if (i == NavController.packsButton && (pdfReady || pdfBuilding))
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
    final navIndex = context.select<NavController, int>((n) => n.barIndex);
    final (pdfReady, pdfBuilding) = context.select<AppState, (bool, bool)>((s) => (s.readyPdfs > 0, s.pdfBuilding));
    final n = context.read<NavController>();
    // Bar order; the numbers are the tabs' NavController numbers.
    const order = [0, 1, NavController.packsButton, NavController.cardsTab, 2, 3];
    const labels = {0: 'Today', 1: 'Questions', NavController.packsButton: 'Packs', NavController.cardsTab: 'Cards', 2: 'Notes', 3: 'Progress'};
    final animDur = PPMotion.of(context, PPMotion.short);

    TextStyle labelStyle(double size, bool on) =>
        PPType.body(context, weight: on ? FontWeight.w600 : FontWeight.w500, color: on ? c.accent : c.ink, height: 1.1)
            .copyWith(fontSize: size); // after body(), which has a smallest size

    /// One size for all labels: the largest at which the longest still fits its button.
    double labelSize(double width) {
      var widest = 0.0;
      for (final label in labels.values) {
        final p = TextPainter(
          text: TextSpan(text: label, style: labelStyle(10.5, true)),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        if (p.width > widest) widest = p.width;
        p.dispose();
      }
      return widest <= width ? 10.5 : 10.5 * width / widest;
    }

    Widget item(int i, double size) {
      final on = navIndex == i;
      final semantic = i == NavController.packsButton && pdfReady ? 'Packs, PDF ready' : labels[i]!;
      return Semantics(
        key: tabKeys[i],
        button: true,
        selected: on,
        label: semantic,
        excludeSemantics: true,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () {
            if (i == 1) {
              n.goPractice(0);
            } else if (i == NavController.packsButton) {
              n.openPacks();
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
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: ShapeDecoration(shape: const StadiumBorder(), color: on ? c.ink.withValues(alpha: c.dark ? .14 : .07) : Colors.transparent),
            child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              _shellTabIcon(c, i, on, pdfReady: pdfReady, pdfBuilding: pdfBuilding),
              const SizedBox(height: 3),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(labels[i]!,
                    maxLines: 1,
                    softWrap: false,
                    style: labelStyle(size, on)),
              ),
            ]),
          ),
        ),
      );
    }

    return PPGlass(
      padding: const EdgeInsets.all(4),
      child: LayoutBuilder(builder: (context, box) {
        final size = labelSize(box.maxWidth / order.length - 5);
        return Row(children: [for (final i in order) Expanded(child: item(i, size))]);
      }),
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
    final (pdfReady, pdfBuilding) = context.select<AppState, (bool, bool)>((s) => (s.readyPdfs > 0, s.pdfBuilding));
    final n = context.read<NavController>();
    final animDur = PPMotion.of(context, PPMotion.short);

    Widget railItem({required int tab, int? practice, int? shelf, required String label, String iconName = '', Key? key}) {
      final on = navIndex == tab &&
          (practice == null || practiceTab == practice) &&
          (shelf == null || notesShelf == shelf);
      final Widget glyph;
      if (tab == 3) {
        glyph = _shellTabIcon(c, 3, on, pdfReady: pdfReady, pdfBuilding: pdfBuilding);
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
        glyph = _shellTabIcon(c, tab, on, pdfReady: pdfReady, pdfBuilding: pdfBuilding);
      } else {
        glyph = PPIcon('bank', size: 22, color: on ? c.accent : c.ink, stroke: on ? 2 : 1.8);
      }
      return Semantics(
        key: key,
        button: true,
        selected: on,
        label: practice == 2 && pdfReady ? '$label, PDF ready' : label,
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
          railItem(tab: 1, practice: 0, label: 'Questions', key: tabKeys[1]),
          const SizedBox(height: 4),
          railItem(tab: 1, practice: 2, label: 'Packs', iconName: 'pack', key: tabKeys[NavController.packsButton]),
          const SizedBox(height: 4),
          railItem(tab: NavController.cardsTab, label: 'Cards', iconName: 'cards', key: tabKeys[NavController.cardsTab]),
          const SizedBox(height: 4),
          railItem(tab: 2, shelf: 0, label: 'Notes', key: tabKeys[2]),
          const SizedBox(height: 4),
          railItem(tab: 2, shelf: 1, label: 'IA & EE', iconName: 'coursework'),
          const SizedBox(height: 4),
          railItem(tab: 2, shelf: 2, label: 'Languages', iconName: 'subj-language'),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Container(width: 32, height: 1, color: c.line),
          ),
          railItem(tab: 3, label: 'Progress', key: tabKeys[3]),
        ]),
      ),
    );
  }
}
