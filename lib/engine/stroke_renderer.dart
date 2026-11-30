import 'dart:ui' as ui;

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

/// 笔画渲染器（纯函数，世界坐标）：粉笔 = 实心底 + 颗粒 shader 两遍；板擦 = dstOut。
/// 同一段代码服务所有调用方（实时笔画 / 模式1全量烘焙 / 模式2分块烘焙 / 基准），
/// 保证各路径像素级一致——这就是模式1/2共享的全部渲染知识。
class StrokeRenderer {
  static void paintStroke(ui.Canvas canvas, Stroke stroke, {bool complete = false}) {
    final style = stroke.style;
    if (stroke.points.isEmpty) return;

    if (stroke.points.length < 2) {
      // 单点（点一下）：画个粉笔点/擦个圆。
      final p = stroke.points.first;
      final r = style.size * (style.eraser ? 0.5 : 0.38);
      if (style.eraser) {
        canvas.drawCircle(
          p.pos,
          r,
          ui.Paint()
            ..blendMode = ui.BlendMode.dstOut
            ..color = const ui.Color(0xFF000000),
        );
      } else {
        canvas.drawCircle(p.pos, r, ui.Paint()..color = style.color.withAlpha(150));
        canvas.drawCircle(
          p.pos,
          r,
          ui.Paint()..shader = ChalkTextures.shaderFor(style.color),
        );
      }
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

    if (style.eraser) {
      canvas.drawPath(
        path,
        ui.Paint()
          ..blendMode = ui.BlendMode.dstOut
          ..color = const ui.Color(0xFF000000),
      );
    } else {
      // 第一遍：半透明实心底（覆盖度）
      canvas.drawPath(path, ui.Paint()..color = style.color.withAlpha(140));
      // 第二遍：颗粒 shader（粉笔的"沙感"）
      canvas.drawPath(
        path,
        ui.Paint()..shader = ChalkTextures.shaderFor(style.color),
      );
    }
  }
}
