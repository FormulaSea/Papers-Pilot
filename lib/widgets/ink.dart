import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'icons.dart';

/// Drawing tools, matching the website's vector canvas.
enum InkTool { read, pen, highlighter, text, rect, ellipse, arrow, eraser }

const Map<InkTool, String> kToolIcons = {
  InkTool.pen: 'pen',
  InkTool.highlighter: 'highlighter',
  InkTool.text: 'text',
  InkTool.rect: 'rect',
  InkTool.ellipse: 'ellipse',
  InkTool.arrow: 'arrow',
  InkTool.eraser: 'eraser',
};

const Map<InkTool, String> kToolLabels = {
  InkTool.pen: 'Pen',
  InkTool.highlighter: 'Highlight',
  InkTool.text: 'Text',
  InkTool.rect: 'Box',
  InkTool.ellipse: 'Oval',
  InkTool.arrow: 'Arrow',
  InkTool.eraser: 'Erase',
};

const List<Color> kInkColors = [Color(0xFF141414), Color(0xFF2563EB), Color(0xFFC2410C), Color(0xFF15803D), Color(0xFFFDE047)];

String colorToHex(Color c) => '#${(c.value & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

Color hexToColor(String? s, [Color fallback = const Color(0xFF141414)]) {
  if (s == null) return fallback;
  var h = s.trim().replaceAll('#', '');
  if (h.length == 3) h = h.split('').map((c) => '$c$c').join();
  final v = int.tryParse(h, radix: 16);
  if (v == null || h.length != 6) return fallback;
  return Color(0xFF000000 | v);
}

/// Shared tool settings for a page set or scratchpad.
class InkTools extends ChangeNotifier {
  InkTool tool = InkTool.read;
  Color color = const Color(0xFF2563EB);
  bool stylusOnly = false;

  void setTool(InkTool t) {
    tool = t;
    notifyListeners();
  }

  void setColor(Color c) {
    color = c;
    notifyListeners();
  }

  void setStylusOnly(bool v) {
    stylusOnly = v;
    notifyListeners();
  }
}

/// One drawable surface's objects, in the website's JSON format (coordinates 0..1).
class InkDoc extends ChangeNotifier {
  List<Map<String, dynamic>> objects;
  final Set<String> deletedIds = {};
  String baseUpdatedAt;
  final List<List<Map<String, dynamic>>> _undo = [];
  final List<List<Map<String, dynamic>>> _redo = [];
  bool dirty = false;

  InkDoc({List<Map<String, dynamic>>? objects, this.baseUpdatedAt = ''}) : objects = objects ?? [];

  List<Map<String, dynamic>> _copy() => objects.map((o) => Map<String, dynamic>.from(o)).toList();

  void checkpoint() {
    _undo.add(_copy());
    if (_undo.length > 60) _undo.removeAt(0);
    _redo.clear();
  }

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(_copy());
    _markRemoved(objects, _undo.last);
    objects = _undo.removeLast();
    changed();
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(_copy());
    _markRemoved(objects, _redo.last);
    objects = _redo.removeLast();
    changed();
  }

  void _markRemoved(List<Map<String, dynamic>> before, List<Map<String, dynamic>> after) {
    final keep = after.map((o) => '${o['id']}').toSet();
    for (final o in before) {
      final id = '${o['id']}';
      if (!keep.contains(id)) deletedIds.add(id);
    }
  }

  void changed() {
    dirty = true;
    notifyListeners();
  }

  Map<String, dynamic> payload() => {
        'objects': objects,
        'base_updated_at': baseUpdatedAt,
        'deleted_ids': deletedIds.toList(),
      };
}

String _newId() => 'v_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}_${math.Random().nextInt(1 << 20).toRadixString(36)}';

/// Draws [doc] over its child and, when a tool is active, lets the student draw on it.
class InkLayer extends StatefulWidget {
  final InkDoc doc;
  final InkTools tools;
  final Widget? child;
  final double textScaleBase;
  const InkLayer({super.key, required this.doc, required this.tools, this.child, this.textScaleBase = 800});

  @override
  State<InkLayer> createState() => _InkLayerState();
}

class _InkLayerState extends State<InkLayer> {
  Map<String, dynamic>? _active;
  int? _pointer;
  bool _erased = false;

  bool _accepts(PointerDownEvent e) {
    if (widget.tools.tool == InkTool.read) return false;
    if (widget.tools.stylusOnly) return e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;
    return true;
  }

