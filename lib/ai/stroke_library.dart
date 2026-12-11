import 'dart:math' as math;
import 'dart:ui' as ui;

/// AI 笔画规格（装饰笔画的最小描述单位）。
/// 定义在此处（而非 collaborator）避免循环 import。
class AiStrokeSpec {
  final ui.Color color;
  final double size;
  final List<ui.Offset> points;

  /// 逐点压感（与 points 等长；null = 全部 0.5）。
  /// 来源：骨架化临摹的逐点宽度映射（pressure = w / p90）。
  final List<double>? pressures;
  const AiStrokeSpec({
    required this.color,
    required this.size,
    required this.points,
    this.pressures,
  });
}

/// 本地装饰笔画库（AI 美化/整理的"几何手"）。
///
/// 模型只输出语义（框哪里/强调哪里），装饰的实际笔画全部由这里生成——
/// 工整、位置准、风格统一，彻底绕开模型画坐标的玄学。
/// 颜色默认是青色 AI 身份色；模型为某个动作挑了粉笔色时用那个颜色。
class StrokeLibrary {
  static const _cyan = ui.Color(0xFF9FD8E8);

  /// 矩形框（圆角手绘风：四边微倾斜，像人画的但不歪）。
  static List<AiStrokeSpec> box(ui.Rect r, {String? label, ui.Color? color}) {
    final pad = 14.0;
    final rect = r.inflate(pad);
    final jitter = rect.shortestSide * 0.01; // 手绘感微斜
    final specs = <AiStrokeSpec>[
      _line(rect.topLeft + ui.Offset(0, jitter), rect.topRight - ui.Offset(0, jitter * 2), color: color),
      _line(rect.topRight + ui.Offset(jitter, 0), rect.bottomRight - ui.Offset(jitter, 0), color: color),
      _line(rect.bottomRight - ui.Offset(0, jitter), rect.bottomLeft + ui.Offset(0, jitter * 2), color: color),
      _line(rect.bottomLeft + ui.Offset(jitter, 0), rect.topLeft - ui.Offset(jitter, 0), color: color),
    ];
    if (label != null && label.isNotEmpty) {
      specs.addAll(_labelAt(rect.topLeft + const ui.Offset(4, -24), label, color: color));
    }
    return specs;
  }

  /// 下划线（双线强调）。
  static List<AiStrokeSpec> underline(ui.Rect r, {ui.Color? color}) {
    final pad = 10.0;
    final y = r.bottom + pad;
    return [
      _line(ui.Offset(r.left - pad, y), ui.Offset(r.right + pad, y), color: color),
      _line(ui.Offset(r.left - pad, y + 7), ui.Offset(r.right + pad, y + 7), size: 3.5, color: color),
    ];
  }

  /// 箭头（主干 + 三笔回钩尾翼）。
  static List<AiStrokeSpec> arrow(ui.Offset from, ui.Offset to, {ui.Color? color}) {
    final v = to - from;
    final len = v.distance;
    if (len < 8) return [];
    final dir = v / len;
    final perp = ui.Offset(-dir.dy, dir.dx);
    final head = to - dir * 26;
    final wing = 15.0;
    return [
      _line(from, to, size: 4.5, color: color),
      _line(to, head + perp * wing, color: color),
      _line(to, head - perp * wing, color: color),
    ];
  }

  /// 水平分隔线（虚线）。
  static List<AiStrokeSpec> divide(double y, ui.Rect bounds, {ui.Color? color}) {
    final specs = <AiStrokeSpec>[];
    const dash = 22.0, gap = 14.0;
    var x = bounds.left + 8;
    final right = bounds.right - 8;
    while (x < right) {
      final end = math.min(x + dash, right);
      specs.add(_line(ui.Offset(x, y), ui.Offset(end, y), size: 3.5, color: color));
      x = end + gap;
    }
    return specs;
  }

  /// move 的分组标签（小字标注在移动后的区域上方）。
  static List<AiStrokeSpec> labelAt(ui.Offset pos, String text, {ui.Color? color}) =>
      _labelAt(pos + const ui.Offset(0, -10), text, color: color);

  // ------------------------------------------------------------------

  static AiStrokeSpec _line(ui.Offset a, ui.Offset b,
      {double size = 5.0, ui.Color? color}) {
    return AiStrokeSpec(color: color ?? _cyan, size: size, points: [a, b]);
  }

  /// 手写式小标签：用简单折线段"拼写"——尺寸小，观感像粉笔速记。
  /// 文字渲染有限集（箭头/框自带标签用短中文词），超长截断。
  static List<AiStrokeSpec> _labelAt(ui.Offset pos, String text, {ui.Color? color}) {
    // 简化实现：短横线代替文字（真手写渲染后续版本；标签主要走 note 展示）
    final t = text.length > 6 ? text.substring(0, 6) : text;
    final w = t.length * 9.0;
    return [_line(pos, pos + ui.Offset(w, 0), size: 3.0, color: color)];
  }
}
