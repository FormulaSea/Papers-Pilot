import 'package:flutter/material.dart';

import '../core/models.dart';
import 'question_pager.dart';

/// A full-screen run through a set of questions (a topic, a pack, a mistake drill).
class PracticeSession extends StatelessWidget {
  final String title;
  final List<Question> questions;
  final int initialIndex;
  final int? total;
  final Future<List<Question>> Function()? loadMore;
  final int? timedMinutes;
  const PracticeSession(
      {super.key, required this.title, required this.questions, this.initialIndex = 0, this.total, this.loadMore, this.timedMinutes});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: QuestionPager(
          questions: questions,
          initialIndex: initialIndex,
          total: total,
          title: title,
          loadMore: loadMore,
          timedMinutes: timedMinutes,
          onClose: () => Navigator.of(context).pop(),
          onFinished: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }
}
