import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/motion.dart';

/// Turns the pages from outside: arrows, a list of bookmarks.
class BookController {
  _BookPagesState? _book;
  void turn(int dir) => _book?._turn(dir);
}

/// Pages as a book: one at a time, or two beside each other. A leaf turns with the finger and curls like paper.
/// Page numbers start at 1. With [two], odd pages lie on the left.
class BookPages extends StatefulWidget {
  final BookController controller;
  final int page, count;
  final bool two;
  final Size size; // of one page
  final Widget Function(BuildContext context, int page) builder;
  final ValueChanged<int> onPage;

  /// The leaf went past the last page (1) or before the first one (-1), onto [beyond].
  final ValueChanged<int> onPast;

  /// What lies past the end in a direction: the title page of the next or previous note. Null when there is nothing.
  final Widget? Function(BuildContext context, int dir) beyond;

  /// Off while a finger draws or a zoomed page is moved around; the controller still turns.
  final bool drag;
  final Color paper;
  const BookPages({
    super.key,
    required this.controller,
    required this.page,
    required this.count,
    required this.two,
    required this.size,
    required this.builder,
    required this.onPage,
    required this.onPast,
    required this.beyond,
    required this.paper,
    this.drag = true,
  });

  @override
  State<BookPages> createState() => _BookPagesState();
}

