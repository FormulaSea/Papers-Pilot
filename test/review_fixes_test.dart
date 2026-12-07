import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/local_analytics.dart';

void main() {
  test('offline home carries totals so Today does not read 0 offline', () {
    final qs = [
      {'id': 1, 'subject_name': 'Physics', 'topic': 'A.1 Kinematics', 'mastery_status': 'correct'},
      {'id': 2, 'subject_name': 'Physics', 'topic': 'A.1 Kinematics', 'mastery_status': 'wrong'},
      {'id': 3, 'subject_name': 'Physics', 'topic': 'A.2 Forces', 'mastery_status': 'partial'},
      {'id': 4, 'subject_name': 'Physics', 'topic': 'A.2 Forces', 'mastery_status': 'unseen'},
    ];
    final home = LocalAnalytics.buildOfflineHome(qs, const []);
    final totals = home['totals'] as Map;
    expect(totals['attempted'], 3);
    expect(totals['mistakes'], 2);
  });
}
