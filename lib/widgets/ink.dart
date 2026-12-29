import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'icons.dart';

/// Drawing tools, matching PaperPilot web's GoodNotes-style vector canvas.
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

const List<(String, String)> kInkTextFonts = [
  ('sans', 'Sans'),
  ('serif', 'Serif'),
  ('hand', 'Hand'),
  ('mono', 'Mono'),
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

/// Pure helper (matching web `_ppSmoothHighlighterPts`): flattens nearly-horizontal
/// highlighter swipes into crisp straight lines, or gently smooths curved highlights.
List<List<double>> smoothHighlighterPoints(List<dynamic> rawPts) {
  final pts = <List<double>>[];
  for (final q in rawPts) {
    if (q is List && q.length >= 2) {
      pts.add([_numD(q[0]), _numD(q[1])]);
    }
  }
  if (pts.length < 3) return pts;
  var minX = double.infinity, maxX = -double.infinity;
  var minY = double.infinity, maxY = -double.infinity;
  var sumY = 0.0;
  for (final p in pts) {
    if (p[0] < minX) minX = p[0];
    if (p[0] > maxX) maxX = p[0];
    if (p[1] < minY) minY = p[1];
    if (p[1] > maxY) maxY = p[1];
    sumY += p[1];
  }
  final dx = maxX - minX;
  final dy = maxY - minY;
  if (dx > 0.045 && dy < 0.024 && (dy / dx) < 0.16) {
    final avgY = double.parse((sumY / pts.length).toStringAsFixed(4));
    final startX = pts.first[0] <= pts.last[0] ? minX : maxX;
    final endX = pts.first[0] <= pts.last[0] ? maxX : minX;
    return [
      [double.parse(startX.toStringAsFixed(4)), avgY],
      [double.parse(endX.toStringAsFixed(4)), avgY],
    ];
  }
  // Gentle 3-point moving average for non-horizontal highlights.
  final out = <List<double>>[pts.first];
  for (var i = 1; i < pts.length - 1; i++) {
    out.add([
      double.parse(((pts[i - 1][0] + pts[i][0] + pts[i + 1][0]) / 3).toStringAsFixed(4)),
      double.parse(((pts[i - 1][1] + pts[i][1] + pts[i + 1][1]) / 3).toStringAsFixed(4)),
    ]);
  }
  out.add(pts.last);
  return out;
}

/// Pure helper (matching web `_ppTrySnapShape`): classifies a held freehand pen stroke
/// into a clean geometric `line`, `ellipse`, or `rect` (or returns null if ambiguous).
Map<String, dynamic>? trySnapFreehandShape(Map<String, dynamic> stroke) {
  if (stroke['type'] != 'pen') return null;
  final raw = stroke['points'];
  if (raw is! List || raw.length < 6) return null;

  final pts = <Offset>[];
  for (final q in raw) {
    if (q is List && q.length >= 2) {
      pts.add(Offset(_numD(q[0]), _numD(q[1])));
    }
  }
  if (pts.length < 6) return null;

  var minX = double.infinity, maxX = -double.infinity;
  var minY = double.infinity, maxY = -double.infinity;
  var pathLen = 0.0;
  for (var i = 0; i < pts.length; i++) {
    final p = pts[i];
    if (p.dx < minX) minX = p.dx;
    if (p.dx > maxX) maxX = p.dx;
    if (p.dy < minY) minY = p.dy;
    if (p.dy > maxY) maxY = p.dy;
    if (i > 0) pathLen += (p - pts[i - 1]).distance;
  }
  final bw = maxX - minX;
  final bh = maxY - minY;
  final span = math.max(bw, bh);
  if (span < 0.035 || pathLen < 0.04) return null;

  final first = pts.first;
  final last = pts.last;
  final endDist = (last - first).distance;

  // 1) Straight line check: high linearity + small perpendicular deviation
  if (endDist > 0.035 && endDist / pathLen >= 0.78) {
    final ux = (last.dx - first.dx) / endDist;
    final uy = (last.dy - first.dy) / endDist;
    var maxDev = 0.0;
    for (final p in pts) {
      final vx = p.dx - first.dx;
      final vy = p.dy - first.dy;
      final perp = (vx * uy - vy * ux).abs();
      if (perp > maxDev) maxDev = perp;
    }
    if (maxDev <= math.max(0.012, endDist * 0.09)) {
      return {
        'id': stroke['id'],
        'type': 'line',
        'color': stroke['color'],
        'width': stroke['width'],
        'opacity': stroke['opacity'] ?? 1.0,
        'x1': double.parse(first.dx.toStringAsFixed(4)),
        'y1': double.parse(first.dy.toStringAsFixed(4)),
        'x2': double.parse(last.dx.toStringAsFixed(4)),
        'y2': double.parse(last.dy.toStringAsFixed(4)),
        if (stroke['surface'] != null) 'surface': stroke['surface'],
      };
    }
  }

  // 2) Closed shape check (ellipse vs rect)
  if (bw >= 0.025 && bh >= 0.025 && endDist <= span * 0.36) {
    final cx = (minX + maxX) * 0.5;
    final cy = (minY + maxY) * 0.5;
    final rx = math.max(0.005, bw * 0.5);
    final ry = math.max(0.005, bh * 0.5);
    var ellipseErr = 0.0;
    var rectErr = 0.0;
    for (final p in pts) {
      final nx = (p.dx - cx) / rx;
      final ny = (p.dy - cy) / ry;
      final r = math.sqrt(nx * nx + ny * ny);
      ellipseErr += (r - 1.0).abs();
      final dxEdge = math.min((p.dx - minX).abs(), (maxX - p.dx).abs()) / rx;
      final dyEdge = math.min((p.dy - minY).abs(), (maxY - p.dy).abs()) / ry;
      rectErr += math.min(dxEdge, dyEdge);
    }
    ellipseErr /= pts.length;
    rectErr /= pts.length;
    final shapeType = rectErr < ellipseErr * 0.88 ? 'rect' : 'ellipse';
    if (math.min(ellipseErr, rectErr) < 0.28) {
      return {
        'id': stroke['id'],
        'type': shapeType,
        'color': stroke['color'],
        'width': stroke['width'],
        'opacity': stroke['opacity'] ?? 1.0,
        'x1': double.parse(minX.toStringAsFixed(4)),
        'y1': double.parse(minY.toStringAsFixed(4)),
        'x2': double.parse(maxX.toStringAsFixed(4)),
        'y2': double.parse(maxY.toStringAsFixed(4)),
        if (stroke['surface'] != null) 'surface': stroke['surface'],
      };
    }
  }
  return null;
}

/// Shared tool settings for a page set or question scratchpad.
class InkTools extends ChangeNotifier {
  static const _kPenWidthPref = 'pp_pen_width';
  static const _kStylusOnlyPref = 'pp_stylus_only';

  /// Two fingers are zooming the page, perhaps each on another page: no page takes them for a pen.
  final ValueNotifier<bool> pinching = ValueNotifier(false);

  InkTool tool = InkTool.read;
  InkTool lastShape = InkTool.rect;
  Color color = const Color(0xFF2563EB);
  bool stylusOnly = false;

  /// Pen width in 1000-unit viewBox scale (matching web `1.0..16.0`, default `4.2`).
  double penWidth = 4.2;

  /// Optional docked sub-panel open in `InkToolbar` ('pen' | 'shapes' | null).
  String? openSubpanel;

  bool _disposed = false;

  InkTools() {
    _loadPrefs();
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (_disposed) return;
      var changed = false;
      final saved = p.getDouble(_kPenWidthPref);
      if (saved != null && saved >= 1.0 && saved <= 20.0 && saved != penWidth) {
        penWidth = saved;
        changed = true;
      }
      final st = p.getBool(_kStylusOnlyPref);
      if (st != null && st != stylusOnly) {
        stylusOnly = st;
        changed = true;
      }
      if (changed && !_disposed) notifyListeners();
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
    SharedPreferences.getInstance().then((p) => p.setBool(_kStylusOnlyPref, v));
  }
}

/// One drawable surface's objects, in the website's JSON format (coordinates 0..1).
class InkDoc extends ChangeNotifier {
  /// Stable per-device client identifier so the backend never treats same-device
  /// serialized/replayed saves as multi-device conflicts.
  static String clientId =
      'm_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}_${math.Random().nextInt(1 << 20).toRadixString(36)}';

  List<Map<String, dynamic>> objects;
  final Set<String> deletedIds = {};
  /// Set only by an explicit "Clear layer" action. With `clear_all` the server removes everything this device
  /// could see and keeps strokes another device added after our last sync; merely erasing the last stroke
  /// must not send it (erased ids already go in `deleted_ids`).
  bool clearRequested = false;
  bool get sendClearAll => clearRequested && objects.isEmpty;
  String baseUpdatedAt;
  final List<List<Map<String, dynamic>>> _undo = [];
  final List<List<Map<String, dynamic>>> _redo = [];
  bool dirty = false;
  bool activeStroke = false;
  int version = 0;
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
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
    // Strokes that are back must not be deleted on the server by the next save (same as undo).
    deletedIds.removeAll(objects.map((o) => '${o['id']}'));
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
    for (final o in objects) {
      final id = '${o['id'] ?? ''}';
      if (id.isNotEmpty) deletedIds.remove(id);
    }
    if (objects.isNotEmpty) clearRequested = false;
    selectedId = null;
    changed();
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(_copy());
    _markRemoved(objects, _redo.last);
    objects = _redo.removeLast();
    for (final o in objects) {
      final id = '${o['id'] ?? ''}';
      if (id.isNotEmpty) deletedIds.remove(id);
    }
    if (objects.isNotEmpty) clearRequested = false;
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

  /// Duplicates the currently selected vector/shape/text object in-place with a slight offset (matching web `Ctrl+D`).
  void duplicateSelected() {
    final sel = selectedObject;
    if (sel == null) return;
    checkpoint();
    final clone = Map<String, dynamic>.from(sel);
    final newId = _newId();
    clone['id'] = newId;
    const dx = 0.025;
    const dy = 0.025;
    final t = clone['type'];
    if (t == 'pen' || t == 'highlighter') {
      final raw = (sel['points'] as List?) ?? const [];
      clone['points'] = raw.map((pt) {
        if (pt is List && pt.length >= 2) {
          final next = List.from(pt);
          next[0] = (_numD(pt[0]) + dx).clamp(0.0, 1.0);
          next[1] = (_numD(pt[1]) + dy).clamp(0.0, 1.0);
          return next;
        }
        return pt;
      }).toList();
    } else if (t == 'text') {
      clone['x'] = (_numD(sel['x']) + dx).clamp(0.0, 0.96);
      clone['y'] = (_numD(sel['y']) + dy).clamp(0.03, 0.98);
    } else {
      clone['x1'] = (_numD(sel['x1']) + dx).clamp(0.0, 1.0);
      clone['y1'] = (_numD(sel['y1']) + dy).clamp(0.0, 1.0);
      clone['x2'] = (_numD(sel['x2']) + dx).clamp(0.0, 1.0);
      clone['y2'] = (_numD(sel['y2']) + dy).clamp(0.0, 1.0);
    }
    objects.add(clone);
    selectedId = newId;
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
    clearRequested = true;
    changed();
  }

  /// After a save that the server merged while the user kept drawing: add the strokes the server kept from
  /// other devices (e.g. after a Clear) that this device doesn't have, unless the user erased them meanwhile.
  /// The follow-up save uses the fresh base and would otherwise overwrite them. Returns how many were added.
  int adoptServerExtras(List<Map<String, dynamic>> serverObjects) {
    final have = objects.map((o) => '${o['id']}').toSet();
    final extra = serverObjects
        .where((o) => o['id'] != null && !have.contains('${o['id']}') && !deletedIds.contains('${o['id']}'))
        .map((o) => Map<String, dynamic>.from(o))
        .toList();
    if (extra.isEmpty) return 0;
    objects = [...extra, ...objects];
    _addToSteps(extra);
    version++;
    notifyListeners();
    return extra.length;
  }

  /// The undo steps were taken without these strokes; undoing would otherwise count as erasing them.
  void _addToSteps(List<Map<String, dynamic>> extra) {
    for (final step in [..._undo, ..._redo]) {
      final known = step.map((o) => '${o['id']}').toSet();
      step.insertAll(0, InkDoc(objects: extra)._copy().where((o) => !known.contains('${o['id']}')));
    }
  }

  /// The page as it is now, to be sent after a save the server answered with [saved]: with the strokes of other devices
  /// that the server kept, so that this save does not erase them. Also works when the page is already closed.
  Map<String, dynamic> payloadAfter(Map<String, dynamic> saved) {
    final body = payload();
    if (saved['updated_at'] != null) body['base_updated_at'] = '${saved['updated_at']}';
    if (saved['merged'] == true && saved['objects'] is List) {
      final have = objects.map((o) => '${o['id']}').toSet();
      body['objects'] = [
        for (final o in (saved['objects'] as List).whereType<Map>())
          if (!have.contains('${o['id']}') && !deletedIds.contains('${o['id']}')) Map<String, dynamic>.from(o),
        ...objects,
      ];
    }
    return body;
  }

  /// The server copy arrived after local edits began. The server only merges when the base is empty or older,
  /// so its strokes must be here before its timestamp becomes the base.
  void adoptServerBase(List<Map<String, dynamic>> serverObjects, String updatedAt) {
    if (baseUpdatedAt.isNotEmpty || updatedAt.isEmpty) return;
    adoptServerExtras(serverObjects);
    baseUpdatedAt = updatedAt;
  }

  void replaceFromCloud(List<Map<String, dynamic>> next, String updatedAt) {
    final had = objects.map((o) => '${o['id']}').toSet();
    _addToSteps([for (final o in next) if (!had.contains('${o['id']}')) o]);
    objects = next.map((e) => Map<String, dynamic>.from(e)).toList();
    baseUpdatedAt = updatedAt;
    deletedIds.clear();
    clearRequested = false;
    dirty = false;
    selectedId = null;
    version++;
    notifyListeners();
  }

  /// Puts back a save that is still waiting on this device, erased strokes included, so the next save carries it along.
  void restoreQueued(Map<String, dynamic> body) {
    objects = ((body['objects'] as List?) ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    baseUpdatedAt = '${body['base_updated_at'] ?? ''}';
    deletedIds
      ..clear()
      ..addAll(((body['deleted_ids'] as List?) ?? const []).map((e) => '$e'));
    clearRequested = body['clear_all'] == true;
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
        'local_updated_at': DateTime.now().toUtc().toIso8601String(),
        'client_id': clientId,
      };
}

String _newId() =>
    'v_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}_${math.Random().nextInt(1 << 20).toRadixString(36)}';

double _numD(dynamic v, [double d = 0]) => v is num ? v.toDouble() : (double.tryParse('$v') ?? d);

TextStyle _inkTextStyle(Map<String, dynamic> o, Color color, double opacity, double fontSize) {
  final fontKey = '${o['font'] ?? o['fontFamily'] ?? 'sans'}'.toLowerCase();
  final bold = o['bold'] == true || '${o['fontWeight'] ?? ''}'.toLowerCase() == 'bold';
  final italic = o['italic'] == true || '${o['fontStyle'] ?? ''}'.toLowerCase() == 'italic' || fontKey == 'hand';
  final family = switch (fontKey) {
    'serif' => PPType.fontSerif,
    'hand' => PPType.fontSerif,
    'mono' => PPType.fontMono,
    _ => PPType.fontSans,
  };
  return TextStyle(
    fontFamily: family,
    color: color.withValues(alpha: opacity),
    fontSize: fontSize,
    fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
    fontStyle: italic ? FontStyle.italic : FontStyle.normal,
    height: 1.25,
  );
}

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
    final y = _numD(o['y']) * h;
    final txt = '${o['text'] ?? ''}';
    final boxW = _numD(o['boxWidth'], 0);
    final maxW = boxW > 0.05 ? math.min(w - x - 4, boxW * w) : (w - x - 4);
    final estW = boxW > 0.05 ? math.max(44.0, maxW) : math.max(44.0, math.min(math.max(44.0, maxW), txt.length * fs * 0.60 + 20));
    final lines = '\n'.allMatches(txt).length + 1;
    final estH = math.max(fs * 1.4, lines * fs * 1.35);
    return Rect.fromLTWH(x - 4, y - 4, estW + 8, estH + 8);
  }
  final x1 = _numD(o['x1']) * w, y1 = _numD(o['y1']) * h;
  final x2 = _numD(o['x2']) * w, y2 = _numD(o['y2']) * h;
  return Rect.fromPoints(Offset(x1, y1), Offset(x2, y2)).inflate(8);
}

