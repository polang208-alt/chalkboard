import 'dart:math' as math;
import 'dart:ui' as ui;

import '../engine/stroke.dart';

/// 用户在黑板上画的 AI 指令标记（v0.3：标记模式 = 点 AI 后下一笔被解释为指令）。
///
/// 黑板原生手势语言（真实白板惯例，零学习成本）：
/// - **圈** ：闭合环绕住一块内容 → "关于这个问我"
/// - **?**  ：钩形标记          → "这步对不对"（校验）
/// - **→**  ：带回钩的长笔画     → "沿这个方向继续"（延伸）
/// - **×**  ：中部自交的短线     → "换个方案"（替代）
///
/// v0.3 只在显式标记模式下分类（零误判）；v0.4 再做全局自动识别。
enum MarkKind { circle, question, arrow, cross }

class MarkGesture {
  final MarkKind kind;

  /// circle：圈住的区域（已外扩）；其余：标记自身的包围盒。
  final ui.Rect region;

  /// 标记的"落点"——AI 回复画在它旁边，不压原稿。
  final ui.Offset anchor;

  /// arrow：延伸方向（归一化）。其余为 null。
  final ui.Offset? direction;

  const MarkGesture({
    required this.kind,
    required this.region,
    required this.anchor,
    this.direction,
  });
}

/// 分类一条人类笔画是否为指令标记。返回 null = 普通笔画（绝大多数情况）。
///
/// 判定顺序：圈（闭合+绕行+圆度）→ ×（自交）→ →（主干+末端回钩）→ ?（小钩形）。
/// 所有阈值都是 const，方便后续按真机手感数据调参。
MarkGesture? classifyMark(Stroke s) {
  if (s.style.eraser) return null;
  final pts = s.points;
  if (pts.length < 6) return null;

  var perimeter = 0.0;
  for (var i = 0; i + 1 < pts.length; i++) {
    perimeter += (pts[i + 1].pos - pts[i].pos).distance;
  }
  if (perimeter < 60) return null; // 太小：点/涂，不是标记

  final first = pts.first.pos;
  final last = pts.last.pos;
  final closeRatio = (last - first).distance / perimeter;
  final bbox = _bounds(pts);
  final diag = (bbox.bottomRight - bbox.topLeft).distance;

  // ---- 圈：闭合 + 够大 + 绕行（周长显著大于包围盒对角线，排除来回直线）----
  if (closeRatio < 0.22 && diag > 55 && perimeter > 2.1 * diag) {
    var cx = 0.0, cy = 0.0;
    for (final p in pts) {
      cx += p.pos.dx;
      cy += p.pos.dy;
    }
    cx /= pts.length;
    cy /= pts.length;
    final rs = <double>[];
    var rSum = 0.0;
    for (final p in pts) {
      final r = (p.pos - ui.Offset(cx, cy)).distance;
      rs.add(r);
      rSum += r;
    }
    final rMean = rSum / rs.length;
    if (rMean > 20) {
      var varSum = 0.0;
      for (final r in rs) {
        varSum += (r - rMean) * (r - rMean);
      }
      final rel = math.sqrt(varSum / rs.length) / rMean;
      if (rel < 0.42) {
        return MarkGesture(
          kind: MarkKind.circle,
          region: bbox.inflate(10),
          anchor: ui.Offset(cx, cy),
        );
      }
    }
  }

  // ---- ×：小尺寸 + 笔画自交（之字交叉）----
  if (diag < 320 && closeRatio > 0.18) {
    final crossPt = _selfIntersection(pts);
    if (crossPt != null) {
      return MarkGesture(
        kind: MarkKind.cross,
        region: bbox.inflate(8),
        anchor: crossPt,
      );
    }
  }

  // 末段（tip）：最后 K 个点；主干 = first → tip 起点。
  final k = math.max(3, pts.length ~/ 6);
  if (pts.length > k + 3) {
    final trunkEnd = pts[pts.length - 1 - k].pos;
    final vMain = trunkEnd - first;
    final lenMain = vMain.distance;
    final vTip = last - trunkEnd;

    // ---- →：主干够长 + 末端短回钩与主干方向强夹角 ----
    if (perimeter > 90 &&
        lenMain > 70 &&
        vTip.distance > 12 &&
        vTip.distance < 0.45 * lenMain) {
      final dot =
          (vTip.dx * vMain.dx + vTip.dy * vMain.dy) / (vTip.distance * lenMain);
      if (dot < -0.25) {
        final dir = vMain / lenMain;
        return MarkGesture(
          kind: MarkKind.arrow,
          region: bbox.inflate(8),
          anchor: last,
          direction: ui.Offset(dir.dx, dir.dy),
        );
      }
    }

    // ---- ?：小标记 + 半闭合 + 末端钩往回带 ----
    if (perimeter < 520 &&
        closeRatio >= 0.15 &&
        closeRatio < 0.55 &&
        diag < 220 &&
        vTip.distance > 10 &&
        vMain.distance > 30) {
      final dot = (vTip.dx * vMain.dx + vTip.dy * vMain.dy) /
          (vTip.distance * vMain.distance);
      if (dot < 0.0) {
        return MarkGesture(
          kind: MarkKind.question,
          region: bbox.inflate(8),
          anchor: last,
        );
      }
    }
  }

  return null;
}

