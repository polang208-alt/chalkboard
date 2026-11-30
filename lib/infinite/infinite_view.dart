import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../engine/stroke.dart';
import '../engine/stroke_renderer.dart';
import '../engine/textures.dart';
import 'chunk_cache.dart';
import 'infinite_engine.dart';

class InfiniteView extends StatefulWidget {
  final InfiniteEngine engine;
  final StrokeStyle style; // 当前工具样式（壳层持有，切换工具由壳层重建传入）

  const InfiniteView({super.key, required this.engine, required this.style});

  @override
  State<InfiniteView> createState() => _InfiniteViewState();
}

class _PtrTrack {
  final PointerDeviceKind kind;
  ui.Offset pos;
  _PtrTrack(this.kind, this.pos);
}

class _InfiniteViewState extends State<InfiniteView> {
  // 指针状态机：单指/笔=书写；双指=平移+捏合缩放；笔书写时手掌=忽略。
  // 与模式1的翻页手势机平行存在，互不共享状态（解耦规则①）。
  final Map<int, _PtrTrack> _pointers = {};
  bool _navigating = false;
  ui.Offset _navLastCentroid = ui.Offset.zero;
  double _navStartSpan = 0;
  double _navStartScale = 1;
  int? _strokePtr;

  int get _touchCount =>
      _pointers.values.where((p) => p.kind == PointerDeviceKind.touch).length;

  double _pressureOf(PointerEvent e) {
    if (e.kind == PointerDeviceKind.stylus) {
      return e.pressure <= 0 ? 0.5 : e.pressure.clamp(0.08, 1.0).toDouble();
    }
    return 0.5; // 手指/鼠标：freehand 用速度模拟
  }

  void _begin(PointerEvent e) {
    _strokePtr = e.pointer;
    widget.engine.beginStroke(
      widget.engine.camera.toWorld(e.position),
      _pressureOf(e),
      widget.style,
      simulatedPressure: e.kind != PointerDeviceKind.stylus,
    );
  }

  void _onDown(PointerDownEvent e) {
    _pointers[e.pointer] = _PtrTrack(e.kind, e.position);

    if (e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.mouse) {
      if (!_navigating && _strokePtr == null) _begin(e);
      return;
    }
    if (e.kind != PointerDeviceKind.touch) return;
    if (_navigating) return; // 导航中加指：只更新 centroid/span

    if (_touchCount == 1) {
      if (_strokePtr == null) _begin(e);
    } else if (_touchCount >= 2) {
      // 第二根手指落下：首笔刚起步（<16px）视为想导航，弃笔转导航；
      // 已在认真书写则当手掌误触，忽略。
      final doc = widget.engine.doc;
      final tentative = _strokePtr != null && doc.activeLen < 16.0;
      if (tentative) {
        doc.cancelActive();
        _strokePtr = null;
      }
      if (_strokePtr == null) _startNav();
    }
  }

  ui.Offset _touchCentroid() {
    var x = 0.0, y = 0.0, n = 0;
    for (final p in _pointers.values) {
      if (p.kind != PointerDeviceKind.touch) continue;
      x += p.pos.dx;
      y += p.pos.dy;
      n++;
    }
    return n == 0 ? ui.Offset.zero : ui.Offset(x / n, y / n);
  }

  double _touchSpan() {
    final pts = _pointers.values
        .where((p) => p.kind == PointerDeviceKind.touch)
        .map((p) => p.pos)
        .toList();
    if (pts.length < 2) return 0;
    return (pts[0] - pts[1]).distance;
  }

  void _startNav() {
    _navigating = true;
    _navLastCentroid = _touchCentroid();
    _navStartSpan = math.max(_touchSpan(), 40);
    _navStartScale = widget.engine.scale;
  }

  void _onMove(PointerMoveEvent e) {
    final t = _pointers[e.pointer];
    if (t != null) t.pos = e.position;

    if (_navigating) {
      if (_touchCount >= 2) {
        final c = _touchCentroid();
        widget.engine.panBy(_navLastCentroid - c); // 内容跟手
        _navLastCentroid = c;
        final span = _touchSpan();
        if (_navStartSpan > 8) {
          widget.engine.zoomAt(c, _navStartScale * (span / _navStartSpan));
        }
      }
      return;
    }
    if (e.pointer == _strokePtr) {
      widget.engine.extendStroke(
        widget.engine.camera.toWorld(e.position),
        _pressureOf(e),
      );
    }
  }

  void _onUp(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (e.pointer == _strokePtr) {
      widget.engine.endStroke();
      _strokePtr = null;
    }
    if (_navigating && _touchCount < 2) _navigating = false;
  }