/// Shared helper to create or edit a GoodNotes-style rich text object (font, bold, italic).
Future<void> editInkTextObject(BuildContext context, InkDoc doc, Map<String, dynamic> obj) async {
  final ctl = TextEditingController(text: '${obj['text'] ?? ''}');
  var font = '${obj['font'] ?? 'sans'}';
  var bold = obj['bold'] == true;
  var italic = obj['italic'] == true;
  bool? ok;
  try {
    ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        final c = PPColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.paper,
          surfaceTintColor: Colors.transparent,
          title: const Text('Edit text'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(
                controller: ctl,
                autofocus: true,
                maxLines: 5,
                minLines: 1,
                style: _inkTextStyle({'font': font, 'bold': bold, 'italic': italic}, c.ink, 1.0, 16),
                decoration: ppInput(ctx, hint: 'Type note…'),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final f in kInkTextFonts)
                  ChoiceChip(
                    label: Text(f.$2),
                    selected: font == f.$1,
                    onSelected: (_) => setSt(() => font = f.$1),
                  ),
                FilterChip(
                  label: const Text('B', style: TextStyle(fontWeight: FontWeight.w800)),
                  selected: bold,
                  onSelected: (v) => setSt(() => bold = v),
                ),
                FilterChip(
                  label: const Text('I', style: TextStyle(fontStyle: FontStyle.italic)),
                  selected: italic,
                  onSelected: (v) => setSt(() => italic = v),
                ),
              ]),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
          ],
        );
      }),
    );
  } finally {
    final nextText = ctl.text.trim();
    ctl.dispose();
    if (ok == true && nextText.isNotEmpty) {
      doc.checkpoint();
      obj['text'] = nextText;
      obj['font'] = font;
      obj['fontFamily'] = font;
      obj['bold'] = bold;
      obj['fontWeight'] = bold ? 'bold' : 'normal';
      obj['italic'] = italic;
      obj['fontStyle'] = italic ? 'italic' : 'normal';
      doc.changed();
    }
  }
}

