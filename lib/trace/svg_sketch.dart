import 'dart:math' as math;
import 'dart:ui' as ui;

import '../ai/stroke_library.dart' show AiStrokeSpec;
import 'svg_path.dart';

/// 模型给的 SVG path（`d` 字符串）→ 可写入文档的粉笔笔画。
///
/// 与 [SvgToStrokes]（vtracer 的完整 `<svg>` 文档 → 描摹）分开：
/// 这里只接收 path 数据，等比放进目标框（rect），颜色与笔宽由动作指定。
/// 模型不输出笔画点，只出矢量轮廓；采样、压感、笔宽都在本地。
class SvgSketchResult {
  final List<AiStrokeSpec> strokes;

  /// 实际落笔的世界包围盒（等比适配后可能小于 target）。
  final ui.Rect bounds;
  final int subpaths;
  final List<String> warnings;

  const SvgSketchResult({
    required this.strokes,
    required this.bounds,
    required this.subpaths,
    this.warnings = const [],
  });

  bool get isEmpty => strokes.isEmpty;
}

class SvgSketch {
  SvgSketch._();

  static const int maxChars = 8192;
  static const int maxSubpaths = 64;
  static const int maxPoints = 4000;

  /// 缩放后短于这个长度（世界单位）的子路径视为噪点。
  static const double minWorldLength = 4.0;

  /// 笔宽：目标短边的 1.3%，与 Quick Draw 的粉笔口径一致。
  static double strokeSizeFor(double side) =>
      (side * 0.013).clamp(2.0, 6.0);

  static SvgSketchResult toSpecs(
    String d, {
    required ui.Rect target,
    required ui.Color color,
    required double strokeSize,
    double sampleStep = 3.0,
    int maxSubpaths = SvgSketch.maxSubpaths,
    int maxPoints = SvgSketch.maxPoints,
  }) {
    final warnings = <String>[];
    var src = d.trim();
    if (src.isEmpty) {
      return SvgSketchResult(
          strokes: const [],
          bounds: target,
          subpaths: 0,
          warnings: const ['SVG 路径为空']);
    }
    if (src.length > maxChars) {
      return SvgSketchResult(
          strokes: const [],
          bounds: target,
          subpaths: 0,
          warnings: const ['SVG 路径超过字符上限，已拒绝（不切半条路径）']);
    }
    // 宽容：模型偶尔会给完整 <svg> 片段（含 <path d="...">），提取所有 d 拼接。
    if (src.contains('<') || src.contains('d="') || src.contains("d='")) {
      final re = RegExp(r'''d\s*=\s*["']([^"']+)["']''');
      final ds = re.allMatches(src).map((m) => m.group(1)!).toList();
      if (ds.isNotEmpty) src = ds.join(' ');
    }
    // 解析器对坏 token 会抛错（RangeError 等）：模型输出不可信，这里兜住。
    List<PathPolyline> parsed;
    try {
      parsed = SvgPathParser.parse(src, sampleStep: sampleStep);
    } catch (_) {
      return SvgSketchResult(
          strokes: const [],
          bounds: target,
          subpaths: 0,
          warnings: [...warnings, 'SVG 路径解析失败（语法可能不合法）']);
    }
    if (parsed.isEmpty) {
      return SvgSketchResult(
          strokes: const [],
          bounds: target,
          subpaths: 0,
          warnings: [...warnings, 'SVG 路径解析为空（语法可能不合法）']);
    }
    var subpaths = parsed;
    if (subpaths.length > maxSubpaths) {
      subpaths = subpaths.sublist(0, maxSubpaths);
      warnings.add('子路径超过 $maxSubpaths 条，多余的已忽略');
    }

    // 整体包围盒（path 坐标）。
    var lo = const ui.Offset(double.infinity, double.infinity);
    var hi = const ui.Offset(double.negativeInfinity, double.negativeInfinity);
    for (final pl in subpaths) {
      for (final p in pl.points) {
        lo = ui.Offset(math.min(lo.dx, p.dx), math.min(lo.dy, p.dy));
        hi = ui.Offset(math.max(hi.dx, p.dx), math.max(hi.dy, p.dy));
      }
    }
    final w = hi.dx - lo.dx;
    final h = hi.dy - lo.dy;
    if (!w.isFinite || !h.isFinite || (w <= 1e-6 && h <= 1e-6)) {
      return SvgSketchResult(
          strokes: const [],
          bounds: target,
          subpaths: 0,
          warnings: [...warnings, 'SVG 路径没有有效坐标']);
    }
    final srcCenter = ui.Offset((lo.dx + hi.dx) / 2, (lo.dy + hi.dy) / 2);
    final scale = math.min(target.width / math.max(w, 1e-6),
        target.height / math.max(h, 1e-6));
    ui.Offset map(ui.Offset p) => ui.Offset(
          target.center.dx + (p.dx - srcCenter.dx) * scale,
          target.center.dy + (p.dy - srcCenter.dy) * scale,
        );

    final world = <({List<ui.Offset> pts, bool closed})>[];
    var total = 0;
    for (final pl in subpaths) {
      final pts = [for (final p in pl.points) map(p)];
      if (pts.length < 2) continue;
      var len = 0.0;
      for (var i = 1; i < pts.length; i++) {
        len += (pts[i] - pts[i - 1]).distance;
      }
      if (pl.closed && pts.length > 2) len += (pts.first - pts.last).distance;
      if (len < minWorldLength) continue;
      world.add((pts: pts, closed: pl.closed));
      total += pts.length;
    }
    if (world.isEmpty) {
      return SvgSketchResult(
          strokes: const [],
          bounds: target,
          subpaths: subpaths.length,
          warnings: [...warnings, 'SVG 路径缩放后太短，已跳过']);
    }

    // 总点数上限：整体均匀抽稀（保留首尾）。
    final ratio = total > maxPoints ? maxPoints / total : 1.0;
    final specs = <AiStrokeSpec>[];
    var bLo = const ui.Offset(double.infinity, double.infinity);
    var bHi = const ui.Offset(double.negativeInfinity, double.negativeInfinity);
    for (final e in world) {
      var pts = e.pts;
      if (ratio < 1.0) {
        pts = _thin(pts, math.max(2, (pts.length * ratio).round()));
      }
      if (e.closed && pts.length > 2) pts = [...pts, pts.first];
      specs.add(AiStrokeSpec(
        color: color,
        size: strokeSize,
        points: pts,
        pressures: _pressures(pts, e.closed),
      ));
      for (final p in pts) {
        bLo = ui.Offset(math.min(bLo.dx, p.dx), math.min(bLo.dy, p.dy));
        bHi = ui.Offset(math.max(bHi.dx, p.dx), math.max(bHi.dy, p.dy));
      }
    }
    return SvgSketchResult(
      strokes: specs,
      bounds: ui.Rect.fromPoints(bLo, bHi),
      subpaths: subpaths.length,
      warnings: warnings,
    );
  }

