import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'icons.dart';

/// Drawing tools, matching the website's GoodNotes-style vector canvas.
enum InkTool { read, select, pen, highlighter, text, rect, ellipse, arrow, line, eraser }

bool isShapeTool(InkTool t) =>
    t == InkTool.rect || t == InkTool.ellipse || t == InkTool.arrow || t == InkTool.line;

const Map<InkTool, String> kToolIcons = {
  InkTool.select: 'select',
  InkTool.pen: 'pen',
  InkTool.highlighter: 'highlighter',
  InkTool.text: 'text',
  InkTool.rect: 'rect',
  InkTool.ellipse: 'ellipse',
  InkTool.arrow: 'arrow',
  InkTool.line: 'line',
  InkTool.eraser: 'eraser',
};

const Map<InkTool, String> kToolLabels = {
  InkTool.select: 'Select',
  InkTool.pen: 'Pen',
  InkTool.highlighter: 'Highlight',
  InkTool.text: 'Text',
  InkTool.rect: 'Box',
  InkTool.ellipse: 'Oval',
  InkTool.arrow: 'Arrow',
  InkTool.line: 'Line',
  InkTool.eraser: 'Erase',
};

/// Unified 6-colour palette matching PaperPilot web.
const List<Color> kInkColors = [
  Color(0xFF141414), // Ink Black
  Color(0xFF2563EB), // Cobalt Blue
  Color(0xFFDC2626), // Crimson Red
  Color(0xFF15803D), // Forest Green
  Color(0xFFD97706), // Warm Amber
  Color(0xFF7C3AED), // Violet
];

String colorToHex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

Color hexToColor(String? s, [Color fallback = const Color(0xFF141414)]) {
  if (s == null) return fallback;
  var h = s.trim().replaceAll('#', '');
  if (h.length == 3) h = h.split('').map((c) => '$c$c').join();
  final v = int.tryParse(h, radix: 16);
  if (v == null || h.length != 6) return fallback;
  return Color(0xFF000000 | v);
}

bool _isVeryDarkInk(Color c) {
  final luma = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b;
  return luma < 0.22;
}

/// Shared tool settings for a page set or question scratchpad.
class InkTools extends ChangeNotifier {
  static const _kPenWidthPref = 'pp_pen_width';

  InkTool tool = InkTool.read;
  InkTool lastShape = InkTool.rect;
  Color color = const Color(0xFF2563EB);
  bool stylusOnly = false;

  /// Pen width in 1000-unit viewBox scale (matching web `1.0..16.0`, default `4.2`).
  double penWidth = 4.2;

  /// Optional docked sub-panel open in `InkToolbar` ('pen' | 'shapes' | null).
  String? openSubpanel;

  InkTools() {
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    try {
      final p = await SharedPreferences.getInstance();
      final saved = p.getDouble(_kPenWidthPref);
      if (saved != null && saved >= 1.0 && saved <= 20.0 && saved != penWidth) {
        penWidth = saved;
        notifyListeners();
      }
    } catch (_) {}
  }

  void setTool(InkTool t, {bool closeSubpanel = true}) {
    if (isShapeTool(t)) lastShape = t;
    if (tool == t && (!closeSubpanel || openSubpanel == null)) return;
    tool = t;
    if (closeSubpanel) openSubpanel = null;
    notifyListeners();
  }

  void toggleSubpanel(String panel) {
    openSubpanel = openSubpanel == panel ? null : panel;
    notifyListeners();
  }

  void closeSubpanel() {
    if (openSubpanel == null) return;
    openSubpanel = null;
    notifyListeners();
  }

  void openShapes() {
    tool = lastShape;
    openSubpanel = 'shapes';
    notifyListeners();
  }

  void setColor(Color c) {
    if (color == c) return;
    color = c;
    notifyListeners();
  }

  void setPenWidth(double w) {
    final clamped = double.parse(w.clamp(1.0, 20.0).toStringAsFixed(1));
    if (penWidth == clamped) return;
    penWidth = clamped;
    notifyListeners();
    SharedPreferences.getInstance().then((p) => p.setDouble(_kPenWidthPref, clamped));
  }

  void setStylusOnly(bool v) {
    if (stylusOnly == v) return;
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
  int version = 0;
  String? selectedId;

  InkDoc({List<Map<String, dynamic>>? objects, this.baseUpdatedAt = ''}) : objects = objects ?? [];

  List<Map<String, dynamic>> _copy() => objects.map((o) {
        final m = Map<String, dynamic>.from(o);
        if (m['points'] is List) {
          m['points'] = (m['points'] as List).map((pt) => pt is List ? List.from(pt) : pt).toList();
        }
        return m;
      }).toList();

  void checkpoint() {
    _undo.add(_copy());
    if (_undo.length > 60) _undo.removeAt(0);
    _redo.clear();
  }

  /// Drops the latest checkpoint and reverts to it (used when a 2-finger gesture cancels a false tap).
  void revertLastCheckpoint() {
    if (_undo.isEmpty) return;
    objects = _undo.removeLast();
    version++;
    notifyListeners();
  }

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(_copy());
    _markRemoved(objects, _undo.last);
    objects = _undo.removeLast();
    selectedId = null;
    changed();
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(_copy());
    _markRemoved(objects, _redo.last);
    objects = _redo.removeLast();
    selectedId = null;
    changed();
  }