/// Draws [doc] over its child and, when a tool is active, lets the student draw or select on it.
/// Includes Apple Pencil / S-Pen smart palm rejection (8s stylus window + contact-size filter),
/// calligraphic tapered ink, 380ms hold-to-snap shapes, auto-straightening highlighter, and 4-corner resize.
class InkLayer extends StatefulWidget {
  final InkDoc doc;
  final InkTools tools;
  final Widget? child;
  final double textScaleBase;

  /// Optional surface tag ('q' for direct question overlay, 'sp' for scratchpad, null for PDF page).
  final String? surface;

  /// When true (Night comfort mode), very dark inks invert to light ink and highlighters use screen blend.
  final bool nightInvert;

  /// Optional callback invoked with vertical delta (px) when two fingers drag on the canvas
  /// while the parent scrollable is locked for single-finger drawing.
  final ValueChanged<double>? onTwoFingerScroll;

  const InkLayer({
    super.key,
    required this.doc,
    required this.tools,
    this.child,
    this.textScaleBase = 800,
    this.surface,
    this.nightInvert = false,
    this.onTwoFingerScroll,
  });

  @override
  State<InkLayer> createState() => _InkLayerState();
}

class _InkLayerState extends State<InkLayer> {
  /// Global 8-second stylus priority window across pages/cards (matching web `lastStylusTs`).
  static int _lastStylusMs = 0;

