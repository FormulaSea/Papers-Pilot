import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/day_query.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.paperpilot/device_power');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final offset = DateTime.now().timeZoneOffset.inMinutes;

  setUp(() => debugZoneFromPlatform = true);
  tearDown(() {
    debugZoneFromPlatform = false;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('sends the zone name, and remembers it for background tasks', () async {
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(channel, (c) async => c.method == 'timeZoneId' ? 'Europe/Berlin' : null);
    expect(await dayQuery(), {'tz_offset': '$offset', 'tz': 'Europe/Berlin'});
    messenger.setMockMethodCallHandler(channel, null);
    expect(await dayQuery(), {'tz_offset': '$offset', 'tz': 'Europe/Berlin'});
  });

  test('a remembered zone with another offset is not used', () async {
    SharedPreferences.setMockInitialValues({'pp_day_zone': 'Asia/Tokyo', 'pp_day_zone_offset': offset + 60});
    expect(await dayQuery(), {'tz_offset': '$offset'});
  });
}
