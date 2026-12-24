import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../ai/stroke_library.dart' show AiStrokeSpec;
import 'downsample.dart';
import 'sketch_edges.dart';
import 'skeleton.dart';
import 'text_strokes.dart';

/// 照片 / 画作 → 粉笔笔画：线稿档的整条管线（纯计算，不碰文档）。
///
/// - [SketchStyle.line]：轮廓线。照片 / 画作用 Canny 边缘检测（先双边滤波去纹理、
///   再剪掉面积过小的碎边）；原图本来就是纸上墨线（手绘稿、钢笔速写）时不能做
///   Canny——每条墨线会被描成两条空心边——改用墨迹掩码直接骨架化成中心线。
/// - [SketchStyle.tone]：XDoG 手绘线条 + 网点明暗（越暗的地方网点越大越密）。
///
/// 先下采样到 [maxSide] 以内（纯 Dart 逐像素循环，大图会卡），线条按整幅图等比放进
/// [maxW]×[maxH]、中心在 [anchor]（保留照片里的构图），统一白粉笔。
/// home 的描摹分流与效果对比工具共用这一份。
///
/// [textBoxes]：OCR 文字框（原图坐标，可空）。图文页（杂志页、海报、带图笔记）里
/// 文字不描线、不铺网点：掩码里把框内像素清零（被框切断留下的碎段再剪一次），
/// 网点只保留框外格点。文字部分由 [sketchTextStrokes] 原位重写后叠加（图文混排）。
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
  List<ui.Rect> textBoxes = const [],
}) {
  final tone = style == SketchStyle.tone;
  final (small, sw, sh) = downsampleRgba(rgba, w, h, maxSide);
  // 文字框换算到下采样坐标，向外放宽一点盖住字形边缘：短边 1%（512 → 5px），至少 2px。
  final boxes = <ui.Rect>[];
  if (textBoxes.isNotEmpty && sw > 0 && sh > 0) {
    final sx = sw / w, sy = sh / h;
    final pad = math.max(2.0, math.min(sw, sh) * 0.01);
    for (final t in textBoxes) {
      if (!t.isFinite || t.width <= 0 || t.height <= 0) continue;
      boxes.add(ui.Rect.fromLTRB(t.left * sx, t.top * sy, t.right * sx, t.bottom * sy)
          .inflate(pad));
    }
  }
  final inkLines = !tone && looksInkLines(small, sw, sh);
  // 照片直接求边缘会满屏毛发 / 布纹 / 树叶的碎线：先双边滤波（保边、压纹理），
  // 再剪掉面积不到整图 0.03% 的孤立碎边——成形的轮廓远大于这个数。
  final minArea = math.max(8, (sw * sh * 0.0003).round());
  var mask = tone
      ? xdogLineMask(small, sw, sh,
          sigma: 2.0, denoise: true, minArea: minArea)
      : inkLines
          ? inkLineMask(small, sw, sh)
          : sketchEdgeMask(small, sw, sh, denoise: true, minArea: minArea);
  if (boxes.isNotEmpty) {
    mask = dropSmallMaskComponents(
        maskOutRects(mask, sw, sh, boxes), sw, sh, minArea);
  }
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
    for (final d in screentoneDots(small, sw, sh,
        maxDots: maxDots, exclude: boxes)) {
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

/// 图文混排的文字部分：把 OCR 文字行原位重写成誊写粉笔字（世界坐标）。
///
/// 坐标映射与 [sketchStrokes] 的骨架 / 网点完全一致（整幅图等比放进 maxW×maxH、
/// 中心在 anchor；下采样尺寸取 `downsampleSize`，与实际下采样同口径），文字正好
/// 落在被剔除的 OCR 框里。每行按自己的框定字号（`TextStrokes.layoutInBoxes`）；
/// 返回的 [TextLayoutResult.lineCount] 是实际写出来的行数——整行画不出、过半
/// 字符未收录或与已写行重叠的留白。字形数据是否加载由 `hanziLoaded` /
/// `japaneseLoaded` 传入。
TextLayoutResult sketchTextStrokes(
  int w,
  int h,
  List<(ui.Rect, String)> textLines, {
  required ui.Offset anchor,
  required double maxW,
  required double maxH,
  int maxSide = 768,
  required bool hanziLoaded,
  bool japaneseLoaded = false,
  ui.Color? color,
}) {
  final boxes = <(ui.Rect, String)>[];
  if (textLines.isNotEmpty && w > 0 && h > 0) {
    final (sw, sh) = downsampleSize(w, h, maxSide);
    if (sw > 0 && sh > 0) {
      final scale = math.min(maxW / sw, maxH / sh).clamp(0.01, 8.0);
      final sx = sw / w, sy = sh / h;
      for (final (r, text) in textLines) {
        if (!r.isFinite || r.width <= 0 || r.height <= 0) continue;
        final left = anchor.dx + (r.left * sx - sw / 2) * scale;
        final top = anchor.dy + (r.top * sy - sh / 2) * scale;
        final right = anchor.dx + (r.right * sx - sw / 2) * scale;
        final bottom = anchor.dy + (r.bottom * sy - sh / 2) * scale;
        boxes.add((ui.Rect.fromLTRB(left, top, right, bottom), text));
      }
    }
  }
  return TextStrokes.layoutInBoxes(
    boxes: boxes,
    color: color ?? SkeletonTrace.palette.first,
    hanziLoaded: hanziLoaded,
    japaneseLoaded: japaneseLoaded,
  );
}