  Map<String, dynamic>? _active;
  int? _pointer;
  int? _stylusPointer;
  bool _erased = false;

  // Multi-touch scroll protection (zero accidental ink bursts on tablets/phones).
  final Set<int> _downPointers = {};
  DateTime? _strokeStartedAt;
  DateTime? _multiTouchCooldownUntil;

  // Calligraphic EMA & velocity state + 380ms hold-to-snap shape timer.
  Offset? _emaNorm;
  int _lastMoveMs = 0;
  double _lastWidthFactor = 0.85;
  Timer? _snapTimer;
  Offset? _snapAnchor;
  bool _snappedShape = false;

  // Select / drag / 4-corner resize + double-tap text edit state.
  String? _dragMode; // 'move' | 'tl' | 'tr' | 'bl' | 'br'
  Offset? _lastNorm;
  Rect? _startBoundsNorm;
  Map<String, dynamic>? _dragTarget;
  DateTime? _lastTapAt;
  String? _lastTapObjId;

  @override
  void initState() {
    super.initState();
    widget.tools.pinching.addListener(_onPinch);
  }

  @override
  void didUpdateWidget(covariant InkLayer old) {
    super.didUpdateWidget(old);
    if (old.tools == widget.tools) return;
    old.tools.pinching.removeListener(_onPinch);
    widget.tools.pinching.addListener(_onPinch);
  }

  @override
  void dispose() {
    widget.tools.pinching.removeListener(_onPinch);
    _snapTimer?.cancel();
    super.dispose();
  }

  bool _belongsToSurface(Map<String, dynamic> o) {
    if (widget.surface == null) return true;
    final s = o['surface'] as String?;
    return (s == null || s.isEmpty) ? widget.surface == 'sp' : s == widget.surface;
  }

  List<Map<String, dynamic>> get _visibleObjects {
    if (widget.surface == null) return widget.doc.objects;
    return widget.doc.objects.where(_belongsToSurface).toList(growable: false);
  }

  /// A touch while the stylus is writing is the palm, not a second finger.
  bool _isPalm(PointerEvent e) =>
      e.kind == PointerDeviceKind.touch && _pointer != null && _pointer == _stylusPointer;

