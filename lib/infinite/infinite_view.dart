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

  /// 双指轻点（呼出/隐藏工具浮层）。web/桌面等价手势是右键。
  final VoidCallback? onTwoFingerTap;

  /// 手势助手（v0.7）：true = 用户正按住 AI 助理钮，
  /// 此时画布上的第一根手指直接进入导航（平移），另一根手指落下可捏合缩放。
  final ValueNotifier<bool>? assistPan;

  /// 助手导航被画布消费（按住按钮 + 画布触点）时回调，
  /// 壳层据此把这次按钮按压判定为手势辅助而非点击（不弹菜单）。
  final VoidCallback? onAssistConsumed;

  const InfiniteView({
    super.key,
    required this.engine,
    required this.style,
    this.onTwoFingerTap,
    this.assistPan,
    this.onAssistConsumed,
  });

  @override
  State<InfiniteView> createState() => _InfiniteViewState();
}

class _PtrTrack {
  final PointerDeviceKind kind;
  ui.Offset pos;
  final ui.Offset downPos;
  final Duration downStamp; // 事件时间戳（单调）
  _PtrTrack(this.kind, this.pos, this.downPos, this.downStamp);
}

class _InfiniteViewState extends State<InfiniteView> {
  // 指针状态机：单指/笔=书写；双指拖动=平移；双指捏合=缩放；双指轻点=呼出工具。
  // 与模式1的翻页手势机平行存在，互不共享状态（解耦规则①）。
  final Map<int, _PtrTrack> _pointers = {};
  bool _navigating = false;
  ui.Offset _navLastCentroid = ui.Offset.zero;
  double _navStartSpan = 0;
  double _navStartScale = 1;
  int? _strokePtr;

  // 双指轻点判定：两指同落（间隔 ≤150ms）· 每指位移 <10pt · 第二指落到全抬 ≤300ms。
  // 期间画布完全不动；导航（平移/缩放）在任一指位移 >12pt 后才武装，
  // 武装瞬间以当前 centroid/span 为基线——画布零跳动。
  bool _tapPair = false;
  Duration? _tapSecondDown;
  final List<double> _tapMoves = [];

  // 手势助手：本次导航由“按住 AI 钮 + 单指”启动。单指即导航，
  // 第二根手指落下时以当时 span/scale 重新基线后支持捏合缩放。
  bool _assistNav = false;

  static const double _tapMaxMove = 10.0;
  static const double _navArmThreshold = 12.0;
  static const int _tapMaxGapMs = 150;
  static const int _tapMaxDurationMs = 300;

  int get _touchCount =>
      _pointers.values.where((p) => p.kind == PointerDeviceKind.touch).length;
  bool get _stylusBusy =>
      _pointers.values.any((p) => p.kind == PointerDeviceKind.stylus);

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
    _pointers[e.pointer] = _PtrTrack(e.kind, e.position, e.position, e.timeStamp);

    if (e.kind == PointerDeviceKind.mouse) {
      if ((e.buttons & kSecondaryButton) != 0) {
        widget.onTwoFingerTap?.call(); // 桌面/web：右键呼出/隐藏工具
        return;
      }
      if (!_navigating && _strokePtr == null) _begin(e);
      return;
    }
    if (e.kind == PointerDeviceKind.stylus) {
      if (!_navigating && _strokePtr == null) _begin(e);
      return;
    }
    if (e.kind != PointerDeviceKind.touch) return;

    // 手势助手优先：按住 AI 钮时，画布上的第一根触点直接进导航（平移）。
    // 双指导航中 / 正在书写 / 笔在写时手掌不劫持。
    final assistArmed = widget.assistPan?.value ?? false;
    if (assistArmed && !_navigating && _strokePtr == null && !_stylusBusy) {
      _assistNav = true;
      _navigating = true;
      _tapPair = false;
      _navLastCentroid = _touchCentroid();
      _navStartSpan = 0; // 单指起步不缩放；第二指落下时重新基线
      _navStartScale = widget.engine.scale;
      widget.onAssistConsumed?.call();
      return;
    }

    if (_navigating || _stylusBusy) return; // 导航中加指 / 笔在写时手掌=忽略

