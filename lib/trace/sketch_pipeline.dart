import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../ai/stroke_library.dart' show AiStrokeSpec;
import 'downsample.dart';
import 'sketch_edges.dart';
import 'skeleton.dart';

/// 照片 / 画作 → 粉笔笔画：线稿档的整条管线（纯计算，不碰文档）。
///
/// - [SketchStyle.line]：Canny 边缘检测 → 骨架化，轮廓干净利落。
/// - [SketchStyle.tone]：XDoG 手绘线条 + 网点明暗（越暗的地方网点越大越密）。
///
/// 先下采样到 [maxSide] 以内（纯 Dart 逐像素循环，大图会卡），线条按整幅图等比放进
/// [maxW]×[maxH]、中心在 [anchor]（保留照片里的构图），统一白粉笔。
/// home 的描摹分流与效果对比工具共用这一份。
List<AiStrokeSpec> sketchStrokes(
  Uint8List rgba,
  int w,
  int h, {
  required SketchStyle style,
  required ui.Offset anchor,
  required double maxW,
  required double maxH,
  int maxSide = 768,
  int maxDots = 2000,
}) {
  final tone = style == SketchStyle.tone;
  final (small, sw, sh) = downsampleRgba(rgba, w, h, maxSide);
  final mask =
      tone ? xdogLineMask(small, sw, sh) : sketchEdgeMask(small, sw, sh);
  final raw = SkeletonTrace.trace(
    small,
    sw,
    sh,
    anchor: anchor,
    maxW: maxW,
    maxH: maxH,
    inkMask: mask,
    // 线稿里的长直线是画面本身（地平线、边框、楼角），不是格线：不去。
    removeRules: false,
    // 按整幅图等比映射：小物体不会被拉伸到铺满画布。
    fitToFrame: true,
  );
  // 线稿统一用白粉笔：边缘像素是两种颜色的混合，取平均色没有意义。
  final chalk = SkeletonTrace.palette.first;
  final strokes = [
    for (final s in raw)
      AiStrokeSpec(
          color: chalk, size: s.size, points: s.points, pressures: s.pressures),
  ];
  if (tone) {
    // 网点与线条同一套映射；每个网点画成一个小圆圈（7 个点，首尾闭合）。
    final scale = math.min(maxW / sw, maxH / sh).clamp(0.01, 8.0);
    for (final d in screentoneDots(small, sw, sh, maxDots: maxDots)) {
      final r = math.max(d.radius * scale, 0.6);
      final cx = anchor.dx + (d.x - sw / 2) * scale;
      final cy = anchor.dy + (d.y - sh / 2) * scale;
      strokes.add(AiStrokeSpec(
        color: chalk,
        size: 2.4,
        points: [
          for (var i = 0; i <= 6; i++)
            ui.Offset(cx + r * math.cos(i * math.pi / 3),
                cy + r * math.sin(i * math.pi / 3)),
        ],
      ));
    }
  }
  return strokes;
}