  bool _accepts(PointerDownEvent e) {
    if (widget.tools.tool == InkTool.read) return false;
    final isStylus = e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;
    if (isStylus) {
      _lastStylusMs = DateTime.now().millisecondsSinceEpoch;
      return true;
    }
    if (widget.tools.stylusOnly) return false;
    // Smart auto-palm rejection when Stylus-Only is OFF (matches web studio.js):
    // 1) Reject touch for 8s after active Apple Pencil / S-Pen writing.
    // 2) Reject broad palm touch contacts (`radiusMajor > 22`).
    if (e.kind == PointerDeviceKind.touch) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (_lastStylusMs > 0 && (nowMs - _lastStylusMs) < 8000) return false;
      if (e.radiusMajor > 22.0) return false;
    }
    return true;
  }

  final GlobalKey _paintKey = GlobalKey();

  (Offset, Size) _resolvePaintPoint(PointerEvent e, Size fallback) {
    final ro = _paintKey.currentContext?.findRenderObject();
    if (ro is RenderBox && ro.hasSize && ro.size.width > 1 && ro.size.height > 1) {
      return (ro.globalToLocal(e.position), ro.size);
    }
    return (e.localPosition, fallback);
  }

  Offset _norm(Offset local, Size size) => Offset(
        (local.dx / math.max(1.0, size.width)).clamp(0.0, 1.0).toDouble(),
        (local.dy / math.max(1.0, size.height)).clamp(0.0, 1.0).toDouble(),
      );

  Future<void> _addText(Offset n) async {
    final ctl = TextEditingController();
    var font = 'sans';
    var bold = false;
    var italic = false;
    String? text;
    try {
      text = await showDialog<String>(
        context: context,
        builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
          final c = PPColors.of(ctx);
          return AlertDialog(
            backgroundColor: c.paper,
            surfaceTintColor: Colors.transparent,
            title: const Text('Add text'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TextField(
                  controller: ctl,
                  autofocus: true,
                  maxLines: 4,
                  minLines: 1,
                  style: _inkTextStyle({'font': font, 'bold': bold, 'italic': italic}, c.ink, 1.0, 16),
                  decoration: ppInput(ctx, hint: 'Type note…'),
                ),
                const SizedBox(height: 12),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final f in kInkTextFonts)
                    ChoiceChip(
                      label: Text(f.$2),
                      selected: font == f.$1,
                      onSelected: (_) => setSt(() => font = f.$1),
                    ),
                  FilterChip(
                    label: const Text('B', style: TextStyle(fontWeight: FontWeight.w800)),
                    selected: bold,
                    onSelected: (v) => setSt(() => bold = v),
                  ),
                  FilterChip(
                    label: const Text('I', style: TextStyle(fontStyle: FontStyle.italic)),
                    selected: italic,
                    onSelected: (v) => setSt(() => italic = v),
                  ),
                ]),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: const Text('Add')),
            ],
          );
        }),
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
      'font': font,
      'fontFamily': font,
      'bold': bold,
      'fontWeight': bold ? 'bold' : 'normal',
      'italic': italic,
      'fontStyle': italic ? 'italic' : 'normal',
      'opacity': 1.0,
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
      final pts = [
        for (final q in (o['points'] as List?) ?? const [])
          if (q is List && q.length >= 2) Offset(_numD(q[0]), _numD(q[1])),
      ];
      // The line between two points counts too: a straightened highlight has only its two ends
      for (var i = 0; i < pts.length; i++) {
        final a = pts[i], ab = (i + 1 < pts.length ? pts[i + 1] : a) - a;
        final t = ab.distanceSquared == 0 ? 0.0 : (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / ab.distanceSquared).clamp(0.0, 1.0);
        if ((p - a - ab * t).distanceSquared < r * r * 2.2) return true;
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

  void _rescaleObject(Map<String, dynamic> o, Offset curNorm, String corner) {
    final base = _startBoundsNorm;
    if (base == null || base.width < 0.004 || base.height < 0.004) return;
    final anchorX = (corner == 'tl' || corner == 'bl') ? base.right : base.left;
    final anchorY = (corner == 'tl' || corner == 'tr') ? base.bottom : base.top;
    final signX = (corner == 'tl' || corner == 'bl') ? -1.0 : 1.0;
    final signY = (corner == 'tl' || corner == 'tr') ? -1.0 : 1.0;
    final sx = (((curNorm.dx - anchorX) * signX) / base.width).clamp(0.22, 4.0);
    final sy = (((curNorm.dy - anchorY) * signY) / base.height).clamp(0.22, 4.0);

    final t = o['type'];
    if (t == 'text') {
      final scale = (sx + sy) * 0.5;
      final baseFs = _numD(o['_baseFs'], _numD(o['fontSize'], 16));
      o['fontSize'] = double.parse((baseFs * scale).clamp(8.0, 72.0).toStringAsFixed(1));
      return;
    }
    if (t == 'pen' || t == 'highlighter') {
      final basePts = o['_basePts'] as List?;
      if (basePts == null) return;
      final pts = o['points'] as List;
      for (var i = 0; i < pts.length && i < basePts.length; i++) {
        final bp = basePts[i] as List;
        final next = <dynamic>[
          (anchorX + (_numD(bp[0]) - anchorX) * sx).clamp(0.0, 1.0),
          (anchorY + (_numD(bp[1]) - anchorY) * sy).clamp(0.0, 1.0),
        ];
        if (bp.length >= 3) next.add(bp[2]);
        pts[i] = next;
      }
      return;
    }
    final bX1 = _numD(o['_bx1'], _numD(o['x1']));
    final bY1 = _numD(o['_by1'], _numD(o['y1']));
    final bX2 = _numD(o['_bx2'], _numD(o['x2']));
    final bY2 = _numD(o['_by2'], _numD(o['y2']));
    o['x1'] = (anchorX + (bX1 - anchorX) * sx).clamp(0.0, 1.0);
    o['y1'] = (anchorY + (bY1 - anchorY) * sy).clamp(0.0, 1.0);
    o['x2'] = (anchorX + (bX2 - anchorX) * sx).clamp(0.0, 1.0);
    o['y2'] = (anchorY + (bY2 - anchorY) * sy).clamp(0.0, 1.0);
  }

  void _resetSnapTimer(Offset curNorm) {
    _snapTimer?.cancel();
    if (_snappedShape || _active == null || _active!['type'] != 'pen') return;
    _snapAnchor = curNorm;
    _snapTimer = Timer(const Duration(milliseconds: 380), () {
      if (!mounted || _active == null || _active!['type'] != 'pen' || _snappedShape) return;
      final snapped = trySnapFreehandShape(_active!);
      if (snapped != null) {
        final idx = widget.doc.objects.indexOf(_active!);
        if (idx >= 0) {
          widget.doc.objects[idx] = snapped;
          _active = snapped;
          _snappedShape = true;
          HapticFeedback.selectionClick();
          widget.doc.liveTick();
        }
      }
    });
  }

  void _onPinch() {
    if (widget.tools.pinching.value && _pointer != _stylusPointer) _abortActiveForMultiTouch();
  }

  void _abortActiveForMultiTouch() {
    _snapTimer?.cancel();
    if (_pointer == null) return;
    final started = _strokeStartedAt;
    final hadDrag = _dragMode != null && _dragTarget != null;
    final hadInk = _active != null && (_active!['type'] != '__eraser__' || _erased);
    if (_dragTarget != null) {
      _dragTarget!
        ..remove('_baseFs')
        ..remove('_basePts')
        ..remove('_bx1')
        ..remove('_by1')
        ..remove('_bx2')
        ..remove('_by2');
    }
    _pointer = null;
    _active = null;
    _dragMode = null;
    _dragTarget = null;
    _erased = false;
    _snappedShape = false;
    _emaNorm = null;
    widget.doc.activeStroke = false;
    // Retroactively undo any stroke started within the last 280ms so two-finger scroll/zoom leaves 0 stray ink.
    if (started != null && DateTime.now().difference(started).inMilliseconds < 280) {
      widget.doc.revertLastCheckpoint();
    } else if (hadDrag || hadInk) {
      // Preserve (and save) intentional strokes, erasing and resize/move edits that already progressed >280ms before a second finger touched.
      widget.doc.changed();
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
              key: _paintKey,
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
              if (_isPalm(e)) return;
              if (e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus) {
                _stylusPointer = e.pointer;
              }
              _downPointers.add(e.pointer);
              if ((_downPointers.length > 1 || widget.tools.pinching.value) && e.kind == PointerDeviceKind.touch) {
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
              final (localPt, liveSize) = _resolvePaintPoint(e, size);
              final n = _norm(localPt, liveSize);
              final tool = widget.tools.tool;

              if (tool == InkTool.select) {
                // Check all 4 corner resize handles of currently selected object.
                final sel = widget.doc.selectedObject;
                if (sel != null && _belongsToSurface(sel)) {
                  final b = _objectBounds(sel, liveSize.width, liveSize.height, widget.textScaleBase);
                  final corners = <(String, Offset)>[
                    ('br', b.bottomRight),
                    ('tr', b.topRight),
                    ('bl', b.bottomLeft),
                    ('tl', b.topLeft),
                  ];
                  for (final entry in corners) {
                    if ((localPt - entry.$2).distance <= 22) {
                      _pointer = e.pointer;
                      _dragMode = entry.$1;
                      _dragTarget = sel;
                      _lastNorm = n;
                      _startBoundsNorm = Rect.fromLTRB(
                        b.left / liveSize.width,
                        b.top / liveSize.height,
                        b.right / liveSize.width,
                        b.bottom / liveSize.height,
                      );
                      widget.doc.checkpoint();
                      if (sel['type'] == 'text') {
                        sel['_baseFs'] = _numD(sel['fontSize'], 16);
                      } else if (sel['type'] == 'pen' || sel['type'] == 'highlighter') {
                        sel['_basePts'] = ((sel['points'] as List?) ?? const [])
                            .where((pt) => pt is List && pt.length >= 2)
                            .map((pt) => List.from(pt as List))
                            .toList();
                      } else {
                        sel['_bx1'] = _numD(sel['x1']);
                        sel['_by1'] = _numD(sel['y1']);
                        sel['_bx2'] = _numD(sel['x2']);
                        sel['_by2'] = _numD(sel['y2']);
                      }
                      return;
                    }
                  }
                }
                final hit = _hitTopObject(localPt, liveSize);
                if (hit == null) {
                  widget.doc.select(null);
                  return;
                }
                final hitId = '${hit['id']}';
                final now = DateTime.now();
                // Double-tap on a Text object opens rich text editor directly!
                if (hit['type'] == 'text' &&
                    _lastTapObjId == hitId &&
                    _lastTapAt != null &&
                    now.difference(_lastTapAt!).inMilliseconds < 360) {
                  _lastTapObjId = null;
                  _lastTapAt = null;
                  editInkTextObject(context, widget.doc, hit);
                  return;
                }
                _lastTapObjId = hitId;
                _lastTapAt = now;

                widget.doc.select(hitId);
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
              _snappedShape = false;
              _emaNorm = n;
              _lastMoveMs = _strokeStartedAt!.millisecondsSinceEpoch;
              widget.doc.checkpoint();

              if (tool == InkTool.eraser) {
                _erased = _eraseAt(n, liveSize);
                _active = {'type': '__eraser__'};
                if (_erased) widget.doc.liveTick();
                return;
              }

              final col = colorToHex(widget.tools.color);
              final baseW = widget.tools.penWidth / 1000.0;
              if (tool == InkTool.pen || tool == InkTool.highlighter) {
                final hl = tool == InkTool.highlighter;
                // Store normalized pressure in [0.05, 1.0] matching Web (`studio.js`) and backend clamp (`web_app.py`)
                final normP = (e.kind == PointerDeviceKind.stylus && e.pressure > 0)
                    ? e.pressure.clamp(0.05, 1.0)
                    : 0.55;
                _lastWidthFactor = 0.42 + normP * 0.78;
                final strokeW = hl ? math.max(0.016, baseW * 3.8) : baseW;
                _active = {
                  'id': _newId(),
                  'type': hl ? 'highlighter' : 'pen',
                  'color': hl ? (widget.tools.color == kInkColors.first ? '#fde047' : col) : col,
                  'width': double.parse(strokeW.toStringAsFixed(4)),
                  'opacity': hl ? 0.34 : 1.0,
                  'points': [
                    if (hl) [n.dx, n.dy] else [n.dx, n.dy, double.parse(normP.toStringAsFixed(3))],
                    if (hl) [n.dx, n.dy] else [n.dx, n.dy, double.parse(normP.toStringAsFixed(3))],
                  ],
                  if (widget.surface != null) 'surface': widget.surface,
                };
                if (!hl) _resetSnapTimer(n);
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
              widget.doc.activeStroke = true;
              widget.doc.objects.add(_active!);
              widget.doc.liveTick();
            },
            onPointerMove: (e) {
              if (_isPalm(e)) return;
              if ((_downPointers.length > 1 || widget.tools.pinching.value) && e.kind == PointerDeviceKind.touch) {
                _abortActiveForMultiTouch();
                if (e.delta.dy != 0) {
                  widget.onTwoFingerScroll?.call(e.delta.dy / _downPointers.length);
                }
                return;
              }
              if (e.pointer != _pointer) return;
              final (localPt, liveSize) = _resolvePaintPoint(e, size);
              final n = _norm(localPt, liveSize);

              if (_dragMode != null && _dragTarget != null) {
                if (_dragMode == 'move' && _lastNorm != null) {
                  _translateObject(_dragTarget!, n - _lastNorm!);
                  _lastNorm = n;
                  widget.doc.liveTick();
                } else if (_dragMode != 'move') {
                  _rescaleObject(_dragTarget!, n, _dragMode!);
                  widget.doc.liveTick();
                }
                return;
              }

              final a = _active;
              if (a == null) return;
              if (a['type'] == '__eraser__') {
                if (_eraseAt(n, liveSize)) {
                  _erased = true;
                  widget.doc.liveTick();
                }
                return;
              }
              if (a['type'] == 'pen') {
                // EMA streamline smoothing (0.58) matching web studio.js for buttery 60/120Hz ink
                final prevEma = _emaNorm ?? n;
                final smooth = Offset(
                  prevEma.dx * 0.42 + n.dx * 0.58,
                  prevEma.dy * 0.42 + n.dy * 0.58,
                );
                _emaNorm = smooth;
                final pts = a['points'] as List;
                final last = pts.last as List;
                final dx = smooth.dx - _numD(last[0]);
                final dy = smooth.dy - _numD(last[1]);
                final distSq = dx * dx + dy * dy;

                if (_snapAnchor != null && (smooth - _snapAnchor!).distance > 0.014) {
                  _resetSnapTimer(smooth);
                }

                if (distSq >= 0.0000035) {
                  final nowMs = DateTime.now().millisecondsSinceEpoch;
                  final dt = math.max(4, nowMs - _lastMoveMs);
                  _lastMoveMs = nowMs;
                  double normP;
                  if (e.kind == PointerDeviceKind.stylus && e.pressure > 0) {
                    normP = e.pressure.clamp(0.05, 1.0);
                    _lastWidthFactor = 0.42 + normP * 0.78;
                  } else {
                    // Velocity-based calligraphic thinning on finger/mouse, encoded as Web-compatible pressure [0.05..1.0]
                    final speed = math.sqrt(distSq) / dt * 1000.0;
                    final targetF = (1.05 - speed * 0.42).clamp(0.48, 1.05);
                    final factor = _lastWidthFactor * 0.65 + targetF * 0.35;
                    _lastWidthFactor = factor;
                    normP = ((factor - 0.42) / 0.78).clamp(0.05, 1.0);
                  }
                  pts.add([
                    double.parse(smooth.dx.toStringAsFixed(4)),
                    double.parse(smooth.dy.toStringAsFixed(4)),
                    double.parse(normP.toStringAsFixed(3)),
                  ]);
                  widget.doc.liveTick();
                }
              } else if (a['type'] == 'highlighter') {
                final pts = a['points'] as List;
                final last = pts.last as List;
                final dx = n.dx - _numD(last[0]), dy = n.dy - _numD(last[1]);
                if (dx * dx + dy * dy >= 0.0000045) {
                  pts.add([double.parse(n.dx.toStringAsFixed(4)), double.parse(n.dy.toStringAsFixed(4))]);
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
            child: RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              gestures: <Type, GestureRecognizerFactory>{
                EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                  () => EagerGestureRecognizer(
                    supportedDevices: widget.tools.stylusOnly
                        ? const {PointerDeviceKind.stylus, PointerDeviceKind.invertedStylus}
                        : null,
                  ),
                  (EagerGestureRecognizer instance) {
                    instance.supportedDevices = widget.tools.stylusOnly
                        ? const {PointerDeviceKind.stylus, PointerDeviceKind.invertedStylus}
                        : null;
                  },
                ),
              },
              child: painter,
            ),
          );
        });
      },
    );
  }

  void _finish(int pointer) {
    if (pointer != _pointer) return;
    _snapTimer?.cancel();
    _pointer = null;
    _strokeStartedAt = null;
    _emaNorm = null;
    _snapAnchor = null;
    _snappedShape = false;
    widget.doc.activeStroke = false;

    if (_dragMode != null && _dragTarget != null) {
      _dragTarget!.remove('_baseFs');
      _dragTarget!.remove('_basePts');
      _dragTarget!.remove('_bx1');
      _dragTarget!.remove('_by1');
      _dragTarget!.remove('_bx2');
      _dragTarget!.remove('_by2');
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
    // Auto-straighten horizontal highlighter swipes cleanly on pointer lift (matching web).
    if (a != null && a['type'] == 'highlighter' && a['points'] is List) {
      a['points'] = smoothHighlighterPoints(a['points'] as List);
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

  /// Draws a calligraphic tapered variable-width ribbon outline for pen strokes (matching web `_ppInkOutlinePath`).
  void _drawCalligraphicPen(Canvas canvas, List<dynamic> rawPts, double w, double h, double baseSw, Color color, double opacity) {
    final pts = rawPts.where((p) => p is List && p.length >= 2).cast<List>().toList();
    final n = pts.length;
    if (n < 2) return;
    if (n < 3) {
      final p = Paint()
        ..color = color.withValues(alpha: opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = baseSw
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final p0 = pts.first;
      final p1 = pts.last;
      canvas.drawLine(Offset(_numD(p0[0]) * w, _numD(p0[1]) * h), Offset(_numD(p1[0]) * w, _numD(p1[1]) * h), p);
      return;
    }

    final left = <Offset>[];
    final right = <Offset>[];
    for (var i = 0; i < n; i++) {
      final cur = pts[i];
      final cx = _numD(cur[0]) * w;
      final cy = _numD(cur[1]) * h;
      // Match Web `_ppInkOutlinePath`: raw pressure p in (0..1] maps to `0.42 + p * 0.78`
      final rawP = cur.length >= 3 ? _numD(cur[2], 0.0) : 0.0;
      final pFactor = rawP > 0 ? (0.42 + rawP.clamp(0.05, 1.0) * 0.78) : 0.90;

      // Subtle start/end taper so strokes look like real fountain/GoodNotes ink.
      var taper = 1.0;
      if (i < 2) taper = 0.55 + 0.22 * i;
      if (i >= n - 2) taper = math.min(taper, 0.55 + 0.22 * (n - 1 - i));
      final r = math.max(0.55, baseSw * 0.5 * pFactor * taper);

      final prev = pts[i > 0 ? i - 1 : i];
      final next = pts[i < n - 1 ? i + 1 : i];
      final tx = (_numD(next[0]) - _numD(prev[0])) * w;
      final ty = (_numD(next[1]) - _numD(prev[1])) * h;
      final len = math.sqrt(tx * tx + ty * ty);
      final nx = len > 0.001 ? -ty / len : 0.0;
      final ny = len > 0.001 ? tx / len : 1.0;

      left.add(Offset(cx + nx * r, cy + ny * r));
      right.add(Offset(cx - nx * r, cy - ny * r));
    }

    final path = Path()..moveTo(left.first.dx, left.first.dy);
    for (var i = 1; i < left.length; i++) {
      final prev = left[i - 1];
      final cur = left[i];
      path.quadraticBezierTo(prev.dx, prev.dy, (prev.dx + cur.dx) * 0.5, (prev.dy + cur.dy) * 0.5);
    }
    path.lineTo(left.last.dx, left.last.dy);
    path.lineTo(right.last.dx, right.last.dy);
    for (var i = right.length - 2; i >= 0; i--) {
      final prev = right[i + 1];
      final cur = right[i];
      path.quadraticBezierTo(prev.dx, prev.dy, (prev.dx + cur.dx) * 0.5, (prev.dy + cur.dy) * 0.5);
    }
    path.close();

    final fillPaint = Paint()
      ..color = color.withValues(alpha: opacity)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawPath(path, fillPaint);

    // Smooth circular start & end caps
    final first = pts.first;
    final last = pts.last;
    canvas.drawCircle(Offset(_numD(first[0]) * w, _numD(first[1]) * h), math.max(0.55, baseSw * 0.28), fillPaint);
    canvas.drawCircle(Offset(_numD(last[0]) * w, _numD(last[1]) * h), math.max(0.55, baseSw * 0.28), fillPaint);
  }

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
      var color = hexToColor(o['color']?.toString());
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

      if (type == 'pen') {
        final pts = (o['points'] as List?) ?? const [];
        if (pts.length < 2) continue;
        _drawCalligraphicPen(canvas, pts, w, h, sw, color, opacity);
      } else if (type == 'highlighter') {
        final rawPts = (o['points'] as List?) ?? const [];
        final pts = rawPts.where((p) => p is List && p.length >= 2).cast<List>().toList();
        if (pts.length < 2) continue;
        final path = Path();
        final p0 = pts[0];
        var prevX = _numD(p0[0]) * w;
        var prevY = _numD(p0[1]) * h;
        path.moveTo(prevX, prevY);
        for (var i = 1; i < pts.length; i++) {
          final p = pts[i];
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
        final ox = _numD(o['x']) * w;
        final oy = _numD(o['y']) * h;
        final boxW = _numD(o['boxWidth'], 0);
        final maxW = boxW > 0.05 ? math.max(40.0, math.min(w - ox - 4, boxW * w)) : math.max(40.0, w - ox - 4);
        final tp = TextPainter(
          text: TextSpan(
            text: '${o['text'] ?? ''}',
            style: _inkTextStyle(o, color, opacity, fs),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: maxW);
        // Align top edge `y * h` identically to Web CSS `top: (oy * 100)%`
        tp.paint(canvas, Offset(ox, oy));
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
        for (final corner in [bounds.topLeft, bounds.topRight, bounds.bottomLeft, bounds.bottomRight]) {
          canvas.drawCircle(corner, 6.0, fillHandle);
          canvas.drawCircle(corner, 6.0, strokeHandle);
        }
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
/// plus full web-parity contextual selection inspector (recolor, duplicate, width, opacity, rich text).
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

        Widget miniAction(String label, VoidCallback onTap, {bool active = false, FontWeight? weight, FontStyle? style}) =>
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Material(
                color: active ? _on : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: onTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 12,
                        fontWeight: weight ?? FontWeight.w600,
                        fontStyle: style ?? FontStyle.normal,
                        color: _fg,
                      ),
                    ),
                  ),
                ),
              ),
            );

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Docked sublayer: Full Web-Parity Selection Inspector (recolor, duplicate, width/opacity or rich text)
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
                          width: 22,
                          height: 22,
                          margin: const EdgeInsets.symmetric(horizontal: 2.5),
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
                    Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 5), color: _on),
                    if (selected['type'] == 'text') ...[
                      miniAction('Edit', () => editInkTextObject(context, doc!, selected)),
                      miniAction('B', () {
                        doc!.checkpoint();
                        final nextBold = !(selected['bold'] == true || selected['fontWeight'] == 'bold');
                        selected['bold'] = nextBold;
                        selected['fontWeight'] = nextBold ? 'bold' : 'normal';
                        doc!.changed();
                      }, active: selected['bold'] == true || selected['fontWeight'] == 'bold', weight: FontWeight.w800),
                      miniAction('I', () {
                        doc!.checkpoint();
                        final nextItalic = !(selected['italic'] == true || selected['fontStyle'] == 'italic');
                        selected['italic'] = nextItalic;
                        selected['fontStyle'] = nextItalic ? 'italic' : 'normal';
                        doc!.changed();
                      }, active: selected['italic'] == true || selected['fontStyle'] == 'italic', style: FontStyle.italic),
                      miniAction(
                        kInkTextFonts.firstWhere((e) => e.$1 == '${selected['font'] ?? selected['fontFamily'] ?? 'sans'}', orElse: () => kInkTextFonts.first).$2,
                        () {
                          doc!.checkpoint();
                          final curKey = '${selected['font'] ?? selected['fontFamily'] ?? 'sans'}';
                          final curIdx = kInkTextFonts.indexWhere((e) => e.$1 == curKey);
                          final nextKey = kInkTextFonts[(curIdx + 1) % kInkTextFonts.length].$1;
                          selected['font'] = nextKey;
                          selected['fontFamily'] = nextKey;
                          doc!.changed();
                        },
                      ),
                    ] else ...[
                      // Vector width − / +
                      miniAction('−', () {
                        doc!.checkpoint();
                        final w = _numD(selected['width'], 0.0042);
                        selected['width'] = double.parse((w * 0.8).clamp(0.0012, 0.05).toStringAsFixed(4));
                        doc!.changed();
                      }),
                      miniAction('+', () {
                        doc!.checkpoint();
                        final w = _numD(selected['width'], 0.0042);
                        selected['width'] = double.parse((w * 1.25).clamp(0.0012, 0.05).toStringAsFixed(4));
                        doc!.changed();
                      }),
                      // Opacity cycle (100% -> 65% -> 35%)
                      miniAction(
                        '${(_numD(selected['opacity'], 1.0) * 100).round()}%',
                        () {
                          doc!.checkpoint();
                          final cur = _numD(selected['opacity'], 1.0);
                          selected['opacity'] = cur > 0.8 ? 0.65 : (cur > 0.48 ? 0.35 : 1.0);
                          doc!.changed();
                        },
                      ),
                    ],
                    Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 5), color: _on),
                    Tooltip(
                      message: 'Duplicate',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: doc!.duplicateSelected,
                        child: const SizedBox(
                          width: 34,
                          height: 34,
                          child: Icon(Icons.copy_rounded, size: 17, color: _fg),
                        ),
                      ),
                    ),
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
                            tools.stylusOnly ? 'Stylus only (finger scrolls)' : 'Finger draws (smart palm guard on)',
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
