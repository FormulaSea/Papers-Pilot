import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/theme/tokens.dart';

void main() {
  test('every theme has six accents and a default', () {
    for (final t in PPTheme.values) {
      expect(kAccents[t]!.length, 6);
      expect(accentFor(t, null).id, 'clay');
    }
  });
}
