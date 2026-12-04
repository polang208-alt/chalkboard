import 'dart:ui' as ui;

import '../ai/stroke_library.dart' show AiStrokeSpec;
import 'svg_path.dart';

/// 一条 SVG 描摹结果：换算到世界坐标、可直接逐笔写入文档。
class SvgTraceResult {
  final List<AiStrokeSpec> strokes;
  final ui.Rect placedBounds;
  final int pathCount; // SVG 内 path 总数（含被过滤的）
  final String modeLabel;

  /// 空结果的人话原因（如原生端彩色图「暂仅支持 web」）；
  /// null = 普通未识别（走调用方默认文案）。
  final String? emptyHint;
  SvgTraceResult(this.strokes, this.placedBounds, this.pathCount,
      {this.modeLabel = '图片模式', this.emptyHint});
}

/// vtracer 输出的 SVG → 粉笔笔画。
///
/// 策略：色块堆叠模式下直接把每个色块的轮廓描成粉笔线（黑板线稿风）；
/// 面积过小的色块跳过；颜色吸附到粉笔色板；整体缩放置入目标框。
class SvgToStrokes {
  /// 粉笔色板（与 home 的 _chalkPresets 保持一致）。
  static const palette = <ui.Color>[
    ui.Color(0xFFF6F1E4), // 白
    ui.Color(0xFFEBD65A), // 黄
    ui.Color(0xFFF2AEC0), // 粉
    ui.Color(0xFFA7C6E9), // 蓝
    ui.Color(0xFFA5D6A8), // 绿
    ui.Color(0xFF9FD8E8), // 青（AI 身份色）
  ];

  static AiStrokeSpec _nearestChalk(ui.Color c, {double size = 3.0}) {
    var best = palette.first;
    var bestD = 1 << 30;
    for (final p in palette) {
      final pa = p.toARGB32(), ca = c.toARGB32();
      final dr = (pa >> 16 & 0xFF) - (ca >> 16 & 0xFF);
      final dg = (pa >> 8 & 0xFF) - (ca >> 8 & 0xFF);
      final db = (pa & 0xFF) - (ca & 0xFF);
      final d = dr * dr + dg * dg + db * db;
      if (d < bestD) {
        bestD = d;
        best = p;
      }
    }
    return AiStrokeSpec(color: best, size: size, points: const []);
  }

  /// [anchor] 为放置中心（文档世界坐标）。
  static SvgTraceResult convert(
    String svg, {
    ui.Offset anchor = ui.Offset.zero,
    double maxWidth = 720,
    double maxHeight = 480,
    double strokeStep = 9,
    double minPerimeter = 26,
    int maxPaths = 64,
    String modeLabel = '图片模式',
  }) {
    // 画布尺寸：viewBox 优先
    ui.Size svgSize = _readSize(svg);
    if (svgSize == ui.Size.zero) svgSize = const ui.Size(1024, 1024);

    // 逐条 path
    final paths = <(List<PathPolyline>, ui.Color)>[];
    final re = RegExp(r'<path\b[^>]*>', multiLine: true);
    for (final m in re.allMatches(svg)) {
      final tag = m.group(0)!;
      final d = RegExp(r'\bd="([^"]+)"').firstMatch(tag)?.group(1);
      if (d == null || d.isEmpty) continue;
      final fill = RegExp(r'\bfill="([^"]+)"').firstMatch(tag)?.group(1) ?? '#ffffff';
      final polylines = SvgPathParser.parse(d, sampleStep: 3);
      if (polylines.isEmpty) continue;
      paths.add((polylines, _cssColor(fill)));
    }
    if (paths.isEmpty) {
      return SvgTraceResult(
          const [], ui.Rect.fromCenter(center: anchor, width: 1, height: 1), 0,
          modeLabel: modeLabel);
    }

    // 总包围盒（取主内容：忽略全画布背景块的极端坐标，用 95% 分位太重，直接并集）
    var bounds = ui.Rect.zero;
    var first = true;
    for (final (polylines, _) in paths) {
      for (final pl in polylines) {
        for (final p in pl.points) {
          if (first) {
            bounds = ui.Rect.fromPoints(p, p);
            first = false;
          } else {
            bounds = bounds.expandToInclude(ui.Rect.fromPoints(p, p));
          }
        }
      }
    }
    if (first || bounds.isEmpty) {
      return SvgTraceResult(
          const [], ui.Rect.fromCenter(center: anchor, width: 1, height: 1),
          paths.length,
          modeLabel: modeLabel);
    }

    final scale = (maxWidth / bounds.width).clamp(0.0, maxHeight / bounds.height);
    final scale2 = scale.clamp(0.02, 8.0);

    // 世界坐标换算 + 过滤 + 排序
    final entries = <(double, AiStrokeSpec)>[];
    for (final (polylines, color) in paths) {
      for (final pl in polylines) {
        final perimeter = pl.length * scale2;
        if (perimeter < minPerimeter) continue;
        final pts = _resample(pl, scale2, bounds, anchor, strokeStep);
        if (pts.length < 3) continue;
        final spec = _nearestChalk(color, size: perimeter > 600 ? 4.0 : 3.0);
        entries.add((perimeter, AiStrokeSpec(color: spec.color, size: spec.size, points: pts)));
      }
    }
    entries.sort((a, b) => b.$1.compareTo(a.$1)); // 大轮廓先画（结构在前，细节在后）
    final picked = entries.take(maxPaths).map((e) => e.$2).toList();

    final w = bounds.width * scale2;
    final h = bounds.height * scale2;
    final placed = ui.Rect.fromCenter(
      center: anchor,
      width: w.clamp(1.0, double.infinity),
      height: h.clamp(1.0, double.infinity),
    );
    return SvgTraceResult(picked, placed, paths.length, modeLabel: modeLabel);
  }