  Offset _norm(Offset local, Size size) =>
      Offset((local.dx / size.width).clamp(0.0, 1.0).toDouble(), (local.dy / size.height).clamp(0.0, 1.0).toDouble());

  Future<void> _addText(Offset n) async {
    final ctl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: PPColors.of(ctx).paper,
        title: const Text('Add text'),
        content: TextField(controller: ctl, autofocus: true, maxLines: 3, minLines: 1),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: const Text('Add')),
        ],
      ),
    );
    if (text == null || text.isEmpty) return;
    widget.doc.checkpoint();
    widget.doc.objects.add({
      'id': _newId(),
      'type': 'text',
      'color': colorToHex(widget.tools.color),
      'x': n.dx,
      'y': n.dy,
      'text': text,
      'fontSize': 16,
    });
    widget.doc.changed();
  }

  bool _eraseAt(Offset n, Size size) {
    final r = 14 / size.width;
    final before = widget.doc.objects.length;
    widget.doc.objects.removeWhere((o) {
      final hit = _hit(o, n, r);
      if (hit) widget.doc.deletedIds.add('${o['id']}');
      return hit;
    });
    return widget.doc.objects.length != before;
  }

  bool _hit(Map<String, dynamic> o, Offset p, double r) {
    final t = o['type'];
    if (t == 'pen' || t == 'highlighter') {
      final pts = (o['points'] as List?) ?? const [];
      for (final q in pts) {
        if (q is List && q.length >= 2) {
          final dx = (q[0] as num).toDouble() - p.dx, dy = (q[1] as num).toDouble() - p.dy;
          if (dx * dx + dy * dy < r * r * 2) return true;
        }
      }
      return false;
    }
    if (t == 'text') {
      final dx = (o['x'] as num? ?? 0).toDouble() - p.dx, dy = (o['y'] as num? ?? 0).toDouble() - p.dy;
      return dx.abs() < r * 6 && dy.abs() < r * 3;
    }
    final x1 = (o['x1'] as num? ?? 0).toDouble(), y1 = (o['y1'] as num? ?? 0).toDouble();
    final x2 = (o['x2'] as num? ?? 0).toDouble(), y2 = (o['y2'] as num? ?? 0).toDouble();
    final rect = Rect.fromPoints(Offset(x1, y1), Offset(x2, y2)).inflate(r);
    return rect.contains(p);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.doc, widget.tools]),
      builder: (context, _) {
        return LayoutBuilder(builder: (context, cons) {
          final size = Size(cons.maxWidth, cons.maxHeight.isFinite ? cons.maxHeight : cons.maxWidth * 1.414);
          final painter = CustomPaint(
            size: size,
            foregroundPainter: _InkPainter(widget.doc.objects, textScaleBase: widget.textScaleBase),
            child: widget.child ?? SizedBox(width: size.width, height: size.height),
          );
          if (widget.tools.tool == InkTool.read) return painter;
          // Claim drags on the canvas so the page doesn't scroll while drawing
          // (with "stylus only", fingers still scroll and only the pen draws).
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            supportedDevices: widget.tools.stylusOnly ? {PointerDeviceKind.stylus, PointerDeviceKind.invertedStylus} : null,
            onPanStart: (_) {},
            onPanUpdate: (_) {},
            onPanEnd: (_) {},
            child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) {
              if (!_accepts(e) || _pointer != null) return;
              final n = _norm(e.localPosition, size);
              final tool = widget.tools.tool;
              if (tool == InkTool.text) {
                _addText(n);
                return;
              }
              _pointer = e.pointer;
              widget.doc.checkpoint();
              if (tool == InkTool.eraser) {
                _erased = _eraseAt(n, size);
                _active = {'type': '__eraser__'};
                if (_erased) widget.doc.changed();
                return;
              }
              final col = colorToHex(widget.tools.color);
              if (tool == InkTool.pen || tool == InkTool.highlighter) {
                final hl = tool == InkTool.highlighter;
                final pressure = (e.kind == PointerDeviceKind.stylus && e.pressure > 0) ? (0.7 + e.pressure * 0.7) : 1.0;
                _active = {
                  'id': _newId(),
                  'type': hl ? 'highlighter' : 'pen',
                  'color': hl ? (widget.tools.color == kInkColors.first ? '#fde047' : col) : col,
                  'width': double.parse(((hl ? 0.018 : 0.0038) * pressure).toStringAsFixed(4)),
                  'opacity': hl ? 0.32 : 1.0,
                  'points': [
                    [n.dx, n.dy],
                    [n.dx, n.dy]
                  ],
                };
              } else {
                _active = {
                  'id': _newId(),
                  'type': tool == InkTool.rect ? 'rect' : tool == InkTool.ellipse ? 'ellipse' : 'arrow',
                  'color': col,
                  'width': 0.0038,
                  'opacity': 1.0,
                  'x1': n.dx,
                  'y1': n.dy,
                  'x2': n.dx,
                  'y2': n.dy,
                };
              }
              widget.doc.objects.add(_active!);
              widget.doc.changed();
            },
            onPointerMove: (e) {
              if (e.pointer != _pointer || _active == null) return;
              final n = _norm(e.localPosition, size);
              final a = _active!;
              if (a['type'] == '__eraser__') {
                if (_eraseAt(n, size)) {
                  _erased = true;
                  widget.doc.changed();
                }
                return;
              }
              if (a['type'] == 'pen' || a['type'] == 'highlighter') {
                final pts = a['points'] as List;
                final last = pts.last as List;
                final dx = n.dx - (last[0] as num), dy = n.dy - (last[1] as num);
                if (math.sqrt(dx * dx + dy * dy) >= 0.0025) {
                  pts.add([n.dx, n.dy]);
                  widget.doc.changed();
                }
              } else {
                a['x2'] = n.dx;
                a['y2'] = n.dy;
                widget.doc.changed();
              }
            },
            onPointerUp: (e) => _finish(e.pointer),
            onPointerCancel: (e) => _finish(e.pointer),
            child: painter,
          ),
          );
        });
      },
    );
  }

  void _finish(int pointer) {
    if (pointer != _pointer) return;
    _pointer = null;
    final a = _active;
    _active = null;
    if (a != null && a['type'] == '__eraser__') {
      if (_erased) widget.doc.changed();
      _erased = false;
      return;
    }
    widget.doc.changed();
  }
}

