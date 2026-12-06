import 'dart:math' as math;
import 'dart:ui' as ui;

import 'latin_extended.dart';
import 'latin_strokes.dart';
import 'math_strokes.dart';

/// 一行誊写文本的位图中心坐标（renderScale 像素空间）与文本。
class LaidLine {
  final String text;
  final double cx;
  final double cy;
  const LaidLine(this.text, this.cx, this.cy);
}

/// 誊写布局几何（纯函数，无 IO/字体依赖）：给定 OCR 行框、原图尺寸与画布
/// 内容世界尺寸，算出统一字号与每行中心坐标。
///
/// 关键设计（真机反馈"行距太大"的修复）：
/// - 字号 = 各行原图行高 × gScale 的中位数（gScale = 内容区与原图的等比适配）。
/// - 行距 = 保留原图各行的相对中心间距（用**同一个** gScale 映射到世界），
///   并设 ~1.12× 字格下限防上下行粘连。
///   旧实现用 `rel × (contentH-170)` 把行按图片高度比例铺满整块画布，宽度受限
///   时纵向被过度拉伸（contentH/h 远大于 gScale），行距虚大到 2–3 倍。
/// - 整块垂直居中，留 ≥40 上边距防裁顶。
class TranscribeLayout {
  final List<LaidLine> laid;
  final double fontSize; // renderScale 像素
  const TranscribeLayout(this.laid, this.fontSize);

  static TranscribeLayout compute({
    required List<(ui.Rect, String)> lines,
    required int w,
    required int h,
    required double contentW,
    required double contentH,
    double renderScale = 2.5,
  }) {
    final gScale = math.min(contentW / w, contentH / h);
    final rw = (contentW * renderScale).round();

    final active = [
      for (final (r, t) in lines)
        if (t.trim().isNotEmpty) (r, t.trim()),
    ];

    // 统一字号：取各行目标行高中位数（黑板最小 100 世界单位）。
    var fontWorld = 100.0;
    if (active.isNotEmpty) {
      final hs = [
        for (final (r, _) in active) math.max(100.0, r.height * gScale)
      ]..sort();
      fontWorld = hs[hs.length ~/ 2];
    }
    var fontSize = fontWorld * renderScale * 0.85;

    double advanceOf(int cp) {
      final math = MathStrokes.advanceEm(cp);
      if (math > 0) return math;
      if (cp >= 0x2E80) return 1.0;
      if (LatinStrokes.isWordSpace(cp)) return 0.34;
      final em = LatinStrokes.advanceEm(cp);
      if (em > 0) return em;
      final ext = LatinExtended.advanceEm(cp);
      return ext > 0 ? ext : 0.5;
    }

    // 最宽行超可用宽度 → 全局缩字号（等宽网格：全宽 1em / 半宽 0.5em）。
    var need = 1.0;
    for (final (r, text) in active) {
      final cx = ((r.left - w / 2) * gScale + contentW / 2) * renderScale;
      var natural = 0.0;
      for (final cp in text.runes) {
        natural += advanceOf(cp);
      }
      need = math.max(need, natural * fontSize / math.max(120.0, rw - cx - 16));
    }
    if (need > 1.0) {
      fontSize = math.max(16.0 * renderScale, fontSize / need);
    }

    // 行中心：保留原图相对间距（×gScale），并设 1.12× 字格下限防粘连。
    final cellWorld = fontSize / renderScale;
    final sorted = [...lines]
      ..sort((a, b) => a.$1.center.dy.compareTo(b.$1.center.dy));
    final offsets = <double>[];
    if (sorted.isNotEmpty) {
      final firstCenter = sorted.first.$1.center.dy;
      var prev = 0.0;
      for (var i = 0; i < sorted.length; i++) {
        var dy = (sorted[i].$1.center.dy - firstCenter) * gScale;
        if (i > 0 && dy - prev < cellWorld * 1.12) {
          dy = prev + cellWorld * 1.12;
        }
        offsets.add(dy);
        prev = dy;
      }
    }
    final blockH = offsets.isEmpty ? 0.0 : offsets.last - offsets.first;
    final topY = math.max(40.0, (contentH - blockH) / 2);

    final laid = <LaidLine>[];
    for (final (r, text) in active) {
      final cx = ((r.left - w / 2) * gScale + contentW / 2) * renderScale;
      final idx = sorted.indexWhere((e) => identical(e.$1, r));
      final cy = (topY + (idx >= 0 ? offsets[idx] : blockH / 2)) * renderScale;
      laid.add(LaidLine(text, cx, cy));
    }
    return TranscribeLayout(laid, fontSize);
  }
}
