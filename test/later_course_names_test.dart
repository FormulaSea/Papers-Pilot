import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/widgets/common.dart';

void main() {
  test('a course that starts after 2025 keeps its year, today\'s courses do not', () {
    expect(canonicalSubjectName('IB Physics (First Assessment 2025)'), 'IB Physics');
    expect(canonicalSubjectName('IB Mathematics: Analysis and Approaches (First Assessment 2021)'),
        'IB Mathematics: Analysis & Approaches');
    expect(canonicalSubjectName('IB Physics (First Assessment 2032)'), 'IB Physics (First Assessment 2032)');
    expect(canonicalSubjectName('IB Mathematics: Analysis & Approaches (First Assessment 2029)'),
        'IB Mathematics: Analysis & Approaches (First Assessment 2029)');
  });
}