  static List<ui.Offset> _thin(List<ui.Offset> pts, int n) {
    if (pts.length <= n || n < 2) return pts;
    final step = (pts.length - 1) / (n - 1);
    return [for (var i = 0; i < n; i++) pts[(i * step).round()]];
  }

  /// 弧长压感：起笔稍轻、行笔饱满、收笔渐收；闭合笔画整圈饱满。
  /// 与 DoodlePath.pressure 同一套口径（值域 0.05~1.0）。
  static List<double> _pressures(List<ui.Offset> pts, bool closed) {
    final n = pts.length;
    if (n < 2) return List<double>.filled(n, 1.0);
    final cum = <double>[0];
    for (var i = 1; i < n; i++) {
      cum.add(cum[i - 1] + (pts[i] - pts[i - 1]).distance);
    }
    final total = cum.last;
    if (total < 1e-9) return List<double>.filled(n, 1.0);
    if (closed) {
      return List<double>.filled(n, 0.97);
    }
    const tz = 0.10;
    final out = <double>[];
    for (var i = 0; i < n; i++) {
      final u = cum[i] / total;
      var head = (u / tz).clamp(0.0, 1.0);
      var tail = ((1 - u) / (tz * 1.35)).clamp(0.0, 1.0);
      head = head * head * (3 - 2 * head);
      tail = tail * tail * (3 - 2 * tail);
      final p = 1.0 + (0.55 - 1.0) * (1 - head) + (0.42 - 1.0) * (1 - tail);
      out.add(p.clamp(0.05, 1.0));
    }
    return out;
  }
}