class _InkPainter extends CustomPainter {
  final List<Map<String, dynamic>> objects;
  final double textScaleBase;
  _InkPainter(this.objects, {this.textScaleBase = 800});

  double _d(dynamic v, [double d = 0]) => v is num ? v.toDouble() : (double.tryParse('$v') ?? d);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    for (final o in objects) {
      final type = o['type'];
      if (type == null) continue;
      final color = hexToColor(o['color'] as String?);
      final opacity = _d(o["opacity"], 1).clamp(0.0, 1.0).toDouble();
      // The site stores width as a fraction of the page (×1000 in a 1000-unit viewBox); old data uses pixels.
      final rawW = _d(o['width'], 0.004);
      final sw = math.max(1.2, (rawW < 1 ? rawW * 1000 : rawW) * w / 1000);
      final paint = Paint()
        ..color = color.withOpacity(opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = sw
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      if (type == 'highlighter') paint.blendMode = BlendMode.multiply;
      if (type == 'pen' || type == 'highlighter') {
        final pts = (o['points'] as List?) ?? const [];
        if (pts.length < 2) continue;
        final path = Path();
        for (var i = 0; i < pts.length; i++) {
          final p = pts[i];
          if (p is! List || p.length < 2) continue;
          final x = _d(p[0]) * w, y = _d(p[1]) * h;
          if (i == 0) {
            path.moveTo(x, y);
          } else {
            path.lineTo(x, y);
          }
        }
        canvas.drawPath(path, paint);
      } else if (type == 'rect') {
        final r = Rect.fromPoints(Offset(_d(o['x1']) * w, _d(o['y1']) * h), Offset(_d(o['x2']) * w, _d(o['y2']) * h));
        canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(4)), paint);
      } else if (type == 'ellipse') {
        final r = Rect.fromPoints(Offset(_d(o['x1']) * w, _d(o['y1']) * h), Offset(_d(o['x2']) * w, _d(o['y2']) * h));
        canvas.drawOval(r, paint);
      } else if (type == 'arrow' || type == 'line') {
        final a = Offset(_d(o['x1']) * w, _d(o['y1']) * h), b = Offset(_d(o['x2']) * w, _d(o['y2']) * h);
        canvas.drawLine(a, b, paint);
        if (type == 'arrow' && (b - a).distance > 2) {
          final ang = math.atan2(b.dy - a.dy, b.dx - a.dx);
          final head = math.max(12.0 * w / 1000, sw * 3.2);
          final p1 = Offset(b.dx - head * math.cos(ang - 0.45), b.dy - head * math.sin(ang - 0.45));
          final p2 = Offset(b.dx - head * math.cos(ang + 0.45), b.dy - head * math.sin(ang + 0.45));
          canvas.drawPath(Path()
            ..moveTo(p1.dx, p1.dy)
            ..lineTo(b.dx, b.dy)
            ..lineTo(p2.dx, p2.dy), paint);
        }
      } else if (type == 'text') {
        final fs = _d(o['fontSize'], 16) * (w / textScaleBase);
        final tp = TextPainter(
          text: TextSpan(text: '${o['text'] ?? ''}', style: TextStyle(color: color, fontSize: fs, fontWeight: FontWeight.w500)),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: math.max(40, w - _d(o['x']) * w - 4));
        tp.paint(canvas, Offset(_d(o['x']) * w, _d(o['y']) * h - fs));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _InkPainter old) => true;
}