    final touches = _touchCount;
    if (touches == 1) {
      if (_strokePtr == null) _begin(e);
    } else if (touches == 2) {
      if (_strokePtr != null) {
        // 第二指落下：首笔刚起步（<16px）→ 弃笔转双指；已在认真书写 → 手掌，忽略
        final doc = widget.engine.doc;
        if (doc.activeLen < 16.0) {
          doc.cancelActive();
          _strokePtr = null;
        } else {
          return;
        }
      }
      if (_strokePtr == null) {
        // 双指候选：可能是轻点（呼出工具）或拖动/捏合（导航），先不动画布
        final stamps = _pointers.values
            .where((p) => p.kind == PointerDeviceKind.touch)
            .map((p) => p.downStamp)
            .toList()
          ..sort();
        _tapPair = stamps.length == 2 &&
            (stamps.last - stamps.first).inMilliseconds <= _tapMaxGapMs;
        _tapSecondDown = e.timeStamp;
        _tapMoves.clear();
      }
    } else {
      _tapPair = false; // 第三指：取消轻点判定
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
    _tapPair = false;
    _navigating = true;
    _navLastCentroid = _touchCentroid();
    _navStartSpan = math.max(_touchSpan(), 40);
    _navStartScale = widget.engine.scale;
  }

  void _onMove(PointerMoveEvent e) {
    final t = _pointers[e.pointer];
    if (t != null) t.pos = e.position;

    if (_navigating) {
      // 助手导航中途松开 AI 钮 → 立即结束，恢复常态（书写等）
      if (_assistNav && !(widget.assistPan?.value ?? false)) {
        _navigating = false;
        _assistNav = false;
        return;
      }
      if (_touchCount >= 1) {
        final c = _touchCentroid();
        widget.engine.panBy(c - _navLastCentroid); // 内容跟手（panBy 正值=内容右移）
        _navLastCentroid = c;
        if (_touchCount >= 2) {
          final span = _touchSpan();
          if (_navStartSpan <= 8) {
            // 助手单指起步后第二指刚落下：以此刻为缩放基线
            _navStartSpan = math.max(span, 40);
            _navStartScale = widget.engine.scale;
          } else if (_navStartSpan > 8) {
            widget.engine.zoomAt(c, _navStartScale * (span / _navStartSpan));
          }
        }
      }
      return;
    }
    if (e.pointer == _strokePtr) {
      widget.engine.extendStroke(
        widget.engine.camera.toWorld(e.position),
        _pressureOf(e),
      );
      return;
    }
    if (_strokePtr != null) return; // 手掌移动

    // 双指候选期：位移超阈值才武装导航（此刻为基线，画布零跳动）
    if (_touchCount >= 2) {
      var maxMove = 0.0;
      for (final p in _pointers.values) {
        if (p.kind != PointerDeviceKind.touch) continue;
        final d = (p.pos - p.downPos).distance;
        if (d > maxMove) maxMove = d;
      }
      if (maxMove > _navArmThreshold) _startNav();
    }
  }

  void _onUp(PointerEvent e) {
    final t = _pointers.remove(e.pointer);
    if (e.pointer == _strokePtr) {
      widget.engine.endStroke();
      _strokePtr = null;
    }
    if (_navigating && _touchCount < 2) {
      _navigating = false;
      _assistNav = false;
    }

    // 双指轻点判定：全部抬起时核对时长与位移
    if (_tapPair && t != null && t.kind == PointerDeviceKind.touch) {
      _tapMoves.add((e.position - t.downPos).distance);
      if (_touchCount == 0) {
        final second = _tapSecondDown;
        final durMs = second == null
            ? _tapMaxDurationMs + 1
            : (e.timeStamp - second).inMilliseconds;
        if (durMs <= _tapMaxDurationMs && _tapMoves.every((d) => d < _tapMaxMove)) {
          widget.onTwoFingerTap?.call();
        }
        _tapPair = false;
        _tapMoves.clear();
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
        onPointerDown: _onDown,
        onPointerMove: _onMove,
        onPointerUp: _onUp,
        onPointerCancel: _onUp,
        onPointerSignal: _onSignal,
        child: RepaintBoundary(
          child: Stack(
            children: [
              // 石板底（独立层）：世界空间平铺，随相机滑动
              Positioned.fill(
                child: RepaintBoundary(
                  child: ListenableBuilder(
                    listenable: widget.engine,
                    builder: (_, __) => CustomPaint(
                        painter: InfiniteBackgroundPainter(widget.engine)),
                  ),
                ),
              ),
              // 内容层：chunk blit + 矢量兜底 + 活跃笔画 + 板擦光标
              Positioned.fill(
                child: RepaintBoundary(
                  child: ListenableBuilder(
                    listenable: widget.engine,
                    builder: (_, __) => CustomPaint(
                        painter: InfiniteContentPainter(widget.engine)),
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
        final dst = cam.worldToScreen(
            ui.Rect.fromLTWH(x.toDouble(), y.toDouble(), 128, 128));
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

    // 活跃笔画（人类或 AI 正在写的那一笔）：矢量实时重绘。板擦不画（矢量擦除）。
    final a = doc.active;
    if (a != null && !a.style.eraser) {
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
