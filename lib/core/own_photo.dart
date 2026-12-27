import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import 'photo_check.dart';

/// Said to the student as it is.
class PhotoProblem implements Exception {
  final String message;
  const PhotoProblem(this.message);
  @override
  String toString() => message;
}

/// The student's own profile photo on this phone: fetched once for each version and kept until there is a new one.
class OwnPhoto {
  static const side = 512;
  static const _maxBytes = 40 * 1024 * 1024;

  static Future<File> _file(int user) async => File('${(await getApplicationSupportDirectory()).path}/own_photo_u$user.json');

  /// The picture kept here, when it is still [version].
  static Future<String?> read(int user, String version) async {
    try {
      final f = await _file(user);
      if (!await f.exists()) return null;
      final d = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final image = '${d['img']}';
      return d['v'] == version && bytesOf(image) != null ? image : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> keep(int user, String version, String image) async {
    try {
      await (await _file(user)).writeAsString(jsonEncode({'v': version, 'img': image}), flush: true);
    } catch (_) {
      // Shown from memory now and fetched again next time.
    }
  }

  /// Deletes every photo kept here, whoever's it is.
  static Future<void> forget() async {
    try {
      await for (final f in (await getApplicationSupportDirectory()).list()) {
        if (f is File && f.uri.pathSegments.last.startsWith('own_photo_u')) await f.delete();
      }
    } catch (_) {}
  }

  /// The bytes of a "data:image/…;base64," address, or null for anything else.
  static Uint8List? bytesOf(String image) {
    final m = RegExp(r'^data:image/(?:webp|jpeg|png);base64,').firstMatch(image);
    if (m == null) return null;
    try {
      final b = base64Decode(image.substring(m.end));
      return b.isEmpty ? null : b;
    } catch (_) {
      return null;
    }
  }

  /// Which square of a w x h picture is kept: the middle, a little higher in a tall one, where the face usually is.
  @visibleForTesting
  static ui.Rect square(int w, int h) {
    final s = math.min(w, h).toDouble();
    return ui.Rect.fromLTWH((w - s) / 2, h > w ? (h - s) * .35 : 0, s, s);
  }

  /// The chosen picture as the server wants it, after the check on this phone.
  static Future<String> prepare(File file, {Future<bool> Function(Uint8List rgba) refused = PhotoCheck.refused}) async {
    const unreadable = PhotoProblem("This picture can't be opened. Try a JPG or PNG.");
    final int len;
    try {
      len = await file.length();
    } catch (_) {
      throw unreadable;
    }
    if (len > _maxBytes) throw const PhotoProblem('This picture is too large. Choose a smaller one.');
    final ui.Image whole;
    try {
      final codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(await file.readAsBytes()),
        // a camera's full size would take tens of megabytes only to be made small again
        getTargetSize: (w, h) {
          final small = math.min(w, h);
          if (small <= side * 2) return const ui.TargetImageSize();
          final f = side * 2 / small;
          return ui.TargetImageSize(width: (w * f).round(), height: (h * f).round());
        },
      );
      whole = (await codec.getNextFrame()).image;
      codec.dispose();
    } catch (_) {
      throw unreadable;
    }
    try {
      if (math.min(whole.width, whole.height) < 32) throw const PhotoProblem('This picture is too small. Choose a larger one.');
      final from = square(whole.width, whole.height);
      if (await refused(await _draw(whole, from, PhotoCheck.side))) {
        throw const PhotoProblem("This photo doesn't look right for a school site. Try another one.");
      }
      final n = math.min(side, from.width.round());
      return 'data:image/jpeg;base64,${base64Encode(await compute(_jpeg, (n, await _draw(whole, from, n))))}';
    } finally {
      whole.dispose();
    }
  }

  static Future<Uint8List> _draw(ui.Image from, ui.Rect part, int n) async {
    final rec = ui.PictureRecorder();
    final to = ui.Rect.fromLTWH(0, 0, n.toDouble(), n.toDouble());
    ui.Canvas(rec)
      ..drawRect(to, ui.Paint()..color = const ui.Color(0xFFFFFFFF))
      ..drawImageRect(from, part, to, ui.Paint()..filterQuality = ui.FilterQuality.medium);
    final pic = rec.endRecording();
    final out = await pic.toImage(n, n);
    pic.dispose();
    final bytes = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
    out.dispose();
    if (bytes == null) throw const PhotoProblem("This picture can't be opened. Try a JPG or PNG.");
    return bytes.buffer.asUint8List();
  }

  static Uint8List _jpeg((int, Uint8List) x) =>
      img.encodeJpg(img.Image.fromBytes(width: x.$1, height: x.$1, bytes: x.$2.buffer, numChannels: 4), quality: 90);
}