  /// 沿折线等距重采样到世界坐标（闭合路径保留闭合）。
  static List<ui.Offset> _resample(
    PathPolyline pl,
    double scale,
    ui.Rect svgBounds,
    ui.Offset anchor,
    double stepWorld,
  ) {
    final world = <ui.Offset>[
      for (final p in pl.points)
        ui.Offset(
          anchor.dx + (p.dx - svgBounds.center.dx) * scale,
          anchor.dy + (p.dy - svgBounds.center.dy) * scale,
        )
    ];
    if (world.length < 3) return world;
    final out = <ui.Offset>[world.first];
    var acc = 0.0;
    for (var i = 1; i < world.length; i++) {
      final seg = world[i] - world[i - 1];
      var remain = seg.distance;
      while (acc + remain >= stepWorld) {
        final need = stepWorld - acc;
        final dir = seg / seg.distance;
        out.add(out.last + dir * need);
        remain -= need;
        acc = 0.0;
      }
      acc += remain;
    }
    if (pl.closed) out.add(world.last);
    return out;
  }

  static ui.Size _readSize(String svg) {
    final vb = RegExp(r'viewBox="([\d.\-]+)[ ,]+([\d.\-]+)[ ,]+([\d.\-]+)[ ,]+([\d.\-]+)"')
        .firstMatch(svg);
    if (vb != null) {
      final w = double.tryParse(vb.group(3)!);
      final h = double.tryParse(vb.group(4)!);
      if (w != null && h != null && w > 0 && h > 0) return ui.Size(w, h);
    }
    final wm = RegExp(r'<svg[^>]*\bwidth="([\d.]+)').firstMatch(svg);
    final hm = RegExp(r'<svg[^>]*\bheight="([\d.]+)').firstMatch(svg);
    if (wm != null && hm != null) {
      final w = double.tryParse(wm.group(1)!);
      final h = double.tryParse(hm.group(1)!);
      if (w != null && h != null && w > 0 && h > 0) return ui.Size(w, h);
    }
    return ui.Size.zero;
  }

  static ui.Color _cssColor(String v) {
    v = v.trim();
    if (v == 'none') return const ui.Color(0xFFF6F1E4);
    final hex = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch(v);
    if (hex != null) {
      return ui.Color(int.parse('FF${hex.group(1)}', radix: 16));
    }
    final short = RegExp(r'^#([0-9a-fA-F]{3})$').firstMatch(v);
    if (short != null) {
      final s = short.group(1)!;
      return ui.Color(int.parse('FF${s[0]}${s[0]}${s[1]}${s[1]}${s[2]}${s[2]}', radix: 16));
    }
    return const ui.Color(0xFFF6F1E4);
  }
}