class _BookPagesState extends State<BookPages> with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(vsync: this); // 0: the leaf lies on the right, 1: turned over
  final Map<int, GlobalKey> _keys = {};
  int _dir = 0; // the way the leaf is going, 0 at rest
  double _from = 0; // where the finger took hold
  ui.Image? _front, _back;
  double _scale = 1;

  int get _step => widget.two ? 2 : 1;
  int get _here => widget.two ? (widget.page - 1) ~/ 2 * 2 + 1 : widget.page;

  @override
  void initState() {
    super.initState();
    widget.controller._book = this;
  }

  @override
  void didUpdateWidget(BookPages old) {
    super.didUpdateWidget(old);
    widget.controller._book = this;
    if (_dir != 0 && (old.two != widget.two || old.size != widget.size || old.count != widget.count || old.page != widget.page || (old.drag && !widget.drag))) {
      _t.stop();
      _rest();
    }
  }

  @override
  void dispose() {
    if (widget.controller._book == this) widget.controller._book = null;
    _t.dispose();
    _front?.dispose();
    _back?.dispose();
    super.dispose();
  }

  void _rest() {
    _dir = 0;
    _front?.dispose();
    _back?.dispose();
    _front = _back = null;
  }

  bool _may(int dir) {
    final to = _here + dir * _step;
    return to >= 1 && to <= widget.count || widget.beyond(context, dir) != null;
  }

  ui.Image? _picture(int page) {
    final box = _keys[page]?.currentContext?.findRenderObject();
    if (box is! RenderRepaintBoundary) return null;
    try {
      return box.toImageSync(pixelRatio: _scale);
    } catch (_) {
      return null; // not painted yet: the page changes without the curl
    }
  }

  /// Lifts the leaf. False when it cannot: no page there, or no picture of it.
  bool _lift(int dir) {
    if (_dir != 0 || !_may(dir)) return false;
    _scale = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.5);
    final low = dir > 0 ? _here : _here - _step; // the spread the leaf leaves from when read forwards
    final front = _picture(widget.two ? low + 1 : low);
    final back = widget.two ? _picture(low + 2) : null;
    if (front == null || widget.two && back == null) {
      front?.dispose();
      back?.dispose();
      return false;
    }
    setState(() {
      _dir = dir;
      _front = front;
      _back = back;
      _t.value = dir > 0 ? 0 : 1;
    });
    return true;
  }

  void _land(int dir) {
    final to = _here + dir * _step;
    if (to < 1 || to > widget.count) {
      widget.onPast(dir); // the leaf stays down until the other note is there
      return;
    }
    setState(_rest);
    widget.onPage(to);
  }

  void _turn(int dir) {
    if (_dir != 0 || !_may(dir)) return;
    if (PPMotion.reduced(context) || !_lift(dir)) {
      _land(dir);
      return;
    }
    _finish(true, 620);
  }

  void _finish(bool over, int ms) {
    final dir = _dir;
    final end = (dir > 0) == over ? 1.0 : 0.0;
    final left = (end - _t.value).abs();
    _t.animateTo(end, duration: Duration(milliseconds: math.max(120, (ms * left).round())), curve: left > .8 ? Curves.easeInOut : Curves.easeOut).then((_) {
      if (!mounted || _dir != dir) return;
      over ? _land(dir) : setState(_rest);
    });
  }

  void _dragStart(DragStartDetails d) {
    if (_dir == 0) _from = d.localPosition.dx;
  }

  void _dragMove(DragUpdateDetails d) {
    if (_t.isAnimating) return;
    final dx = d.localPosition.dx - _from, w = widget.size.width;
    if (_dir == 0) {
      if (PPMotion.reduced(context) || dx.abs() < 4 || !_lift(dx < 0 ? 1 : -1)) return;
    }
    _t.value = _dir > 0 ? (-dx / (2 * w)).clamp(0.0, 1.0) : 1 - (dx / (widget.two ? 2 * w : 1.2 * w)).clamp(0.0, 1.0);
  }

  void _dragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    if (_dir == 0) {
      if (v.abs() > 200) _turn(v < 0 ? 1 : -1); // no curl here: a swipe still turns
      return;
    }
    if (_t.isAnimating) return;
    final gone = _dir > 0 ? _t.value : 1 - _t.value;
    _finish(v * -_dir > 250 || gone > .28 && v * _dir < 250, 520);
  }

  void _tap(TapUpDetails d) {
    final w = widget.size.width * _step, x = d.localPosition.dx;
    if (x < w * .16) _turn(-1);
    if (x > w * .84) _turn(1);
  }

  Widget _page(BuildContext context, int n, {required bool shown}) {
    final Widget child;
    if (n >= 1 && n <= widget.count) {
      child = widget.builder(context, n);
    } else {
      // the title page lies where the leaf comes down; its neighbour is empty
      final next = n > widget.count, title = next ? n == widget.count + 1 : n == 0;
      child = ColoredBox(color: widget.paper, child: title ? widget.beyond(context, next ? 1 : -1) : null);
    }
    return IgnorePointer(
      ignoring: !shown,
      child: ExcludeSemantics(
        excluding: !shown,
        child: RepaintBoundary(key: _keys.putIfAbsent(n, GlobalKey.new), child: SizedBox.fromSize(size: widget.size, child: child)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.size.width, h = widget.size.height, here = _here;
    // Everything a leaf can show is painted, the open pages last
    final under = [for (final dir in const [-1, 1]) if (_may(dir)) for (var i = 0; i < _step; i++) here + dir * _step + i];
    final top = [for (var i = 0; i < _step; i++) here + i];
    if (_dir != 0) {
      final low = _dir > 0 ? here : here - _step, high = low + _step;
      final lying = widget.two ? [low, high + 1] : [high];
      top.removeWhere((n) => !lying.contains(n));
      under
        ..add(here)
        ..addAll([if (widget.two) here + 1])
        ..removeWhere(lying.contains);
      top
        ..clear()
        ..addAll(lying);
    }
    _keys.removeWhere((n, _) => (n - here).abs() > 2 * _step + 1);
    Widget at(int n, bool shown) => Positioned(key: ValueKey(n), left: widget.two && n.isEven ? w : 0, top: 0, width: w, height: h, child: _page(context, n, shown: shown));
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: widget.drag ? _dragStart : null,
      onHorizontalDragUpdate: widget.drag ? _dragMove : null,
      onHorizontalDragEnd: widget.drag ? _dragEnd : null,
      onHorizontalDragCancel: widget.drag && _dir != 0 ? () => _t.isAnimating ? null : _finish(false, 300) : null,
      onTapUp: widget.drag ? _tap : null,
      child: SizedBox(
        width: w * _step,
        height: h,
        child: Stack(clipBehavior: Clip.none, children: [
          for (final n in under) at(n, false),
          for (final n in top) at(n, _dir == 0),
          if (widget.two)
            Positioned(
              left: w - 26,
              top: 0,
              width: 52,
              height: h,
              child: const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0x00000000), Color(0x24000000), Color(0x00000000)])),
                ),
              ),
            ),
          if (_dir != 0 && _front != null)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(painter: LeafPainter(turn: _t, front: _front!, back: _back, scale: _scale, page: widget.size, spine: widget.two ? w : 0, paper: widget.paper)),
              ),
            ),
        ]),
      ),
    );
  }
}

/// The turning leaf, rolled around a cylinder that crosses the page: slanted at first, so a corner lifts, and thin and
/// upright at the end, where the leaf lies flat on the other side.
class LeafPainter extends CustomPainter {
  final Animation<double> turn;
  final ui.Image front;
  final ui.Image? back; // null: the bare back of the front page
  final double scale, spine;
  final Size page;
  final Color paper;
  LeafPainter({required this.turn, required this.front, required this.back, required this.scale, required this.page, required this.spine, required this.paper}) : super(repaint: turn);

  static const int _cols = 44, _rows = 20;

