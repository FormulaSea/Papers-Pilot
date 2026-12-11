import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/widgets/ink.dart';

/// Regression (2026-12-11): `clear_all` marks an empty page as deliberate, so only the explicit
/// "Clear layer" action may send it; strokes the server keeps from other devices must be adopted.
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

  test('server-kept strokes are adopted after an in-flight edit, unless erased meanwhile', () {
    final doc = InkDoc(objects: [stroke('mine_new', 'sp')]);
    doc.deletedIds.add('erased_now');
    final added = doc.adoptServerExtras([
      stroke('phone_1', 'sp'),
      stroke('mine_new', 'sp'),
      stroke('erased_now', 'sp'),
    ]);
    expect(added, 1);
    expect(doc.objects.map((o) => o['id']).toList(), ['phone_1', 'mine_new']);
  });
}