  void select(String? id) {
    if (selectedId == id) return;
    selectedId = id;
    notifyListeners();
  }

  Map<String, dynamic>? get selectedObject {
    if (selectedId == null) return null;
    for (final o in objects) {
      if ('${o['id']}' == selectedId) return o;
    }
    return null;
  }

  void deleteSelected() {
    if (selectedId == null) return;
    checkpoint();
    deletedIds.add(selectedId!);
    objects.removeWhere((o) => '${o['id']}' == selectedId);
    selectedId = null;
    changed();
  }

  void clearSurface(String? surface) {
    final matching = objects.where((o) => surface == null || (o['surface'] ?? 'sp') == surface).toList();
    if (matching.isEmpty) return;
    checkpoint();
    for (final o in matching) {
      deletedIds.add('${o['id']}');
    }
    objects.removeWhere((o) => surface == null || (o['surface'] ?? 'sp') == surface);
    selectedId = null;
    changed();
  }

  void replaceFromCloud(List<Map<String, dynamic>> next, String updatedAt) {
    objects = next.map((e) => Map<String, dynamic>.from(e)).toList();
    baseUpdatedAt = updatedAt;
    deletedIds.clear();
    dirty = false;
    selectedId = null;
    version++;
    notifyListeners();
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
    version++;
    notifyListeners();
  }

  /// Repaints live stroke without marking dirty for server sync yet until pointer lifts.
  void liveTick() {
    version++;
    notifyListeners();
  }

  Map<String, dynamic> payload() => {
        'objects': objects,
        'base_updated_at': baseUpdatedAt,
        'deleted_ids': deletedIds.toList(),
      };
}

String _newId() =>
    'v_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}_${math.Random().nextInt(1 << 20).toRadixString(36)}';

double _numD(dynamic v, [double d = 0]) => v is num ? v.toDouble() : (double.tryParse('$v') ?? d);

Rect _objectBounds(Map<String, dynamic> o, double w, double h, double textScaleBase) {
  final t = o['type'];
  if (t == 'pen' || t == 'highlighter') {
    final pts = (o['points'] as List?) ?? const [];
    if (pts.isEmpty) return Rect.zero;
    var minX = double.infinity, minY = double.infinity, maxX = -double.infinity, maxY = -double.infinity;
    for (final q in pts) {
      if (q is List && q.length >= 2) {
        final px = _numD(q[0]) * w;
        final py = _numD(q[1]) * h;
        if (px < minX) minX = px;
        if (py < minY) minY = py;
        if (px > maxX) maxX = px;
        if (py > maxY) maxY = py;
      }
    }
    if (!minX.isFinite) return Rect.zero;
    return Rect.fromLTRB(minX, minY, maxX, maxY).inflate(8);
  }
  if (t == 'text') {
    final fs = _numD(o['fontSize'], 16) * (w / textScaleBase);
    final x = _numD(o['x']) * w;
    final y = _numD(o['y']) * h - fs;
    final txt = '${o['text'] ?? ''}';
    final estW = math.max(36.0, math.min(w - x, txt.length * fs * 0.58 + 16));
    final lines = '\n'.allMatches(txt).length + 1;
    final estH = math.max(fs * 1.4, lines * fs * 1.35);
    return Rect.fromLTWH(x - 4, y - 4, estW + 8, estH + 8);
  }
  final x1 = _numD(o['x1']) * w, y1 = _numD(o['y1']) * h;
  final x2 = _numD(o['x2']) * w, y2 = _numD(o['y2']) * h;
  return Rect.fromPoints(Offset(x1, y1), Offset(x2, y2)).inflate(8);
}

/// Draws [doc] over its child and, when a tool is active, lets the student draw or select on it.
/// Multi-touch gestures (>1 finger) cleanly abort accidental strokes so tablet scrolling never bursts ink.
class InkLayer extends StatefulWidget {
  final InkDoc doc;
  final InkTools tools;
  final Widget? child;
  final double textScaleBase;

  /// Optional surface tag ('q' for direct question overlay, 'sp' for scratchpad, null for PDF page).
  final String? surface;

  /// When true (Night comfort mode), very dark inks invert to light ink and highlighters use screen blend.
  final bool nightInvert;

