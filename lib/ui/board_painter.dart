import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../engine/board_engine.dart';
import '../engine/textures.dart';

/// 黑板内容层：位图缓存 + 活跃笔画 + 板擦光标。
/// shouldRepaint 恒 true —— 引擎每次 notify 才会触发 paint，事件频率=帧率。
class BoardPainter extends CustomPainter {
  final BoardEngine engine;

  /// 直接监听引擎：pointer 事件只触发重绘，不重建 widget/painter。
  BoardPainter(this.engine) : super(repaint: engine);

  @override
  void paint(Canvas canvas, Size size) {
    final r = engine.raster;
    if (r != null) {
      canvas.drawImageRect(
        r,
        ui.Rect.fromLTWH(0, 0, r.width.toDouble(), r.height.toDouble()),
        ui.Offset.zero & size,
        ui.Paint()..filterQuality = ui.FilterQuality.low,
      );
    }
    final a = engine.active;
    if (a != null && !a.style.eraser) {
      // 板擦不画笔迹：矢量擦除在手势进行中就已把命中的笔画从文档里拆掉，
      // 画布下一帧就看不到被擦的部分，这里只需要画板擦光标。
      StrokeRenderer.paintStroke(canvas, a, complete: false);
    }
    final cur = engine.eraserCursor;
    if (cur != null) {
      final er = (a?.style.size ?? 44.0) / 2;
      // 擦除范围：淡淡的填充 + 细边，让用户看见「这一圈都会被擦掉」。
      canvas.drawCircle(
        cur,
        er,
        ui.Paint()..color = const ui.Color(0x14FFFFFF),
      );
      canvas.drawCircle(
        cur,
        er,
        ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = const ui.Color(0x80FFFFFF),
      );
    }
  }

  @override
  bool shouldRepaint(covariant BoardPainter oldDelegate) =>
      oldDelegate.engine != engine;
}

/// 黑板底：深绿石板 + 磨砂噪点。const painter + 独立 RepaintBoundary，永不重绘。
class BackgroundPainter extends CustomPainter {
  const BackgroundPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      ui.Offset.zero & size,
      ui.Paint()..color = const ui.Color(0xFF1B2620),
    );
    final tex = ChalkTextures.bgNoise();
    for (var x = 0.0; x < size.width; x += 128) {
      for (var y = 0.0; y < size.height; y += 128) {
        canvas.drawImageRect(
          tex,
          ui.Rect.fromLTWH(0, 0, 128, 128),
          ui.Rect.fromLTWH(x, y, 128, 128),
          ui.Paint()..filterQuality = ui.FilterQuality.none,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant BackgroundPainter oldDelegate) => false;
}
