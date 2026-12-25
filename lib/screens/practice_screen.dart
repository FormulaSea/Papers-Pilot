import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/icons.dart';
import 'packs_screen.dart';
import 'questions_screen.dart';

/// Practice tab: the question bank. The pack builder opens from Packs in the bar, from the Pack button in
/// Questions (and from "Add page to pack"), with "← Questions" to come back, like the website.
/// Cards has its own tab since 1.9.0.
class PracticeScreen extends StatelessWidget {
  const PracticeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final (navIndex, practiceTab) = context.select<NavController, (int, int)>((n) => (n.index, n.practiceTab));
    final packs = practiceTab == 2;
    return PopScope(
      // only while Practice is the visible tab: every tab stays mounted
      canPop: !(packs && navIndex == 1),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.read<NavController>().goPractice(0);
      },
      child: IndexedStack(index: packs ? 1 : 0, children: [
        TickerMode(enabled: navIndex == 1 && !packs, child: const QuestionsScreen()),
        TickerMode(
          enabled: navIndex == 1 && packs,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const _BackToQuestions(),
            const Expanded(child: PacksScreen()),
          ]),
        ),
      ]),
    );
  }
}

class _BackToQuestions extends StatelessWidget {
  const _BackToQuestions();

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 700;
    return Padding(
      padding: EdgeInsets.fromLTRB(wide ? 32 : 8, wide ? 14 : 4, 16, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => context.read<NavController>().goPractice(0),
          style: TextButton.styleFrom(minimumSize: const Size(48, 44), padding: const EdgeInsets.symmetric(horizontal: 10)),
          icon: PPIcon('arrow-left', size: 18, color: c.ink),
          label: Text('Questions', style: PPType.body(context, size: 14.5, weight: FontWeight.w600, color: c.ink)),
        ),
      ),
    );
  }
}
