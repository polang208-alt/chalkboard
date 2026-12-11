import 'dart:ui' as ui;

import 'chalk_dry_renderer.dart';
import 'freehand/perfect_freehand.dart' hide StrokePoint;
import 'stroke.dart';
import 'textures.dart';

/// perfect_freehand 选项 <-> 本项目 StrokeStyle 的桥。
StrokeOptions freehandOptions(
  StrokeStyle s, {
  required bool simulate,
  required bool complete,
}) {
  return StrokeOptions(
    size: s.size,
    thinning: s.thinning,
    smoothing: 0.5,
    streamline: s.streamline,
    simulatePressure: simulate,
    isComplete: complete,
    start: StrokeEndOptions.start(cap: true, taperEnabled: false),
    end: StrokeEndOptions.end(cap: true, taperEnabled: false),
  );
}

/// 把轮廓点串成闭合多边形 Path。
ui.Path outlineToPath(List<ui.Offset> pts) {
  final p = ui.Path();
  if (pts.isEmpty) return p;
  p.moveTo(pts.first.dx, pts.first.dy);
  for (var i = 1; i < pts.length; i++) {
    p.lineTo(pts[i].dx, pts[i].dy);
  }
  p.close();
  return p;
}

/// 笔画渲染器（纯函数，世界坐标）：按 `stroke.style.brush` 分派到具体笔刷。
///
/// 板擦不在此渲染——矢量擦除下板擦笔迹永不入文档（见 BoardDocument.endStroke）。
/// 同一段代码服务所有调用方（实时笔画 / 模式1全量烘焙 / 模式2分块烘焙 / 基准），
/// 保证各路径像素级一致——这就是模式1/2共享的全部渲染知识。
class StrokeRenderer {
  static void paintStroke(ui.Canvas canvas, Stroke stroke, {bool complete = false}) {
    final style = stroke.style;
    if (stroke.points.isEmpty) return;
    if (style.eraser) return; // 矢量擦除：无擦除笔迹可画（不依赖任何混合模式）

    switch (style.brush) {
      case BrushKind.chalk:
        _paintClassic(canvas, stroke, complete: complete);
      case BrushKind.chalkDry:
        ChalkDryRenderer.paint(canvas, stroke, complete: complete);
    }
  }

  /// 经典粉笔：实心底 + 颗粒 shader 两遍。
  static void _paintClassic(ui.Canvas canvas, Stroke stroke,
      {required bool complete}) {
    final style = stroke.style;

    if (stroke.points.length < 2) {
      // 单点（点一下）：画个粉笔点。
      final p = stroke.points.first;
      final r = style.size * 0.38;
      canvas.drawCircle(p.pos, r, ui.Paint()..color = style.color.withAlpha(205));
      canvas.drawCircle(
        p.pos,
        r,
        ui.Paint()..shader = ChalkTextures.shaderFor(style.color),
      );
      return;
    }

    final outline = getStroke(
      [
        for (final p in stroke.points)
          PointVector(p.pos.dx, p.pos.dy, p.pressure),
      ],
      options: freehandOptions(
        style,
        simulate: stroke.simulatedPressure,
        complete: complete,
      ),
    );
    final path = outlineToPath(outline);

    // 第一遍：半透明实心底（覆盖度）
    canvas.drawPath(path, ui.Paint()..color = style.color.withAlpha(205));
    // 第二遍：颗粒 shader（粉笔的"沙感"）
    canvas.drawPath(
      path,
      ui.Paint()..shader = ChalkTextures.shaderFor(style.color),
    );
  }
}
