import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The website's check of a new profile photo, on this phone: the picture is not sent anywhere for it.
///
/// Model: NSFWJS MobileNetV2, 224 px, 8-bit weights (MIT, Infinite Red). tool/photo_check/convert.py writes the
/// assets. Anything that goes wrong, or takes too long, lets the photo through, as on the website.
class PhotoCheck {
  static const side = 224;
  static const limit = Duration(seconds: 15);

  /// Drawing, hentai, neutral, porn, sexy.
  static bool refuses(List<double> p) => p.length == 5 && (p[3] >= .85 || p[1] >= .95 || p[1] + p[3] >= .95);

  /// [rgba]: the square photo at 224 x 224.
  static Future<bool> refused(Uint8List rgba) async {
    try {
      final net = await rootBundle.loadString('assets/photo_check/net.json', cache: false);
      final weights = await rootBundle.load('assets/photo_check/weights.bin');
      final bytes = Uint8List.sublistView(weights);
      return refuses(await _run(net, bytes, rgba).timeout(limit));
    } catch (_) {
      return false;
    }
  }

  static Future<List<double>> _run(String net, Uint8List weights, Uint8List rgba) => Isolate.run(() => classify(net, weights, rgba));

  @visibleForTesting
  static List<double> classify(String net, Uint8List weights, Uint8List rgba) {
    final x = Float32List(side * side * 3);
    for (var i = 0, j = 0; j < x.length; i += 4) {
      x[j++] = rgba[i] / 255;
      x[j++] = rgba[i + 1] / 255;
      x[j++] = rgba[i + 2] / 255;
    }
    return _Net(jsonDecode(net) as Map<String, dynamic>, weights).run(_Map(side, side, 3, x));
  }
}

/// Height x width x channels, in that order.
class _Map {
  final int h, w, c;
  final Float32List d;
  _Map(this.h, this.w, this.c, [Float32List? data]) : d = data ?? Float32List(h * w * c);
}

class _Net {
  final List<Map<String, dynamic>> layers;
  final Map<String, dynamic> _at;
  final Uint8List _bytes;
  _Net(Map<String, dynamic> net, this._bytes)
      : layers = (net['layers'] as List).cast<Map<String, dynamic>>(),
        _at = net['weights'] as Map<String, dynamic>;

  Float32List _weight(String name) {
    final w = _at[name] as List;
    final from = w[0] as int, n = (w[1] as List).cast<int>().fold(1, (a, b) => a * b);
    final min = (w[2] as num).toDouble(), scale = (w[3] as num).toDouble();
    final out = Float32List(n);
    for (var i = 0; i < n; i++) {
      out[i] = _bytes[from + i] * scale + min;
    }
    return out;
  }

  List<int> _shape(String name) => ((_at[name] as List)[1] as List).cast<int>();

  List<double> run(_Map input) {
    final left = <String, int>{}; // how many layers still need each result
    for (final l in layers) {
      for (final i in l['i'] as List) {
        left['$i'] = (left['$i'] ?? 0) + 1;
      }
    }
    final done = <String, _Map>{'': input};
    late _Map out;
    for (final l in layers) {
      final name = l['n'] as String;
      final ins = [for (final i in l['i'] as List) done['$i']!];
      for (final i in l['i'] as List) {
        final n = left['$i'] = left['$i']! - 1;
        if (n == 0) done.remove('$i');
      }
      final x = ins.first;
      out = switch (l['k']) {
        'conv' => _conv(x, name, l['s'] as int),
        'depth' => _depth(x, name, l['s'] as int, l['same'] == true),
        'norm' => _norm(x, name),
        'relu6' => _relu6(x),
        'add' => _add(x, ins[1]),
        'pad' => _pad(x),
        'mean' => _mean(x),
        'dense' => _dense(x, name, l['act'] as String),
        final k => throw StateError('$k'),
      };
      done[name] = out;
    }
    return out.d.toList();
  }

