import 'dart:math' as math;
import 'dart:ui' as ui;

/// 落笔前的空位规划：把「想画在哪」推到「不压已有笔迹」的位置。
///
/// 为什么必须有这一步：模型只给语义区域（可能压到用户笔迹，也可能完全忽略
/// 「避开已有内容」的指令）；本地兜底原先直接画在可见画布中心。两者都会叠在
/// 用户已有的画上，第二次 AI 绘画还会叠在第一次上面。
///
/// 规则：
/// - 已有笔迹（**含 AI 自己上一轮的笔迹**）按包围盒占位，四周留 [margin]；
/// - 依次为每个区域找空位：优先零重叠，同等条件下离原位置最近；
/// - 找不到就缩小（1.0 → 0.8 → 0.62）再找；
/// - 实在放不下也不静默叠——返回 `overlapped` 标记，由调用方告警。
/// - 全程确定性（无随机），同一输入必得同一结果。
class IntentLayout {
  IntentLayout._();

  /// 已有笔迹的安全间距。
  static const double margin = 14.0;

  /// 同一批元素之间的最小间距。
  static const double gap = 12.0;

  /// 尝试的缩放档（放不下就缩小）。
  static const List<double> scales = [1.0, 0.8, 0.62];

  /// 网格候选密度（每轴）。
  static const int _steps = 13;

  static LayoutResult placeAll({
    required List<ui.Rect> desired,
    required ui.Rect area,
    required List<ui.Rect> occupied,
    double margin = IntentLayout.margin,
  }) {
    if (desired.isEmpty) return const LayoutResult([], []);
    final occ = <ui.Rect>[for (final r in occupied) r.inflate(margin)];
    final placed = <ui.Rect>[];
    final overlapped = <bool>[];
    for (final want in desired) {
      final best = _placeOne(want, area, occ, margin);
      placed.add(best.rect);
      overlapped.add(best.overlap > 0);
      // 后续元素也要避开刚放下的这个。
      occ.add(best.rect.inflate(math.max(margin, gap)));
    }
    return LayoutResult(placed, overlapped);
  }

  static _Best _placeOne(
      ui.Rect want, ui.Rect area, List<ui.Rect> occ, double margin) {
    _Best? best;
    for (final scale in scales) {
      final size = _fit(want, area, scale);
      final target = ui.Rect.fromCenter(
          center: want.center, width: size.width, height: size.height);
      final found = _search(target, area, occ);
      best = best == null || found.betterThan(best) ? found : best;
      if (best.overlap <= 0) break; // 零重叠就定下来
    }
    return best!;
  }

  /// 尺寸夹进区域（长宽都放不下时等比缩小）。
  static ui.Size _fit(ui.Rect want, ui.Rect area, double scale) {
    var w = want.width * scale;
    var h = want.height * scale;
    if (w > area.width) w = area.width;
    if (h > area.height) h = area.height;
    return ui.Size(math.max(1.0, w), math.max(1.0, h));
  }

  static _Best _search(ui.Rect target, ui.Rect area, List<ui.Rect> occ) {
    final w = target.width, h = target.height;
    final freeW = math.max(0.0, area.width - w);
    final freeH = math.max(0.0, area.height - h);
    _Best? best;
    for (var iy = 0; iy < _steps; iy++) {
      final y = area.top + freeH * (iy / (_steps - 1));
      for (var ix = 0; ix < _steps; ix++) {
        final x = area.left + freeW * (ix / (_steps - 1));
        final r = ui.Rect.fromLTWH(x, y, w, h);
        final overlap = _overlapArea(r, occ);
        final dist = (r.center - target.center).distance;
        final cand = _Best(r, overlap, dist);
        if (best == null || cand.betterThan(best)) best = cand;
      }
    }
    // 目标位置本身也要作为一个候选（已为空位时不该被挪走）。
    final clamped = ui.Rect.fromLTWH(
      target.left.clamp(area.left, area.left + freeW),
      target.top.clamp(area.top, area.top + freeH),
      w,
      h,
    );
    final self = _Best(clamped, _overlapArea(clamped, occ), 0.0);
    if (best == null || self.betterThan(best)) best = self;
    return best;
  }

  static double _overlapArea(ui.Rect r, List<ui.Rect> occ) {
    var sum = 0.0;
    for (final o in occ) {
      final i = r.intersect(o);
      if (i.width <= 0 || i.height <= 0) continue;
      sum += i.width * i.height;
    }
    return sum;
  }
}

class _Best {
  final ui.Rect rect;
  final double overlap;
  final double dist;
  const _Best(this.rect, this.overlap, this.dist);

  /// 零重叠优先，其次离原位置近。
  bool betterThan(_Best other) {
    const eps = 1.0;
    final aFree = overlap <= eps;
    final bFree = other.overlap <= eps;
    if (aFree != bFree) return aFree;
    if (aFree) return dist < other.dist - 0.5;
    if ((overlap - other.overlap).abs() > eps) return overlap < other.overlap;
    return dist < other.dist;
  }
}

class LayoutResult {
  final List<ui.Rect> rects;

  /// 与已有笔迹（或同批元素）仍有重叠的标记，与 [rects] 一一对应。
  final List<bool> overlapped;

  const LayoutResult(this.rects, this.overlapped);

  int get overlapCount => overlapped.where((e) => e).length;
  bool get hasOverlap => overlapCount > 0;
}