  void _onSignal(PointerSignalEvent e) {
    // 桌面/web：滚轮缩放（web 预览没有双指手势，这是主要缩放入口）
    if (e is PointerScrollEvent) {
      final target = widget.engine.scale * (1 - e.scrollDelta.dy / 600);
      widget.engine.zoomAt(e.position, target);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, cons) {
      widget.engine.setViewport(cons.biggest, math.min(MediaQuery.devicePixelRatioOf(context), 2.0));
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _onDown,
        onPointerMove: _onMove,
        onPointerUp: _onUp,
        onPointerCancel: _onUp,
        onPointerSignal: _onSignal,
        child: RepaintBoundary(
          child: Stack(
            children: [
              // 石板底（独立层）：世界空间平铺，随相机滑动；板擦 dstOut 不影响它
              Positioned.fill(
                child: RepaintBoundary(
                  child: ListenableBuilder(
                    listenable: widget.engine,
                    builder: (_, __) =>
                        CustomPaint(painter: InfiniteBackgroundPainter(widget.engine)),
                  ),
                ),
              ),
              // 内容层：chunk blit + 矢量兜底 + 活跃笔画 + 板擦光标
              Positioned.fill(
                child: RepaintBoundary(
                  child: ListenableBuilder(
                    listenable: widget.engine,
                    builder: (_, __) =>
                        CustomPaint(painter: InfiniteContentPainter(widget.engine)),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}

/// 无限石板底：深绿 + 磨砂噪点按世界 128 网格平铺（不随平移"游动"）。
class InfiniteBackgroundPainter extends CustomPainter {
  final InfiniteEngine engine;
  InfiniteBackgroundPainter(this.engine);

  @override
  void paint(Canvas canvas, Size size) {
    final cam = engine.camera;
    canvas.drawRect(Offset.zero & size, Paint()..color = const ui.Color(0xFF26382F));
    final vw = cam.visibleWorld(size);
    final tex = ChalkTextures.bgNoise();
    final src = const ui.Rect.fromLTWH(0, 0, 128, 128);
    final paint = Paint()..filterQuality = ui.FilterQuality.none;
    for (var x = (vw.left / 128).floor() * 128; x < vw.right; x += 128) {
      for (var y = (vw.top / 128).floor() * 128; y < vw.bottom; y += 128) {
        final dst = cam.worldToScreen(ui.Rect.fromLTWH(x.toDouble(), y.toDouble(), 128, 128));
        canvas.drawImageRect(tex, src, dst, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant InfiniteBackgroundPainter oldDelegate) => true;
}

/// 内容层：可见 chunk（缓存 blit / 预算外矢量兜底）+ 活跃笔画（含板擦实时预览）。
class InfiniteContentPainter extends CustomPainter {
  final InfiniteEngine engine;
  InfiniteContentPainter(this.engine);

  @override
  void paint(Canvas canvas, Size size) {
    final cam = engine.camera;
    final cache = engine.cache;
    final doc = engine.doc;

    void applyCamera() {
      canvas.scale(cam.scale);
      canvas.translate(-cam.pan.dx, -cam.pan.dy);
    }

    if (cache != null) {
      cache.resetFrameBudget(2);
      final bucket = ChunkCache.zoomBucket(cam.scale);
      for (final (cx, cy) in engine.visibleChunkCoords()) {
        final worldRect = cache.chunkWorldRect(cx, cy);
        final img = cache.acquire(cx, cy, bucket);
        if (img != null) {
          canvas.drawImageRect(
            img,
            ui.Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            cam.worldToScreen(worldRect),
            Paint()..filterQuality = ui.FilterQuality.low,
          );
        } else {
          // 渲染预算耗尽：该 chunk 矢量兜底（按 chunk 裁剪，避免跨界重复绘制）
          final screenRect = cam.worldToScreen(worldRect);
          canvas.save();
          canvas.clipRect(screenRect);
          applyCamera();
          for (final s in doc.strokesIn(worldRect)) {
            StrokeRenderer.paintStroke(canvas, s, complete: true);
          }
          canvas.restore();
        }
      }
    }

    // 活跃笔画（人类或 AI 正在写的那一笔）：矢量实时重绘
    final a = doc.active;
    if (a != null) {
      canvas.save();
      applyCamera();
      StrokeRenderer.paintStroke(canvas, a, complete: false);
      canvas.restore();
    }

    // 板擦光标
    final cur = doc.eraserCursor;
    if (cur != null) {
      final sp = cam.toScreen(cur);
      canvas.drawCircle(
        sp,
        (a?.style.size ?? 44.0) * cam.scale / 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = const ui.Color(0x80FFFFFF),
      );
    }
  }

  @override
  bool shouldRepaint(covariant InfiniteContentPainter oldDelegate) => true;
}
