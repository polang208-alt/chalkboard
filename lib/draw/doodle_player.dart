import 'dart:math' as math;
import 'dart:ui' as ui;

import '../ai/stroke_library.dart' show AiStrokeSpec;
import '../trace/svg_to_strokes.dart' show SvgTraceResult;
import 'doodle_library.dart' show DoodleSample;
import 'doodle_router.dart' show DoodleSeed;

/// 把一张 Quick Draw 样本变成可写进 BoardDocument 的粉笔笔画。
///
/// 这里只生成 `AiStrokeSpec`（点 + 逐点压感）；起收笔收窄由 pressures 表达，
/// 粉尘/颗粒/抖动交给项目已有的 stroke_renderer / textures（不移植 Canvas2D 渲染器）。
/// 写入本身复用 home 的 _applyTraceResult：beginImport/endImport、strokeScale、
/// author=ai、渐进状态提示都自动生效。
class DoodlePlayer {
  DoodlePlayer._();

  static const ui.Color chalk = ui.Color(0xFFF6F1E4);

  static SvgTraceResult build({
    required DoodleSample sample,
    required ui.Rect target,
    required DoodleSeed seed,
    required double strokeSize,
    required String label,
    ui.Color color = chalk,
  }) {
    final tilt = seed.tiltDegrees * math.pi / 180;
    final flip = seed.flip;
    final cos = math.cos(tilt), sin = math.sin(tilt);
    final center = target.center;
    final g = 1024.0;

    ui.Offset transform(ui.Offset p) {
      var x = target.left + p.dx / g * target.width;
      if (flip) x = 2 * center.dx - x;
      final y = target.top + p.dy / g * target.height;
      final dx = x - center.dx, dy = y - center.dy;
      return ui.Offset(
        center.dx + dx * cos - dy * sin,
        center.dy + dx * sin + dy * cos,
      );
    }

    final out = <AiStrokeSpec>[];
    for (final stroke in sample.strokes) {
      if (stroke.length < 2) continue;
      final pts = <ui.Offset>[for (final p in stroke) transform(p)];
      final n = pts.length;
      out.add(AiStrokeSpec(
        color: color,
        size: strokeSize,
        points: pts,
        pressures: [
          for (var i = 0; i < n; i++) _taper(i, n),
        ],
      ));
    }
    return SvgTraceResult(out, target, out.length, modeLabel: label);
  }

  /// 起收笔收尖，中段饱满：与 quickdraw_lab 的 strokeEnv 同形，
  /// 但输出的是 0..1 压感而非像素线宽。
  static double _taper(int i, int n) {
    if (n <= 1) return 1;
    final u = i / (n - 1);
    var cap = math.min(1.0, math.min(u / 0.07, (1 - u) / 0.11));
    if (cap < 0) cap = 0;
    final smooth = cap * cap * (3 - 2 * cap);
    final body = 0.72 + 0.28 * math.sin(math.pi * u);
    return (0.34 + 0.66 * smooth) * body;
  }
}
