import 'dart:math' as math;
import 'dart:ui' as ui;

import '../document/board_document.dart';
import '../engine/stroke.dart';
import 'ai_task.dart';
import 'stroke_library.dart';

/// 变换执行引擎：TransformPlan（模型语义）→ 几何操作（本地执行）。
///
/// 核心分工：模型只输出区域级语义（哪块内容 → 哪里；哪块要加框），
/// 本地负责全部几何——笔画分组判定、平移量计算、装饰笔画生成。
/// 坐标容错从「像素级」降到「区域级」，模型输出歪 10pt 无影响。
///
/// 撤销：移动与装饰都走文档的普通撤销栈（`transformStrokes` 压栈；
/// 一轮 AI 编辑用 `beginBatch/endBatch` 把移动与落笔并成一个单元）。
class BoardTransform {
  /// 执行 plan 的移动部分（瞬时）。返回是否真的移动了笔画。
  static bool applyMoves(BoardDocument doc, TransformPlan plan) {
    final deltas = <Stroke, ui.Offset>{};
    final claimed = <Stroke>{}; // 已在前面 move 分组的笔画不重复认领
    for (final a in plan.actions.where((a) => a.kind == TransformKind.move)) {
      final region = a.from;
      final target = a.to;
      if (region == null || target == null) continue;
      if (region.width < 4 || region.height < 4) continue;

      final members =
          strokesInside(doc, region, exclude: claimed);
      if (members.isEmpty) continue;

      // 组包围盒 → 目标中心的平移量
      ui.Rect groupBounds = _boundsOf(members);
      final delta = target - groupBounds.center;
      if (delta.distance < 20) continue; // 已在目标附近

      for (final s in members) {
        claimed.add(s);
        deltas[s] = delta;
      }
    }
    if (deltas.isEmpty) return false;
    doc.transformStrokes(deltas);
    return true;
  }

  /// plan 的装饰部分 → 本地笔画规格（调用方逐笔动画写入）。
  /// [boardBounds] = 执行 move 之前的内容包围盒（divide 按 AI 看到的布局画）。
  static List<AiStrokeSpec> decorationsFor(
      BoardDocument doc, TransformPlan plan, {ui.Rect? boardBounds}) {
    final specs = <AiStrokeSpec>[];
    final board = boardBounds ?? doc.contentBounds;
    for (final a in plan.actions) {
      switch (a.kind) {
        case TransformKind.move:
          if (a.label != null && a.label!.isNotEmpty && a.to != null) {
            specs.addAll(
                StrokeLibrary.labelAt(a.to!, a.label!, color: a.color));
          }
          break;
        case TransformKind.box:
          if (a.around != null) {
            specs.addAll(StrokeLibrary.box(a.around!,
                label: a.label, color: a.color));
          }
          break;
        case TransformKind.underline:
          if (a.around != null) {
            specs.addAll(StrokeLibrary.underline(a.around!, color: a.color));
          }
          break;
        case TransformKind.arrow:
          final f = a.arrowFrom;
          final t = a.arrowTo;
          if (f != null && t != null && (t - f).distance > 24) {
            specs.addAll(StrokeLibrary.arrow(f, t, color: a.color));
          }
          break;
        case TransformKind.divide:
          if (a.at != null && board != null) {
            specs.addAll(StrokeLibrary.divide(a.at!, board, color: a.color));
          }
          break;
      }
    }
    return specs;
  }

  /// 区域成员判定：笔画包围盒与区域交集面积 > 笔画包围盒面积的 55%。
  /// 排除 AI 自己的装饰（不动自家输出）；排除已收集的笔画（组不重叠）。
  static List<Stroke> strokesInside(BoardDocument doc, ui.Rect region,
      {Set<Stroke>? exclude}) {
    final out = <Stroke>[];
    for (final s in doc.strokesIn(region)) {
      if (s.author == StrokeAuthor.ai) continue;
      if (exclude != null && exclude.contains(s)) continue;
      if (s.points.length < 2) continue;
      final sb = BoardDocument.strokeBounds(s);
      final inter = region.intersect(sb);
      final interArea =
          math.max(0.0, inter.width) * math.max(0.0, inter.height);
      if (interArea > sb.width * sb.height * 0.55) {
        out.add(s);
      }
    }
    return out;
  }

  static ui.Rect _boundsOf(List<Stroke> strokes) {
    var l = double.infinity, t = double.infinity;
    var r = double.negativeInfinity, b = double.negativeInfinity;
    for (final s in strokes) {
      final sb = BoardDocument.strokeBounds(s);
      if (sb.left < l) l = sb.left;
      if (sb.top < t) t = sb.top;
      if (sb.right > r) r = sb.right;
      if (sb.bottom > b) b = sb.bottom;
    }
    return ui.Rect.fromLTRB(l, t, r, b);
  }
}
