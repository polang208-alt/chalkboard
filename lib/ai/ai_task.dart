import 'dart:ui' as ui;

/// 变换指令（模型输出 → 本地执行）。
///
/// 模型只做语义决策，不做几何绘制——坐标全部是【区域级】（框住哪些内容），
/// 容错高：框歪 10pt 无影响。装饰笔画（框/线/箭头）由本地笔画库渲染。
enum TransformKind { move, box, underline, arrow, divide }

class TransformAction {
  final TransformKind kind;

  /// move：源区域（该区域内的笔画组会被平移）。
  final ui.Rect? from;

  /// move：目标中心点。
  final ui.Offset? to;

  /// box / underline：要装饰的区域。
  final ui.Rect? around;

  /// arrow：起点（区域中心或显式点）。
  final ui.Offset? arrowFrom;

  /// arrow：终点。
  final ui.Offset? arrowTo;

  /// divide：分隔线 y 坐标（水平线）。
  final double? at;

  /// move / box 的语义标签（整理时帮助用户理解分组）。
  final String? label;

  /// 这个动作的粉笔色（色板内）；null = 用默认 AI 青色。
  final ui.Color? color;

  const TransformAction({
    required this.kind,
    this.from,
    this.to,
    this.around,
    this.arrowFrom,
    this.arrowTo,
    this.at,
    this.label,
    this.color,
  });
}

/// 一次 AI 修改的完整计划。
class TransformPlan {
  /// AI 自报家门：它理解到板上是什么（信任的关键——用户一眼看出是否瞎编）。
  final String understanding;

  final List<TransformAction> actions;
  final String note;

  const TransformPlan({
    required this.understanding,
    required this.actions,
    required this.note,
  });

  bool get isEmpty => actions.isEmpty;
}