  // Only 1 x 1 (padding makes no difference) and the first layer's 3 x 3 with its padding already added.
  _Map _conv(_Map x, String name, int stride) {
    final shape = _shape('$name/kernel');
    final size = shape[0], outs = shape[3], ins = x.c;
    final k = _weight('$name/kernel').buffer.asFloat32x4List(); // every number of filters here is a multiple of 4
    final wide = outs ~/ 4;
    final h = (x.h - size) ~/ stride + 1, w = (x.w - size) ~/ stride + 1;
    final out = _Map(h, w, outs);
    final to = out.d.buffer.asFloat32x4List();
    var o = 0;
    for (var r = 0; r < h; r++) {
      for (var c = 0; c < w; c++, o += wide) {
        var ki = 0;
        for (var a = 0; a < size; a++) {
          var from = ((r * stride + a) * x.w + c * stride) * ins;
          for (var b = 0; b < size * ins; b++, ki += wide) {
            final v = x.d[from++];
            if (v == 0) continue;
            final v4 = Float32x4.splat(v);
            for (var f = 0; f < wide; f++) {
              to[o + f] += k[ki + f] * v4;
            }
          }
        }
      }
    }
    return out;
  }

  _Map _depth(_Map x, String name, int stride, bool same) {
    final k = _weight('$name/depthwise_kernel');
    final ch = x.c, edge = same ? 1 : 0; // 3 x 3; "same" is only used with stride 1
    final h = same ? x.h : (x.h - 3) ~/ stride + 1, w = same ? x.w : (x.w - 3) ~/ stride + 1;
    final out = _Map(h, w, ch);
    final from = x.d, to = out.d;
    for (var r = 0; r < h; r++) {
      for (var c = 0; c < w; c++) {
        final o = (r * w + c) * ch;
        for (var a = 0; a < 3; a++) {
          final y = r * stride + a - edge;
          if (y < 0 || y >= x.h) continue;
          for (var b = 0; b < 3; b++) {
            final z = c * stride + b - edge;
            if (z < 0 || z >= x.w) continue;
            final i = (y * x.w + z) * ch, ki = (a * 3 + b) * ch;
            for (var n = 0; n < ch; n++) {
              to[o + n] += from[i + n] * k[ki + n];
            }
          }
        }
      }
    }
    return out;
  }

  _Map _norm(_Map x, String name) {
    final gamma = _weight('$name/gamma'), beta = _weight('$name/beta');
    final mean = _weight('$name/moving_mean'), variance = _weight('$name/moving_variance');
    final mul = Float32List(x.c), add = Float32List(x.c);
    for (var n = 0; n < x.c; n++) {
      mul[n] = gamma[n] / math.sqrt(variance[n] + .001);
      add[n] = beta[n] - mean[n] * mul[n];
    }
    final d = x.d;
    for (var i = 0; i < d.length;) {
      for (var n = 0; n < x.c; n++, i++) {
        d[i] = d[i] * mul[n] + add[n];
      }
    }
    return x;
  }

  _Map _relu6(_Map x) {
    final d = x.d;
    for (var i = 0; i < d.length; i++) {
      final v = d[i];
      if (v < 0) {
        d[i] = 0;
      } else if (v > 6) {
        d[i] = 6;
      }
    }
    return x;
  }

  _Map _add(_Map a, _Map b) {
    final out = _Map(a.h, a.w, a.c);
    for (var i = 0; i < out.d.length; i++) {
      out.d[i] = a.d[i] + b.d[i];
    }
    return out;
  }

  /// One empty row under the picture and one empty column on its right.
  _Map _pad(_Map x) {
    final out = _Map(x.h + 1, x.w + 1, x.c);
    final row = x.w * x.c;
    for (var r = 0; r < x.h; r++) {
      out.d.setRange(r * out.w * x.c, r * out.w * x.c + row, x.d, r * row);
    }
    return out;
  }

  _Map _mean(_Map x) {
    final out = _Map(1, 1, x.c);
    for (var i = 0; i < x.d.length; i++) {
      out.d[i % x.c] += x.d[i];
    }
    for (var n = 0; n < x.c; n++) {
      out.d[n] /= x.h * x.w;
    }
    return out;
  }

  _Map _dense(_Map x, String name, String act) {
    final k = _weight('$name/kernel');
    final out = _Map(1, 1, _shape('$name/kernel')[1], _weight('$name/bias'));
    final d = out.d;
    for (var i = 0; i < x.d.length; i++) {
      for (var o = 0; o < d.length; o++) {
        d[o] += x.d[i] * k[i * d.length + o];
      }
    }
    if (act == 'softmax') {
      final top = d.reduce(math.max);
      var sum = 0.0;
      for (var o = 0; o < d.length; o++) {
        sum += d[o] = math.exp(d[o] - top);
      }
      for (var o = 0; o < d.length; o++) {
        d[o] /= sum;
      }
    } else {
      for (var o = 0; o < d.length; o++) {
        if (d[o] < 0) d[o] = 0;
      }
    }
    return out;
  }
}
