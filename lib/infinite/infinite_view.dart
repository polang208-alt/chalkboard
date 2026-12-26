import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../engine/stroke.dart';
import '../engine/stroke_renderer.dart';
import '../engine/textures.dart';
import '../ui/board_surface.dart';
import '../ui/board_tone.dart';
import '../ui/chalk_dust.dart';
import '../ui/eraser_cursor.dart';
import '../ui/gestures/pointer_arbiter.dart';
import 'chunk_cache.dart';
import 'infinite_engine.dart';

class InfiniteView extends StatefulWidget {
  final InfiniteEngine engine;
  final StrokeStyle style; // 当前工具样式（壳层持有，切换工具由壳层重建传入）

  /// 手势助手（v0.7）：true = 用户正按住专注把手，
  /// 此时画布上的第一根手指直接进入导航（平移），另一根手指落下可捏合缩放。
  final ValueNotifier<bool>? assistPan;

  /// 助手导航被画布消费（按住把手 + 画布触点）时回调，
  /// 壳层据此把这次把手按压判定为手势辅助而非点击（不退出专注）。
  final VoidCallback? onAssistConsumed;

  const InfiniteView({
    super.key,
    required this.engine,
    required this.style,
    this.assistPan,
    this.onAssistConsumed,
  });

  @override
  State<InfiniteView> createState() => _InfiniteViewState();
}

class _InfiniteViewState extends State<InfiniteView> {
  ui.Offset _navLastCentroid = ui.Offset.zero;
  double _navStartSpan = 0;
  double _navStartScale = 1;

  // 导航（平移/缩放）在任一指位移 >12pt 后才武装，武装瞬间以当前
  // centroid/span 为基线——画布零跳动。判定本身在 [PointerArbiter] 里，
  // 与板组共用一份（解耦规则①：两套导航动作各自独立，判定不重复）。
  static const double _navArmThreshold = 12.0;

  late final PointerArbiter _arbiter = PointerArbiter(
    navArmThreshold: _navArmThreshold,
    onStrokeBegin: _begin,
    onStrokeExtend: (e) => widget.engine.extendStroke(
      widget.engine.camera.toWorld(e.position),
      _pressureOf(e),
    ),
    onStrokeEnd: () => widget.engine.endStroke(),
    onStrokeCancel: () => widget.engine.doc.cancelActive(),
    onNavStart: (_, assist) {
      _navLastCentroid = _arbiter.touchCentroid;
      // 助手单指起步不缩放；第二指落下时重新基线。
      _navStartSpan = assist ? 0 : math.max(_arbiter.touchSpan, 40);
      _navStartScale = widget.engine.scale;
    },
    onNavUpdate: _applyNav,
    onNavEnd: () {},
    assistArmed: () => widget.assistPan?.value ?? false,
    onAssistDown: (_) {
      widget.onAssistConsumed?.call();
      _arbiter.startNavigation(assist: true);
      return true;
    },
    onAssistMove: (_) {
      // 助手导航中途松开把手 → 立即结束，恢复常态（书写等）。
      if (!(widget.assistPan?.value ?? false)) {
        _arbiter.endNavigation();
        return;
      }
      _applyNav(_arbiter.touchCentroid, _arbiter.touchSpan);
    },
    // 粉笔延迟落笔（双指歧义只出现在它身上）；板擦要「落点即擦」不能延迟。
    canDeferStroke: () => !widget.style.eraser,
  );

  double _pressureOf(PointerEvent e) {
    if (e.kind == PointerDeviceKind.stylus) {
      return e.pressure <= 0 ? 0.5 : e.pressure.clamp(0.08, 1.0).toDouble();
    }
    return 0.5; // 手指/鼠标：freehand 用速度模拟
  }

  void _begin(PointerEvent e) {
    widget.engine.beginStroke(
      widget.engine.camera.toWorld(e.position),
      _pressureOf(e),
      widget.style,
      simulatedPressure: e.kind != PointerDeviceKind.stylus,
    );
  }

