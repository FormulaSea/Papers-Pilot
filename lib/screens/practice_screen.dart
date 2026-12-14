import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../state/nav.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import 'flashcards_screen.dart';
import 'packs_screen.dart';
import 'questions_screen.dart';

/// Practice tab: Questions, Cards and Packs as tabs along the top.
class PracticeScreen extends StatelessWidget {
  const PracticeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final nav = context.watch<NavController>();
    final s = context.watch<AppState>();
    final screenW = MediaQuery.of(context).size.width;
    final wide = screenW >= 700;
    // Matches the two-column question list on tablets.
    final headerMax = screenW >= 1100 ? 1120.0 : 860.0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: headerMax),
          child: Padding(
            padding: EdgeInsets.fromLTRB(wide ? 40 : 16, wide ? 20 : 10, wide ? 40 : 16, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (wide) ...[
                const PageTitle('Practice'),
                const SizedBox(height: 8),
              ],
              GlassSegmented(
                labels: const ['Questions', 'Cards', 'Packs'],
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
