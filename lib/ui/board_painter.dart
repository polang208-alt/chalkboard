import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../engine/board_engine.dart';
import 'board_surface.dart';
import 'board_tone.dart';
import 'eraser_cursor.dart';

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
      // 实物毡面板擦光标：替代原来的透明圆，随手指/触控笔移动。
      paintEraserCursor(canvas, cur, er);
    }
  }

  @override
  bool shouldRepaint(covariant BoardPainter oldDelegate) =>
      oldDelegate.engine != engine;
}

/// 黑板底：随黑板色切换的底色 + 磨砂云斑/粉笔灰痕 + 暗角。
/// 监听 [boardTone]；底色变化会立即重绘。
class BackgroundPainter extends CustomPainter {
  BackgroundPainter({this.tone}) : super(repaint: tone == null ? boardTone : null);

  final BoardTone? tone;

  @override
  void paint(ui.Canvas canvas, ui.Size size) {
    paintBoardSurface(canvas, size, tone ?? boardTone.value);
  }

  @override
  bool shouldRepaint(covariant BackgroundPainter oldDelegate) =>
      oldDelegate.tone != tone;
}