  const InkLayer({
    super.key,
    required this.doc,
    required this.tools,
    this.child,
    this.textScaleBase = 800,
    this.surface,
    this.nightInvert = false,
  });

  @override
  State<InkLayer> createState() => _InkLayerState();
}

class _InkLayerState extends State<InkLayer> {
  Map<String, dynamic>? _active;
  int? _pointer;
  bool _erased = false;

  // Multi-touch scroll protection (zero accidental ink bursts on tablets/phones).
  final Set<int> _downPointers = {};
  DateTime? _strokeStartedAt;
  DateTime? _multiTouchCooldownUntil;

  // Select / drag / resize state.
  String? _dragMode; // 'move' | 'resize'
  Offset? _lastNorm;
  Rect? _startBoundsNorm;
  Map<String, dynamic>? _dragTarget;

  bool _belongsToSurface(Map<String, dynamic> o) {
    if (widget.surface == null) return true;
    final s = o['surface'] as String?;
    return (s == null || s.isEmpty) ? widget.surface == 'sp' : s == widget.surface;
  }

  List<Map<String, dynamic>> get _visibleObjects {
    if (widget.surface == null) return widget.doc.objects;
    return widget.doc.objects.where(_belongsToSurface).toList(growable: false);
  }

  bool _accepts(PointerDownEvent e) {
    if (widget.tools.tool == InkTool.read) return false;
    if (widget.tools.stylusOnly) {
      return e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;
    }
    return true;
  }

  Offset _norm(Offset local, Size size) => Offset(
        (local.dx / math.max(1.0, size.width)).clamp(0.0, 1.0).toDouble(),
        (local.dy / math.max(1.0, size.height)).clamp(0.0, 1.0).toDouble(),
      );

