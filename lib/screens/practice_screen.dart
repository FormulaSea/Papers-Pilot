import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../state/nav.dart';
import '../widgets/common.dart';
import 'flashcards_screen.dart';
import 'packs_screen.dart';
import 'questions_screen.dart';

/// Practice tab: Questions, Flashcards and Packs as tabs along the top.
class PracticeScreen extends StatelessWidget {
  const PracticeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final nav = context.watch<NavController>();
    final s = context.watch<AppState>();
    final wide = MediaQuery.of(context).size.width >= 700;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Padding(
            padding: EdgeInsets.fromLTRB(wide ? 32 : 16, wide ? 20 : 4, wide ? 32 : 16, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (wide) ...[
                const PageTitle('Practice'),
                const SizedBox(height: 8),
              ],
              UnderlineTabs(
                labels: const ['Questions', 'Flashcards', 'Packs'],
                index: nav.practiceTab,
                dots: s.readyPdfs > 0 ? const <int>{2} : const <int>{},
                onChanged: nav.goPractice,
              ),
            ]),
          ),
        ),
      ),
      Expanded(
        child: IndexedStack(index: nav.practiceTab, children: [
          TickerMode(enabled: nav.index == 1 && nav.practiceTab == 0, child: const QuestionsScreen()),
          TickerMode(enabled: nav.index == 1 && nav.practiceTab == 1, child: const FlashcardsScreen()),
          TickerMode(enabled: nav.index == 1 && nav.practiceTab == 2, child: const PacksScreen()),
        ]),
      ),
    ]);
  }
}
