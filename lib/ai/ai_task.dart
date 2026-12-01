import 'dart:ui' as ui;

/// AI 任务（v0.5 交互重构后的唯二功能）。
///
/// 用户主动触发（右下角 AI 图标 → 菜单选择），整板分析，无需标注。
enum AiTask {
  /// 粗稿整理：识别内容块 → 重排布局（分区/对齐/留白）→ 加分隔线。
  organize,

  /// 粗稿美化：识别重点 → 框选/下划线/箭头连接 → 统一视觉强调。
  beautify;

  String get label => switch (this) {
        AiTask.organize => '粗稿整理',
        AiTask.beautify => '粗稿美化',
      };

  String get prompt => switch (this) {
        AiTask.organize =>
          '任务：粗稿整理。黑板上是用户的随手草稿（演算/草图/笔记混杂）。'
              '请理解内容结构，然后输出整理动作：把相关内容归拢为整齐的分区、'
              '拉开不同主题的间距、必要时加分隔线。不要改变内容本身，只整理布局。',
        AiTask.beautify =>
          '任务：粗稿美化。黑板上是用户的草稿。请理解内容，找出重点和结构，'
              '输出美化动作：给关键块加框、给重要结论画下划线、'
              '给有推导关系的内容画箭头连接。不要改变内容本身，只加强调。',
      };
}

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

  const TransformAction({
    required this.kind,
    this.from,
    this.to,
    this.around,
    this.arrowFrom,
    this.arrowTo,
    this.at,
    this.label,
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
