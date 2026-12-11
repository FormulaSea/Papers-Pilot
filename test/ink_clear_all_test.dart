import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/widgets/ink.dart';

/// Regression (2026-12-11): the server now treats `clear_all` as a deliberate wipe that beats newer
/// cloud strokes, so only the explicit "Clear layer" action may send it.
void main() {
  Map<String, dynamic> stroke(String id, String surface) => {
        'id': id,
        'type': 'pen',
        'surface': surface,
        'points': [
          [0.1, 0.1],
          [0.2, 0.2]
        ],
      };

  test('erasing the last stroke does not request clear_all', () {
    final doc = InkDoc(objects: [stroke('a', 'sp')]);
    doc.select('a');
    doc.deleteSelected();
    expect(doc.objects, isEmpty);
    expect(doc.deletedIds, contains('a'));
    expect(doc.sendClearAll, isFalse);
  });

  test('explicit clear of every surface requests clear_all', () {
    final doc = InkDoc(objects: [stroke('a', 'sp'), stroke('b', 'q')]);
    doc.clearSurface('sp');
    expect(doc.sendClearAll, isFalse, reason: 'question layer still has ink');
    doc.clearSurface('q');
    expect(doc.sendClearAll, isTrue);
  });

  test('drawing after a clear, or a cloud refresh, cancels clear_all', () {
    final doc = InkDoc(objects: [stroke('a', 'sp')]);
    doc.clearSurface(null);
    expect(doc.sendClearAll, isTrue);
    doc.objects.add(stroke('c', 'sp'));
    expect(doc.sendClearAll, isFalse);
    doc.objects.clear();
    doc.replaceFromCloud([], '2026-12-11T00:00:00Z');
    expect(doc.clearRequested, isFalse);
    expect(doc.sendClearAll, isFalse);
  });
}