  Future<void> _addText(Offset n) async {
    final ctl = TextEditingController();
    String? text;
    try {
      text = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: PPColors.of(ctx).paper,
          title: const Text('Add text'),
          content: TextField(
            controller: ctl,
            autofocus: true,
            maxLines: 4,
            minLines: 1,
            decoration: ppInput(ctx, hint: 'Type note…'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: const Text('Add')),
          ],
        ),
      );
    } finally {
      ctl.dispose();
    }
    if (!mounted || text == null || text.isEmpty) return;
    widget.doc.checkpoint();
    final obj = <String, dynamic>{
      'id': _newId(),
      'type': 'text',
      'color': colorToHex(widget.tools.color),
      'x': n.dx,
      'y': n.dy,
      'text': text,
      'fontSize': 16,
    };
    if (widget.surface != null) obj['surface'] = widget.surface;
    widget.doc.objects.add(obj);
    widget.doc.changed();
  }

  bool _eraseAt(Offset n, Size size) {
    final r = 16 / math.max(1.0, size.width);
    final before = widget.doc.objects.length;
    widget.doc.objects.removeWhere((o) {
      if (!_belongsToSurface(o)) return false;
      final hit = _hit(o, n, r);
      if (hit) {
        final id = '${o['id']}';
        widget.doc.deletedIds.add(id);
        if (widget.doc.selectedId == id) widget.doc.selectedId = null;
      }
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
          final dx = _numD(q[0]) - p.dx, dy = _numD(q[1]) - p.dy;
          if (dx * dx + dy * dy < r * r * 2.2) return true;
        }
      }
      return false;
    }
    if (t == 'text') {
      final dx = _numD(o['x']) - p.dx, dy = _numD(o['y']) - p.dy;
      return dx.abs() < r * 7 && dy.abs() < r * 4;
    }
    final x1 = _numD(o['x1']), y1 = _numD(o['y1']);
    final x2 = _numD(o['x2']), y2 = _numD(o['y2']);
    final rect = Rect.fromPoints(Offset(x1, y1), Offset(x2, y2)).inflate(r * 1.3);
    return rect.contains(p);
  }

  Map<String, dynamic>? _hitTopObject(Offset local, Size size) {
    final n = _norm(local, size);
    final r = 16 / math.max(1.0, size.width);
    final vis = _visibleObjects;
    for (var i = vis.length - 1; i >= 0; i--) {
      final o = vis[i];
      if (_hit(o, n, r) || _objectBounds(o, size.width, size.height, widget.textScaleBase).contains(local)) {
        return o;
      }
    }
    return null;
  }

  void _translateObject(Map<String, dynamic> o, Offset dNorm) {
    final t = o['type'];
    if (t == 'pen' || t == 'highlighter') {
      final pts = (o['points'] as List?) ?? const [];
      for (final p in pts) {
        if (p is List && p.length >= 2) {
          p[0] = (_numD(p[0]) + dNorm.dx).clamp(0.0, 1.0);
          p[1] = (_numD(p[1]) + dNorm.dy).clamp(0.0, 1.0);
        }
      }
    } else if (t == 'text') {
      o['x'] = (_numD(o['x']) + dNorm.dx).clamp(0.0, 0.98);
      o['y'] = (_numD(o['y']) + dNorm.dy).clamp(0.02, 1.0);
    } else {
      o['x1'] = (_numD(o['x1']) + dNorm.dx).clamp(0.0, 1.0);
      o['y1'] = (_numD(o['y1']) + dNorm.dy).clamp(0.0, 1.0);
      o['x2'] = (_numD(o['x2']) + dNorm.dx).clamp(0.0, 1.0);
      o['y2'] = (_numD(o['y2']) + dNorm.dy).clamp(0.0, 1.0);
    }
  }

  void _rescaleObject(Map<String, dynamic> o, Offset curNorm) {
    final base = _startBoundsNorm;
    if (base == null || base.width < 0.004 || base.height < 0.004) return;
    final t = o['type'];
    if (t == 'text') {
      final scaleX = ((curNorm.dx - base.left) / base.width).clamp(0.4, 3.5);
      final scaleY = ((curNorm.dy - base.top) / base.height).clamp(0.4, 3.5);
      final scale = (scaleX + scaleY) * 0.5;
      final baseFs = _numD(o['_baseFs'], _numD(o['fontSize'], 16));
      o['fontSize'] = double.parse((baseFs * scale).clamp(8.0, 64.0).toStringAsFixed(1));
      return;
    }
    if (t == 'pen' || t == 'highlighter') {
      final basePts = o['_basePts'] as List?;
      if (basePts == null) return;
      final sx = ((curNorm.dx - base.left) / base.width).clamp(0.2, 4.0);
      final sy = ((curNorm.dy - base.top) / base.height).clamp(0.2, 4.0);
      final pts = o['points'] as List;
      for (var i = 0; i < pts.length && i < basePts.length; i++) {
        final bp = basePts[i] as List;
        pts[i] = [
          (base.left + (_numD(bp[0]) - base.left) * sx).clamp(0.0, 1.0),
          (base.top + (_numD(bp[1]) - base.top) * sy).clamp(0.0, 1.0),
        ];
      }
      return;
    }
    o['x2'] = curNorm.dx.clamp(0.0, 1.0);
    o['y2'] = curNorm.dy.clamp(0.0, 1.0);
  }

  void _abortActiveForMultiTouch() {
    if (_pointer == null) return;
    final started = _strokeStartedAt;
    _pointer = null;
    _active = null;
    _dragMode = null;
    _dragTarget = null;
    _erased = false;
    // Retroactively undo any stroke started within the last 280ms so two-finger scroll leaves 0 stray ink.
    if (started != null && DateTime.now().difference(started).inMilliseconds < 280) {
      widget.doc.revertLastCheckpoint();
    }
    _strokeStartedAt = null;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.doc, widget.tools]),
      builder: (context, _) {
        return LayoutBuilder(builder: (context, cons) {
          final size = Size(cons.maxWidth, cons.maxHeight.isFinite ? cons.maxHeight : cons.maxWidth * 1.414);
          final vis = _visibleObjects;
          final painter = RepaintBoundary(
            child: CustomPaint(
              size: size,
              foregroundPainter: _InkPainter(
                vis,
                version: widget.doc.version,
                selectedId: widget.tools.tool == InkTool.select ? widget.doc.selectedId : null,
                textScaleBase: widget.textScaleBase,
                nightInvert: widget.nightInvert,
              ),
              child: widget.child ?? SizedBox(width: size.width, height: size.height),
            ),
          );
          if (widget.tools.tool == InkTool.read) return painter;

          return Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (e) {
              _downPointers.add(e.pointer);
              // Two+ fingers down -> abort accidental ink and let Scrollable/Zoom take over.
              if (_downPointers.length > 1 && e.kind == PointerDeviceKind.touch) {
                _abortActiveForMultiTouch();
                _multiTouchCooldownUntil = DateTime.now().add(const Duration(milliseconds: 160));
                return;
              }
              if (!_accepts(e) || _pointer != null) return;
              if (e.kind == PointerDeviceKind.touch &&
                  _multiTouchCooldownUntil != null &&
                  DateTime.now().isBefore(_multiTouchCooldownUntil!)) {
                return;
              }

              widget.tools.closeSubpanel();
              final n = _norm(e.localPosition, size);
              final tool = widget.tools.tool;

              if (tool == InkTool.select) {
                // Check if user tapped the bottom-right resize handle of currently selected object.
                final sel = widget.doc.selectedObject;
                if (sel != null && _belongsToSurface(sel)) {
                  final b = _objectBounds(sel, size.width, size.height, widget.textScaleBase);
                  final handle = b.bottomRight;
                  if ((e.localPosition - handle).distance <= 22) {
                    _pointer = e.pointer;
                    _dragMode = 'resize';
                    _dragTarget = sel;
                    _lastNorm = n;
                    _startBoundsNorm = Rect.fromLTRB(
                      b.left / size.width,
                      b.top / size.height,
                      b.right / size.width,
                      b.bottom / size.height,
                    );
                    widget.doc.checkpoint();
                    if (sel['type'] == 'text') sel['_baseFs'] = _numD(sel['fontSize'], 16);
                    if (sel['type'] == 'pen' || sel['type'] == 'highlighter') {
                      sel['_basePts'] =
                          ((sel['points'] as List?) ?? const []).map((pt) => List.from(pt as List)).toList();
                    }
                    return;
                  }
                }
                final hit = _hitTopObject(e.localPosition, size);
                if (hit == null) {
                  widget.doc.select(null);
                  return;
                }
                widget.doc.select('${hit['id']}');
                _pointer = e.pointer;
                _dragMode = 'move';
                _dragTarget = hit;
                _lastNorm = n;
                widget.doc.checkpoint();
                return;
              }

              if (widget.doc.selectedId != null) widget.doc.select(null);

              if (tool == InkTool.text) {
                _addText(n);
                return;
              }

              _pointer = e.pointer;
              _strokeStartedAt = DateTime.now();
              widget.doc.checkpoint();

              if (tool == InkTool.eraser) {
                _erased = _eraseAt(n, size);
                _active = {'type': '__eraser__'};
                if (_erased) widget.doc.liveTick();
                return;
              }

              final col = colorToHex(widget.tools.color);
              final baseW = widget.tools.penWidth / 1000.0;
              if (tool == InkTool.pen || tool == InkTool.highlighter) {
                final hl = tool == InkTool.highlighter;
                final pressure =
                    (e.kind == PointerDeviceKind.stylus && e.pressure > 0) ? (0.7 + e.pressure * 0.65) : 1.0;
                final strokeW = hl ? math.max(0.016, baseW * 3.8) : (baseW * pressure);
                _active = {
                  'id': _newId(),
                  'type': hl ? 'highlighter' : 'pen',
                  'color': hl ? (widget.tools.color == kInkColors.first ? '#fde047' : col) : col,
                  'width': double.parse(strokeW.toStringAsFixed(4)),
                  'opacity': hl ? 0.34 : 1.0,
                  'points': [
                    [n.dx, n.dy],
                    [n.dx, n.dy],
                  ],
                  if (widget.surface != null) 'surface': widget.surface,
                };
              } else {
                final typeStr = switch (tool) {
                  InkTool.rect => 'rect',
                  InkTool.ellipse => 'ellipse',
                  InkTool.line => 'line',
                  _ => 'arrow',
                };
                _active = {
                  'id': _newId(),
                  'type': typeStr,
                  'color': col,
                  'width': double.parse(math.max(0.0024, baseW).toStringAsFixed(4)),
                  'opacity': 1.0,
                  'x1': n.dx,
                  'y1': n.dy,
                  'x2': n.dx,
                  'y2': n.dy,
                  if (widget.surface != null) 'surface': widget.surface,
                };
              }
              widget.doc.objects.add(_active!);
              widget.doc.liveTick();
            },
            onPointerMove: (e) {
              if (_downPointers.length > 1 && e.kind == PointerDeviceKind.touch) {
                _abortActiveForMultiTouch();
                return;
              }
              if (e.pointer != _pointer) return;
              final n = _norm(e.localPosition, size);

              if (_dragMode != null && _dragTarget != null) {
                if (_dragMode == 'move' && _lastNorm != null) {
                  _translateObject(_dragTarget!, n - _lastNorm!);
                  _lastNorm = n;
                  widget.doc.liveTick();
                } else if (_dragMode == 'resize') {
                  _rescaleObject(_dragTarget!, n);
                  widget.doc.liveTick();
                }
                return;
              }

              final a = _active;
              if (a == null) return;
              if (a['type'] == '__eraser__') {
                if (_eraseAt(n, size)) {
                  _erased = true;
                  widget.doc.liveTick();
                }
                return;
              }
              if (a['type'] == 'pen' || a['type'] == 'highlighter') {
                final pts = a['points'] as List;
                final last = pts.last as List;
                final dx = n.dx - _numD(last[0]), dy = n.dy - _numD(last[1]);
                if (dx * dx + dy * dy >= 0.0000045) {
                  pts.add([n.dx, n.dy]);
                  widget.doc.liveTick();
                }
              } else {
                a['x2'] = n.dx;
                a['y2'] = n.dy;
                widget.doc.liveTick();
              }
            },
            onPointerUp: (e) {
              _downPointers.remove(e.pointer);
              if (_downPointers.isEmpty && _multiTouchCooldownUntil != null) {
                _multiTouchCooldownUntil = DateTime.now().add(const Duration(milliseconds: 120));
              }
              _finish(e.pointer);
            },
            onPointerCancel: (e) {
              _downPointers.remove(e.pointer);
              _finish(e.pointer);
            },
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              supportedDevices: widget.tools.stylusOnly
                  ? {PointerDeviceKind.stylus, PointerDeviceKind.invertedStylus}
                  : null,
              // Only absorb single-finger pan when drawing/selecting; multi-touch still scrolls parent!
              onPanStart: _downPointers.length > 1 ? null : (_) {},
              onPanUpdate: _downPointers.length > 1 ? null : (_) {},
              onPanEnd: _downPointers.length > 1 ? null : (_) {},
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
    _strokeStartedAt = null;
    if (_dragMode != null && _dragTarget != null) {
      _dragTarget!.remove('_baseFs');
      _dragTarget!.remove('_basePts');
      _dragMode = null;
      _dragTarget = null;
      _startBoundsNorm = null;
      _lastNorm = null;
      widget.doc.changed();
      return;
    }
    final a = _active;
    _active = null;
    if (a != null && a['type'] == '__eraser__') {
      if (_erased) widget.doc.changed();
      _erased = false;
      return;
    }
    if (a != null) widget.doc.changed();
  }
}

class _InkPainter extends CustomPainter {
  final List<Map<String, dynamic>> objects;
  final int version;
  final String? selectedId;
  final double textScaleBase;
  final bool nightInvert;

  _InkPainter(
    this.objects, {
    required this.version,
    required this.selectedId,
    this.textScaleBase = 800,
    this.nightInvert = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (final o in objects) {
      final type = o['type'];
      if (type == null) continue;
      var color = hexToColor(o['color'] as String?);
      if (nightInvert && _isVeryDarkInk(color) && type != 'highlighter') {
        color = const Color(0xFFF1EEE8);
      }
      final opacity = _numD(o['opacity'], 1).clamp(0.0, 1.0).toDouble();
      final rawW = _numD(o['width'], 0.004);
      final sw = math.max(1.1, (rawW < 1 ? rawW * 1000 : rawW) * w / 1000);

      paint
        ..color = color.withValues(alpha: opacity)
        ..strokeWidth = sw
        ..blendMode = type == 'highlighter'
            ? (nightInvert ? BlendMode.screen : BlendMode.multiply)
            : BlendMode.srcOver;

      if (type == 'pen' || type == 'highlighter') {
        final pts = (o['points'] as List?) ?? const [];
        if (pts.length < 2) continue;
        final path = Path();
        final p0 = pts[0] as List;
        var prevX = _numD(p0[0]) * w;
        var prevY = _numD(p0[1]) * h;
        path.moveTo(prevX, prevY);
        for (var i = 1; i < pts.length; i++) {
          final p = pts[i];
          if (p is! List || p.length < 2) continue;
          final x = _numD(p[0]) * w, y = _numD(p[1]) * h;
          if (i == pts.length - 1) {
            path.lineTo(x, y);
          } else {
            final midX = (prevX + x) * 0.5;
            final midY = (prevY + y) * 0.5;
            path.quadraticBezierTo(prevX, prevY, midX, midY);
          }
          prevX = x;
          prevY = y;
        }
        canvas.drawPath(path, paint);
      } else if (type == 'rect') {
        final r = Rect.fromPoints(
          Offset(_numD(o['x1']) * w, _numD(o['y1']) * h),
          Offset(_numD(o['x2']) * w, _numD(o['y2']) * h),
        );
        canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(4)), paint);
      } else if (type == 'ellipse') {
        final r = Rect.fromPoints(
          Offset(_numD(o['x1']) * w, _numD(o['y1']) * h),
          Offset(_numD(o['x2']) * w, _numD(o['y2']) * h),
        );
        canvas.drawOval(r, paint);
      } else if (type == 'arrow' || type == 'line') {
        final a = Offset(_numD(o['x1']) * w, _numD(o['y1']) * h);
        final b = Offset(_numD(o['x2']) * w, _numD(o['y2']) * h);
        canvas.drawLine(a, b, paint);
        if (type == 'arrow' && (b - a).distance > 2) {
          final ang = math.atan2(b.dy - a.dy, b.dx - a.dx);
          final head = math.max(12.0 * w / 1000, sw * 3.2);
          final p1 = Offset(b.dx - head * math.cos(ang - 0.45), b.dy - head * math.sin(ang - 0.45));
          final p2 = Offset(b.dx - head * math.cos(ang + 0.45), b.dy - head * math.sin(ang + 0.45));
          canvas.drawPath(
            Path()
              ..moveTo(p1.dx, p1.dy)
              ..lineTo(b.dx, b.dy)
              ..lineTo(p2.dx, p2.dy),
            paint,
          );
        }
      } else if (type == 'text') {
        final fs = _numD(o['fontSize'], 16) * (w / textScaleBase);
        final tp = TextPainter(
          text: TextSpan(
            text: '${o['text'] ?? ''}',
            style: TextStyle(fontFamily: 'Inter', color: color.withValues(alpha: opacity), fontSize: fs, fontWeight: FontWeight.w500),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: math.max(40, w - _numD(o['x']) * w - 4));
        tp.paint(canvas, Offset(_numD(o['x']) * w, _numD(o['y']) * h - fs));
      }

      if (selectedId != null && '${o['id']}' == selectedId) {
        final bounds = _objectBounds(o, w, h, textScaleBase);
        final boxPaint = Paint()
          ..color = const Color(0xFF3B82F6)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6;
        canvas.drawRRect(RRect.fromRectAndRadius(bounds, const Radius.circular(6)), boxPaint);
        final fillHandle = Paint()..color = Colors.white;
        final strokeHandle = Paint()
          ..color = const Color(0xFF2563EB)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2;
        canvas.drawCircle(bounds.bottomRight, 6.5, fillHandle);
        canvas.drawCircle(bounds.bottomRight, 6.5, strokeHandle);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _InkPainter old) =>
      old.version != version ||
      old.selectedId != selectedId ||
      old.nightInvert != nightInvert ||
      old.objects.length != objects.length;
}

/// Floating GoodNotes-style dark annotation toolbar with docked Pen Width and Shapes sublayers,
/// plus contextual selection inspector when an object is selected.
class InkToolbar extends StatelessWidget {
  final InkTools tools;
  final InkDoc? doc;
  final VoidCallback onDone;
  final String? saveLabel;
  final VoidCallback? onClear;

  const InkToolbar({
    super.key,
    required this.tools,
    required this.doc,
    required this.onDone,
    this.saveLabel,
    this.onClear,
  });

  static const _bg = Color(0xFF1D1C1A);
  static const _fg = Color(0xFFF1EEE8);
  static const _dim = Color(0xFFA19C92);
  static const _on = Color(0xFF3B3934);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([tools, if (doc != null) doc!]),
      builder: (context, _) {
        final selected = tools.tool == InkTool.select ? doc?.selectedObject : null;
        final shapeActive = isShapeTool(tools.tool);

        Widget toolChip({
          required String icon,
          required String label,
          required bool active,
          required VoidCallback onTap,
          bool hasCaret = false,
          Color? dotColor,
        }) {
          return Semantics(
            button: true,
            selected: active,
            label: label,
            excludeSemantics: true,
            child: Material(
              color: active ? _on : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PPIcon(icon, size: 18, color: _fg),
                      if (dotColor != null) ...[
                        const SizedBox(width: 4),
                        Container(
                          width: (tools.penWidth * 0.55 + 3.5).clamp(4.0, 11.0),
                          height: (tools.penWidth * 0.55 + 3.5).clamp(4.0, 11.0),
                          decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
                        ),
                      ],
                      if (hasCaret) ...[
                        const SizedBox(width: 2),
                        const Text('▾', style: TextStyle(color: _dim, fontSize: 11, height: 1)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        Widget iconBtn(String icon, String label, VoidCallback? onTap, {bool on = false, Color? col}) => Semantics(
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
                  child: SizedBox(
                    width: 38,
                    height: 36,
                    child: Center(
                      child: PPIcon(
                        icon,
                        size: 18,
                        color: onTap == null ? _dim.withValues(alpha: 0.45) : (col ?? _fg),
                      ),
                    ),
                  ),
                ),
              ),
            );

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Docked sublayer: Selected object quick inspector
            if (selected != null && doc != null)
              _sublayerCard(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final col in kInkColors)
                      GestureDetector(
                        onTap: () {
                          doc!.checkpoint();
                          selected['color'] = colorToHex(col);
                          doc!.changed();
                        },
                        child: Container(
                          width: 24,
                          height: 24,
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          decoration: BoxDecoration(
                            color: col,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: colorToHex(col) == '${selected['color']}'.toLowerCase()
                                  ? _fg
                                  : const Color(0xFF5A574F),
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                    Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 6), color: _on),
                    Text('Drag corner to resize', style: PPType.body(context, size: 11.5, color: _dim)),
                    const SizedBox(width: 6),
                    iconBtn('trash', 'Delete selected', doc!.deleteSelected, col: const Color(0xFFF87171)),
                  ],
                ),
              ),

            // Docked sublayer: Configurable Pen Width
            if (tools.openSubpanel == 'pen')
              _sublayerCard(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final preset in const [('Fine', 2.0), ('Med', 4.2), ('Bold', 8.0)])
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Material(
                          color: (tools.penWidth - preset.$2).abs() < 0.25 ? _on : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => tools.setPenWidth(preset.$2),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              child: Text(preset.$1, style: PPType.body(context, size: 12, weight: FontWeight.w600, color: _fg)),
                            ),
                          ),
                        ),
                      ),
                    SizedBox(
                      width: 115,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                          overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                          activeTrackColor: tools.color == kInkColors.first ? _fg : tools.color,
                          inactiveTrackColor: _on,
                          thumbColor: _fg,
                        ),
                        child: Slider(
                          min: 1.0,
                          max: 16.0,
                          value: tools.penWidth.clamp(1.0, 16.0),
                          onChanged: tools.setPenWidth,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 34,
                      child: Text(
                        tools.penWidth.toStringAsFixed(1),
                        textAlign: TextAlign.right,
                        style: PPType.mono(context, size: 11.5, color: _fg),
                      ),
                    ),
                  ],
                ),
              ),

            // Docked sublayer: Shapes picker
            if (tools.openSubpanel == 'shapes')
              _sublayerCard(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final st in const [InkTool.rect, InkTool.ellipse, InkTool.arrow, InkTool.line])
                      toolChip(
                        icon: kToolIcons[st]!,
                        label: kToolLabels[st]!,
                        active: tools.tool == st,
                        onTap: () => tools.setTool(st),
                      ),
                  ],
                ),
              ),

            // Main docked toolbar
            Material(
              color: _bg,
              elevation: 12,
              shadowColor: Colors.black54,
              borderRadius: BorderRadius.circular(22),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          toolChip(
                            icon: 'select',
                            label: 'Select',
                            active: tools.tool == InkTool.select,
                            onTap: () => tools.setTool(InkTool.select),
                          ),
                          toolChip(
                            icon: 'pen',
                            label: 'Pen width',
                            active: tools.tool == InkTool.pen,
                            hasCaret: true,
                            dotColor: tools.color == kInkColors.first ? _fg : tools.color,
                            onTap: () {
                              if (tools.tool == InkTool.pen) {
                                tools.toggleSubpanel('pen');
                              } else {
                                tools.setTool(InkTool.pen);
                              }
                            },
                          ),
                          toolChip(
                            icon: 'highlighter',
                            label: 'Highlight',
                            active: tools.tool == InkTool.highlighter,
                            onTap: () => tools.setTool(InkTool.highlighter),
                          ),
                          toolChip(
                            icon: 'text',
                            label: 'Text',
                            active: tools.tool == InkTool.text,
                            onTap: () => tools.setTool(InkTool.text),
                          ),
                          toolChip(
                            icon: kToolIcons[tools.lastShape]!,
                            label: 'Shapes',
                            active: shapeActive,
                            hasCaret: true,
                            onTap: () {
                              if (shapeActive) {
                                tools.toggleSubpanel('shapes');
                              } else {
                                tools.openShapes();
                              }
                            },
                          ),
                          toolChip(
                            icon: 'eraser',
                            label: 'Erase',
                            active: tools.tool == InkTool.eraser,
                            onTap: () => tools.setTool(InkTool.eraser),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final col in kInkColors)
                            Semantics(
                              button: true,
                              selected: tools.color == col,
                              label: 'Ink colour',
                              excludeSemantics: true,
                              child: GestureDetector(
                                onTap: () => tools.setColor(col),
                                child: Container(
                                  width: 28,
                                  height: 36,
                                  alignment: Alignment.center,
                                  child: Container(
                                    width: 21,
                                    height: 21,
                                    decoration: BoxDecoration(
                                      color: col,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: tools.color == col ? _fg : const Color(0xFF5A574F),
                                        width: tools.color == col ? 2.5 : 1.4,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          Container(width: 1, height: 22, margin: const EdgeInsets.symmetric(horizontal: 5), color: _on),
                          iconBtn('undo', 'Undo', doc != null && doc!.canUndo ? doc!.undo : null),
                          iconBtn('redo', 'Redo', doc != null && doc!.canRedo ? doc!.redo : null),
                          iconBtn(
                            'palm',
                            tools.stylusOnly ? 'Stylus only (finger scrolls)' : 'Finger draws (2 fingers scroll)',
                            () => tools.setStylusOnly(!tools.stylusOnly),
                            on: tools.stylusOnly,
                          ),
                          if (onClear != null) iconBtn('trash', 'Clear layer', onClear),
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
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                child: Text(
                                  'Done',
                                  style: PPType.body(context, size: 13.5, weight: FontWeight.w600, color: const Color(0xFF141414), height: 1),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _sublayerCard({required Widget child}) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Material(
          color: _bg,
          elevation: 8,
          shadowColor: Colors.black45,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: child),
          ),
        ),
      );
}
