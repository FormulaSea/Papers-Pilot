import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/screens/coursework_steps.dart';
import 'package:paperpilot/widgets/common.dart';

void main() {
  testWidgets('a checklist says which exams it is for and is not shown for the next course', (tester) async {
    await tester.runAsync(CWSteps.load);
    final docs = CWSteps.docs('IA', ['IB History', 'IB Mathematics: Analysis & Approaches (First Assessment 2029)', 'IB Physics']);
    expect([for (final d in docs) d.key], ['ia_history', 'ia_maths_2029', 'ia_physics']);
    expect(docs.first.exams, startsWith('For exams up to November 2027.'));
    expect(docs[1].steps, isEmpty); // its criteria are not known yet: never the old ones
    expect(docs.last.exams, isEmpty);
  });

  test('a course that starts after 2025 keeps its year, today\'s courses do not', () {
    expect(canonicalSubjectName('IB Physics (First Assessment 2025)'), 'IB Physics');
    expect(canonicalSubjectName('IB Mathematics: Analysis and Approaches (First Assessment 2021)'),
        'IB Mathematics: Analysis & Approaches');
    expect(canonicalSubjectName('IB Physics (First Assessment 2032)'), 'IB Physics (First Assessment 2032)');
    expect(canonicalSubjectName('IB Mathematics: Analysis & Approaches (First Assessment 2029)'),
        'IB Mathematics: Analysis & Approaches (First Assessment 2029)');
  });
}