  @override
  void paint(Canvas canvas, Size size) {
    final t = turn.value, w = page.width, h = page.height;
    final slant = .3 * (1 - t), cos = math.cos(slant), sin = math.sin(slant);
    final r = math.max(.01, w * .1 * (1 - t * t * t));
    final fold = (w * cos + h * sin) * (1 - t); // how far from the spine, along the slant, the leaf still lies flat
    final n = (_cols + 1) * (_rows + 1);
    final pos = Float32List(n * 2), tex = Float32List(n * 2), texBack = Float32List(n * 2);
    final frontInk = Int32List(n), backInk = Int32List(n), faint = Int32List(n);
    final along = Float64List(n);
    for (var j = 0, i = 0; j <= _rows; j++) {
      for (var k = 0; k <= _cols; k++, i++) {
        final x = w * k / _cols, y = h * j / _rows;
        final s = x * cos + y * sin, d = s - fold;
        final to = d <= 0 ? s : d < math.pi * r ? fold + r * math.sin(d / r) : fold - (d - math.pi * r);
        along[i] = d;
        pos[2 * i] = spine + x + (to - s) * cos;
        pos[2 * i + 1] = y + (to - s) * sin;
        tex[2 * i] = x * scale;
        tex[2 * i + 1] = y * scale;
        texBack[2 * i] = (w - x) * scale;
        texBack[2 * i + 1] = y * scale;
        final a = (d / r).clamp(0.0, math.pi);
        frontInk[i] = _grey(1 - .3 * math.sin(math.min(a, math.pi / 2)));
        backInk[i] = _grey(1 - .24 * math.sin(math.max(a, math.pi / 2)));
        faint[i] = backInk[i] & 0x00FFFFFF | 0x1C000000;
      }
    }
    final lower = <int>[], upper = <(double, int)>[];
    for (var j = 0; j < _rows; j++) {
      for (var k = 0; k < _cols; k++) {
        final i = j * (_cols + 1) + k;
        final d = (along[i] + along[i + 1] + along[i + _cols + 1] + along[i + _cols + 2]) / 4;
        if (d < math.pi / 2 * r) {
          lower.add(i);
        } else {
          upper.add((d, i));
        }
      }
    }
    upper.sort((a, b) => a.$1.compareTo(b.$1)); // the end of the leaf lies on top
    Uint16List quads(Iterable<int> at) => Uint16List.fromList([
          for (final i in at) ...[i, i + 1, i + _cols + 1, i + 1, i + _cols + 2, i + _cols + 1],
        ]);
    void sheet(Iterable<int> at, Float32List t, Int32List ink, ui.Image? image) {
      if (at.isEmpty) return;
      final paint = Paint()..isAntiAlias = false;
      if (image == null) {
        paint.color = paper;
      } else {
        paint
          ..shader = ui.ImageShader(image, TileMode.clamp, TileMode.clamp, Matrix4.identity().storage)
          ..filterQuality = FilterQuality.medium;
      }
      canvas.drawVertices(ui.Vertices.raw(ui.VertexMode.triangles, pos, textureCoordinates: t, colors: ink, indices: quads(at)), BlendMode.modulate, paint);
    }

    // The shadow the roll throws on the page that comes free
    final fade = math.sin(math.pi * t);
    if (fade > .01) {
      canvas
        ..save()
        ..clipRect(Rect.fromLTWH(spine, 0, w, h));
      final reach = w * .14, o = Offset(spine + (fold + r) * cos, (fold + r) * sin);
      canvas.drawRect(
        Rect.fromLTWH(spine, 0, w, h),
        Paint()
          ..shader = ui.Gradient.linear(o - Offset(cos, sin) * reach * .4, o + Offset(cos, sin) * reach, [Colors.black.withValues(alpha: .3 * fade), Colors.transparent]),
      );
      canvas.restore();
    }
    sheet(lower, tex, frontInk, front);
    if (upper.isEmpty) return;
    // and the one under the part that is already over
    final edge = <Offset>[];
    void add(int i) {
      if (along[i] >= math.pi / 2 * r) edge.add(Offset(pos[2 * i], pos[2 * i + 1]));
    }

    for (var k = 0; k <= _cols; k++) {
      add(k);
    }
    for (var j = 1; j <= _rows; j++) {
      add(j * (_cols + 1) + _cols);
    }
    for (var k = _cols - 1; k >= 0; k--) {
      add(_rows * (_cols + 1) + k);
    }
    if (edge.length > 2 && fade > .01) canvas.drawShadow(Path()..addPolygon(edge, true), Colors.black, 7 * fade, false);
    final over = [for (final u in upper) u.$2];
    if (back != null) {
      sheet(over, texBack, backInk, back);
    } else {
      sheet(over, tex, backInk, null);
      sheet(over, tex, faint, front); // the print shows through a little
    }
  }

  static int _grey(double v) {
    final g = (255 * v).round().clamp(0, 255);
    return 0xFF000000 | g << 16 | g << 8 | g;
  }

  @override
  bool shouldRepaint(LeafPainter old) =>
      old.front != front || old.back != back || old.page != page || old.paper != paper || old.spine != spine || old.scale != scale;
}
