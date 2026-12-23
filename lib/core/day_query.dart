import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _channel = MethodChannel('org.paperpilot/device_power');
const _kZone = 'pp_day_zone';
const _kZoneOffset = 'pp_day_zone_offset';

/// The query that tells the server which day it is here. The time zone's name keeps past work on the right day after
/// the clocks change; the offset alone is only right for today. Background tasks cannot ask the device for the name,
/// so they use the last one while the offset is still the same.
Future<Map<String, String>> dayQuery() async {
  final offset = DateTime.now().timeZoneOffset.inMinutes;
  var zone = '';
  if (!kIsWeb && (Platform.isAndroid || debugZoneFromPlatform)) {
    try {
      zone = (await _channel.invokeMethod<String>('timeZoneId') ?? '').trim();
    } catch (_) {}
    try {
      final sp = await SharedPreferences.getInstance();
      if (zone.isNotEmpty) {
        await sp.setString(_kZone, zone);
        await sp.setInt(_kZoneOffset, offset);
      } else if (sp.getInt(_kZoneOffset) == offset) {
        zone = sp.getString(_kZone) ?? '';
      }
    } catch (_) {}
  }
  return {'tz_offset': '$offset', if (zone.isNotEmpty) 'tz': zone};
}

@visibleForTesting
bool debugZoneFromPlatform = false;