  /// 导航的一次更新：内容跟手 + 双指捏合缩放。
  void _applyNav(ui.Offset c, double span) {
    if (_arbiter.touchCount < 1) return;
    widget.engine.panBy(c - _navLastCentroid); // 内容跟手（panBy 正值=内容右移）
    _navLastCentroid = c;
    if (_arbiter.touchCount >= 2) {
      if (_navStartSpan <= 8) {
        // 助手单指起步后第二指刚落下：以此刻为缩放基线
        _navStartSpan = math.max(span, 40);
        _navStartScale = widget.engine.scale;
      } else {
        widget.engine.zoomAt(c, _navStartScale * (span / _navStartSpan));
      }
    }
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
      widget.engine.setViewport(
          cons.biggest, math.min(MediaQuery.devicePixelRatioOf(context), 2.0));
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _arbiter.down,
        onPointerMove: _arbiter.move,
        onPointerUp: _arbiter.up,
        onPointerCancel: _arbiter.up,
        onPointerSignal: _onSignal,
        child: RepaintBoundary(
          child: Stack(
            children: [
              // 石板底（独立层）：世界空间平铺，随相机滑动
              Positioned.fill(
                child: RepaintBoundary(
                  // painter 直接监听引擎，平移/书写时零 widget 重建。
                  child: CustomPaint(
                      painter: InfiniteBackgroundPainter(widget.engine)),
                ),
              ),
              // 内容层：chunk blit + 矢量兜底 + 活跃笔画 + 板擦光标
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(
                      painter: InfiniteContentPainter(widget.engine)),
                ),
              ),
              // 粉笔屑：独立动画与重绘层，不拖累内容层。
              Positioned.fill(
                child: ChalkDustOverlay(
                  engine: widget.engine,
                  readActive: () => widget.engine.doc.active,
                  toScreen: widget.engine.camera.toScreen,
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}

/// 无限石板底：当前黑板色的纹理按世界 256 网格平铺（不随平移"游动"），
/// 暗角与上光留在屏幕上。
class InfiniteBackgroundPainter extends CustomPainter {
  final InfiniteEngine engine;
  InfiniteBackgroundPainter(this.engine)
      : super(repaint: Listenable.merge([engine, boardTone]));

  @override
  void paint(Canvas canvas, Size size) {
    final cam = engine.camera;
    final tone = boardTone.value;
    canvas.drawRect(
        Offset.zero & size, Paint()..color = tone.base);
    final vw = cam.visibleWorld(size);
    const ts = ChalkTextures.boardTileExtent;
    // 缩得很小时，256 世界单位的纹理块会变成上千次 drawImageRect；
    // 此时颗粒已不可辨，直接保留纯色底与暗角。
    final cols = ((vw.right - vw.left) / ts).ceil();
    final rows = ((vw.bottom - vw.top) / ts).ceil();
    if (cols * rows <= 260) {
      final tex =
          ChalkTextures.boardTexture(tone.base, seed: tone.textureSeed);
      const src = ui.Rect.fromLTWH(0, 0, ts, ts);
      final paint = Paint()..filterQuality = FilterQuality.low;
      for (var x = (vw.left / ts).floor() * ts; x < vw.right; x += ts) {
        for (var y = (vw.top / ts).floor() * ts; y < vw.bottom; y += ts) {
          final dst = cam.worldToScreen(
              ui.Rect.fromLTWH(x.toDouble(), y.toDouble(), ts, ts));
          canvas.drawImageRect(tex, src, dst, paint);
        }
      }
    }
    paintBoardVignette(canvas, size, tone);
  }

  @override
  bool shouldRepaint(covariant InfiniteBackgroundPainter oldDelegate) =>
      oldDelegate.engine != engine;
}

/// 内容层：可见 chunk（缓存 blit / 预算外矢量兜底）+ 活跃笔画（含板擦实时预览）。
class InfiniteContentPainter extends CustomPainter {
  final InfiniteEngine engine;
  InfiniteContentPainter(this.engine) : super(repaint: engine);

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

    // 活跃笔画（人类或 AI 正在写的那一笔）：矢量实时重绘。
    // 板擦不画：矢量擦除在手势进行中就已把命中的笔画从文档里拆掉。
    final a = doc.active;
    if (a != null && !a.style.eraser) {
      canvas.save();
      applyCamera();
      StrokeRenderer.paintStroke(canvas, a, complete: false);
      canvas.restore();
    }

    // 板擦光标：实物毡面板擦，随相机缩放同步大小。
    final cur = doc.eraserCursor;
    if (cur != null) {
      final sp = cam.toScreen(cur);
      final r = (a?.style.size ?? 44.0) * cam.scale / 2;
      paintEraserCursor(canvas, sp, r);
    }
  }

  @override
  bool shouldRepaint(covariant InfiniteContentPainter oldDelegate) =>
      oldDelegate.engine != engine;
}
