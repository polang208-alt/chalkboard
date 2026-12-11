import 'dart:ui' as ui;

/// 一个采样点（逻辑坐标 + 压力 0..1）。
class StrokePoint {
  final ui.Offset pos;
  final double pressure;
  const StrokePoint(this.pos, this.pressure);
}

enum Tool { chalk, eraser }

/// 笔刷渲染器种类：随笔画持久化（`BoardCodec` 的 `b` 字段）。
///
/// 旧数据没有这个字段 → 一律按 [chalk] 读入，历史项目的观感不变。
enum BrushKind {
  /// 经典粉笔：实心底 + 颗粒 shader 两遍（项目原有观感）。
  chalk('chalk', '经典粉笔'),

  /// 粉笔感：轮廓毛糙 + 石板孔隙 + 压力浓淡 + 起收笔干刷 + 粉尘晕。
  chalkDry('chalk_dry', '粉笔感');

  const BrushKind(this.id, this.label);

  /// 持久化用的稳定标识（不要用 `name`：改名会破坏旧数据）。
  final String id;

  /// 界面上的名字。
  final String label;

  /// 解析持久化值；缺省 / 未知值 → [chalk]（兼容旧数据与坏数据）。
  static BrushKind fromId(Object? raw) {
    for (final b in BrushKind.values) {
      if (b.id == raw) return b;
    }
    return BrushKind.chalk;
  }
}

/// 笔画作者：人类粉笔 / AI 执笔。
/// 模式3 用它区分「谁写的」——AI 看板时排除自己上一轮的输出（防自指回路），
/// UI 也可据此给 AI 笔画不同视觉语义（一键清除等）。
enum StrokeAuthor { human, ai }

/// 笔迹风格：粉笔 / 板擦共用同一渲染管线。
class StrokeStyle {
  final ui.Color color;
  final double size;
  final bool eraser;
  final double thinning; // 压力对宽度的影响（粉笔 0.65，板擦 0）
  final double streamline; // 输入平滑（越高越顺滑、越滞后）

  /// 笔刷渲染器种类（默认经典粉笔；随笔画持久化）。
  final BrushKind brush;

  const StrokeStyle({
    required this.color,
    required this.size,
    this.eraser = false,
    this.thinning = 0.65,
    this.streamline = 0.5,
    this.brush = BrushKind.chalk,
  });

  const StrokeStyle.eraser({this.size = 44.0})
      : color = const ui.Color(0xFF000000),
        eraser = true,
        thinning = 0.0,
        streamline = 0.4,
        brush = BrushKind.chalk;
}

/// 一条笔画。points 可变（活跃笔画持续追加），提交后不可再改。
///
/// [id] 是文档层语义引用的稳定身份：区域、journal、AI 快照都按 id 指代，
/// 不依赖列表下标（下标会因擦除/撤销/排序漂移）。新建时自动生成，
/// 反序列化时必须原样带回；旧数据缺失则现场补一个。
class Stroke {
  final StrokeStyle style;
  final List<StrokePoint> points;
  /// true = 无硬件压力（手指/鼠标），用速度模拟；false = 使用真实压感（Apple Pencil）。
  final bool simulatedPressure;
  final StrokeAuthor author;
  final String id;

  static int _seq = 0;
  static String newId() =>
      's${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '-${(_seq++).toRadixString(36)}';

  Stroke(this.style, this.points, this.simulatedPressure,
      {this.author = StrokeAuthor.human, String? id})
      : id = id ?? newId();
}