/// The floating dark annotation toolbar: tools on top; colours, undo/redo,
/// stylus-only and Done underneath. Dark in every theme, like the website.
class InkToolbar extends StatelessWidget {
  final InkTools tools;
  final InkDoc? doc;
  final VoidCallback onDone;
  final String? saveLabel;
  const InkToolbar({super.key, required this.tools, required this.doc, required this.onDone, this.saveLabel});

  static const _bg = Color(0xFF1D1C1A);
  static const _fg = Color(0xFFF1EEE8);
  static const _dim = Color(0xFFA19C92);
  static const _on = Color(0xFF3B3934);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([tools, if (doc != null) doc!]),
      builder: (context, _) {
        Widget toolBtn(InkTool t) {
          final on = tools.tool == t;
          return Semantics(
            button: true,
            selected: on,
            label: kToolLabels[t],
            excludeSemantics: true,
            child: Material(
              color: on ? _on : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => tools.setTool(t),
                child: SizedBox(width: 42, height: 42, child: Center(child: PPIcon(kToolIcons[t]!, size: 20, color: _fg))),
              ),
            ),
          );
        }

        Widget iconBtn(String icon, String label, VoidCallback? onTap, {bool on = false}) => Semantics(
              button: true,
              label: label,
              selected: on,
              excludeSemantics: true,
              child: Material(
                color: on ? _on : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: onTap,
                  child: SizedBox(width: 40, height: 38, child: Center(child: PPIcon(icon, size: 18, color: onTap == null ? _dim.withOpacity(0.5) : (on ? _fg : _fg)))),
                ),
              ),
            );

        return Material(
          color: _bg,
          elevation: 12,
          shadowColor: Colors.black54,
          borderRadius: BorderRadius.circular(22),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(mainAxisSize: MainAxisSize.min, children: [for (final t in kToolIcons.keys) toolBtn(t)]),
              ),
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  for (final col in kInkColors)
                    Semantics(
                      button: true,
                      selected: tools.color == col,
                      label: 'Ink colour',
                      excludeSemantics: true,
                      child: GestureDetector(
                        onTap: () => tools.setColor(col),
                        child: Container(
                          width: 30,
                          height: 38,
                          alignment: Alignment.center,
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: col,
                              shape: BoxShape.circle,
                              border: Border.all(color: tools.color == col ? _fg : const Color(0xFF5A574F), width: tools.color == col ? 2.5 : 1.5),
                            ),
                          ),
                        ),
                      ),
                    ),
                  Container(width: 1, height: 24, margin: const EdgeInsets.symmetric(horizontal: 6), color: _on),
                  iconBtn('undo', 'Undo', doc != null && doc!.canUndo ? doc!.undo : null),
                  iconBtn('redo', 'Redo', doc != null && doc!.canRedo ? doc!.redo : null),
                  iconBtn('palm', tools.stylusOnly ? 'Stylus only (finger scrolls)' : 'Finger draws', () => tools.setStylusOnly(!tools.stylusOnly),
                      on: tools.stylusOnly),
                  if (saveLabel != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(saveLabel!, style: PPType.body(context, size: 11.5, color: _dim)),
                    ),
                  const SizedBox(width: 6),
                  Material(
                    color: _fg,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: onDone,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                        child: Text('Done', style: PPType.body(context, size: 14, weight: FontWeight.w600, color: const Color(0xFF141414), height: 1)),
                      ),
                    ),
                  ),
                ]),
              ),
            ]),
          ),
        );
      },
    );
  }
}