ui.Rect _bounds(List<StrokePoint> pts) {
  var l = double.infinity, t = double.infinity;
  var r = double.negativeInfinity, b = double.negativeInfinity;
  for (final p in pts) {
    if (p.pos.dx < l) l = p.pos.dx;
    if (p.pos.dx > r) r = p.pos.dx;
    if (p.pos.dy < t) t = p.pos.dy;
    if (p.pos.dy > b) b = p.pos.dy;
  }
  return ui.Rect.fromLTRB(l, t, r, b);
}

/// 首尾相接的段不算（那是闭合圈，不是 ×）。
/// 交点把笔画分成两支，两支都需 > 15% 周长——× 交在中部；箭头的回钩
/// 贴到主干形成的交点在笔画末端附近（一支趋近于零），不当 ×。
ui.Offset? _selfIntersection(List<StrokePoint> pts) {
  final cum = <double>[0.0];
  for (var i = 0; i + 1 < pts.length; i++) {
    cum.add(cum.last + (pts[i + 1].pos - pts[i].pos).distance);
  }
  final total = cum.last;
  for (var i = 0; i + 2 < pts.length; i++) {
    for (var j = i + 2; j + 1 < pts.length; j++) {
      if (i == 0 && j == pts.length - 2) continue;
      final p = _segIntersect(
        pts[i].pos, pts[i + 1].pos, pts[j].pos, pts[j + 1].pos);
      if (p != null) {
        // 交点在笔迹上可能出现两次经过（如钩贴回主干），取后一次位置。
        final pi = cum[i] + (pts[i].pos - p).distance;
        final pj = cum[j] + (pts[j].pos - p).distance;
        final pos = pi > pj ? pi : pj;
        if (pos > total * 0.15 && total - pos > total * 0.15) return p;
      }
    }
  }
  return null;
}

ui.Offset? _segIntersect(ui.Offset p1, ui.Offset p2, ui.Offset q1, ui.Offset q2) {
  final d1 = p2 - p1, d2 = q2 - q1;
  final denom = d1.dx * d2.dy - d1.dy * d2.dx;
  if (denom == 0) return null; // 平行
  final qp = q1 - p1;
  final t = (qp.dx * d2.dy - qp.dy * d2.dx) / denom;
  final u = (qp.dx * d1.dy - qp.dy * d1.dx) / denom;
  if (t >= 0 && t <= 1 && u >= 0 && u <= 1) {
    return p1 + d1 * t;
  }
  return null;
}
