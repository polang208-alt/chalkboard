import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../engine/stroke.dart';

/// 被撤销的笔画及其影响的空间格子（引擎层据此失效栅格缓存）。
class RemovedStroke {
  final Stroke stroke;
  final List<String> cells;
  const RemovedStroke(this.stroke, this.cells);
}

/// 撤销栈的操作记录：提交一笔，或矢量擦除一组（含擦除时的原下标，恢复 z 序用）。
class _UndoOp {
  final Stroke? committed;
  final List<Stroke> erased;
  final List<int> erasedIndices;
  _UndoOp.commit(Stroke s)
      : committed = s,
        erased = const [],
        erasedIndices = const [];
  _UndoOp.erase(this.erased, this.erasedIndices) : committed = null;
}

/// 黑板文档：**笔画列表是唯一事实源**（世界坐标）。
///
/// 解耦边界（模式2/3 的接入契约）：
/// - 只管"有什么笔画"：提交 / 撤销 / 清空 / 空间查询 / 序列化快照
/// - 不管怎么渲染（全量烘焙或分块缓存都属于引擎层），不管视口（相机在 camera.dart）
/// - 人类粉笔与 AI 共用同一组提交 API——AI 只是"另一个执笔者"
/// - 渲染缓存失效通过钩子回调（onStrokeCommitted 等），文档不 import 任何引擎
class BoardDocument extends ChangeNotifier {
  /// 空间网格 cell 尺寸（世界单位）。仅加速 strokesIn 查询，不影响正确性。
  final double cellSize;

  final List<Stroke> strokes = [];
  Stroke? active;
  double activeLen = 0; // 活跃笔画累计长度（双指手势"误触放弃"判据）
  ui.Offset? eraserCursor;

  // 引擎层订阅的变更钩子（在 notifyListeners 之前调用，保证重绘时缓存已更新）
  void Function(Stroke stroke)? onStrokeCommitted;
  void Function(List<Stroke> strokes)? onStrokesRemoved;
  void Function(List<Stroke> strokes)? onStrokesRestored;

  /// 批量变换（移动/恢复点位）。oldBounds = 变换前的包围盒（模式2 chunk 失效用）。
  void Function(List<Stroke> strokes, List<ui.Rect> oldBounds)?
      onStrokesTransformed;
  void Function()? onCleared;

  /// 撤销操作栈（提交 / 擦除两类操作，LIFO）。
  final List<_UndoOp> _ops = [];

  final Map<String, Set<Stroke>> _grid = {};
  final Map<Stroke, List<String>> _cellsOf = {};

  BoardDocument({this.cellSize = 256.0});

  bool get hasActive => active != null;
  bool get isEmpty => strokes.isEmpty && active == null;

  // ---------------- 编辑（人类与 AI 走同一扇门） ----------------

  void beginStroke(
    ui.Offset p,
    double pressure,
    StrokeStyle style, {
    required bool simulatedPressure,
    StrokeAuthor author = StrokeAuthor.human,
  }) {
    active = Stroke(style, <StrokePoint>[StrokePoint(p, pressure)],
        simulatedPressure,
        author: author);
    activeLen = 0;
    if (style.eraser) eraserCursor = p;
    notifyListeners();
  }

  void extendStroke(ui.Offset p, double pressure) {
    final a = active;
    if (a == null) return;
    activeLen += (p - a.points.last.pos).distance;
    a.points.add(StrokePoint(p, pressure));
    if (a.style.eraser) eraserCursor = p;
    notifyListeners();
  }

  /// 提交当前笔画（注册空间网格 + 触发引擎烘焙钩子）。
  ///
  /// 矢量擦除：板擦笔画不入文档——抬笔时直接删除被擦除路径碰到的粉笔笔画，
  /// 撤销栈记录一次 erase 操作。返回提交的粉笔笔画；板擦手势返回 null。
  Stroke? endStroke() {
    final a = active;
    if (a == null) return null;
    active = null;
    eraserCursor = null;

    if (a.style.eraser) {
      final hits = _eraseHits(a);
      if (hits.isNotEmpty) {
        final indices = <int>[];
        for (final s in hits) {
          indices.add(strokes.indexOf(s));
        }
        // 从后往前删，避免下标位移
        for (var i = hits.length - 1; i >= 0; i--) {
          strokes.removeAt(indices[i]);
          _unregister(hits[i]);
        }
        onStrokesRemoved?.call(hits);
        _ops.add(_UndoOp.erase(hits, indices));
      }
      notifyListeners();
      return null;
    }

    strokes.add(a);
    _register(a);
    _ops.add(_UndoOp.commit(a));
    onStrokeCommitted?.call(a);
    notifyListeners();
    return a;
  }

  void cancelActive() {
    active = null;
    eraserCursor = null;
    notifyListeners();
  }

  /// 撤销上一步操作。
  ///
  /// 上一步是提交 → 移除该笔（返回 RemovedStroke）；
  /// 上一步是擦除 → 把被删笔画按原下标放回（LIFO 保证下标仍有效），返回 null。
  RemovedStroke? removeLast() {
    if (_ops.isEmpty) return null;
    final op = _ops.removeLast();
    final committed = op.committed;
    if (committed != null) {
      final i = strokes.lastIndexOf(committed);
      if (i >= 0) strokes.removeAt(i);
      final cells = _unregister(committed);
      onStrokesRemoved?.call([committed]);
      notifyListeners();
      return RemovedStroke(committed, cells);
    }
    final restored = <Stroke>[];
    for (var i = 0; i < op.erased.length; i++) {
      final s = op.erased[i];
      strokes.insert(op.erasedIndices[i], s);
      _register(s);
      restored.add(s);
    }
    onStrokesRestored?.call(restored);
    notifyListeners();
    return null;
  }

  /// 清空全部笔画。返回被清空的笔画（供快照/撤销栈扩展用）。
  List<Stroke> clear() {
    final old = List<Stroke>.of(strokes);
    strokes.clear();
    active = null;
    eraserCursor = null;
    _grid.clear();
    _cellsOf.clear();
    _ops.clear();
    onCleared?.call();
    notifyListeners();
    return old;
  }

  // ---------------- AI 整板编辑（v0.5：批量变换 + 装饰管理） ----------------

  /// 批量平移笔画（AI 粗稿整理）。重新注册空间网格并触发缓存失效。
  /// 不进撤销栈——AI 编辑的撤销走独立的 AiEditRecord（右下角 ↩ 按钮）。
  void transformStrokes(Map<Stroke, ui.Offset> deltas) {
    if (deltas.isEmpty) return;
    final moved = <Stroke>[];
    final oldBounds = <ui.Rect>[];
    for (final e in deltas.entries) {
      final s = e.key;
      if (!strokes.contains(s)) continue;
      final d = e.value;
      if (d == ui.Offset.zero) continue;
      oldBounds.add(strokeBounds(s)); // 移动前采集
      for (var i = 0; i < s.points.length; i++) {
        final p = s.points[i];
        s.points[i] = StrokePoint(p.pos + d, p.pressure);
      }
      _unregister(s);
      _register(s);
      moved.add(s);
    }
    if (moved.isEmpty) return;
    onStrokesTransformed?.call(moved, oldBounds);
    notifyListeners();
  }

  /// 恢复笔画点位（AI 撤销：把移动过的笔画写回旧坐标）。
  void applyStrokePoints(Map<Stroke, List<StrokePoint>> old) {
    final moved = <Stroke>[];
    final oldBounds = <ui.Rect>[];
    for (final e in old.entries) {
      final s = e.key;
      if (!strokes.contains(s)) continue;
      oldBounds.add(strokeBounds(s));
      s.points
        ..clear()
        ..addAll(e.value);
      _unregister(s);
      _register(s);
      moved.add(s);
    }
    if (moved.isEmpty) return;
    onStrokesTransformed?.call(moved, oldBounds);
    notifyListeners();
  }

  /// 按对象移除笔画（AI 撤销其装饰；不进撤销栈）。
  void removeStrokes(List<Stroke> list) {
    final removed = <Stroke>[];
    for (final s in list) {
      final i = strokes.indexOf(s);
      if (i < 0) continue;
      strokes.removeAt(i);
      _unregister(s);
      removed.add(s);
    }
    if (removed.isEmpty) return;
    onStrokesRemoved?.call(removed);
    notifyListeners();
  }

  // ---------------- 查询 ----------------

  /// 与世界矩形相交的笔画（网格加速；含板擦——擦除笔画也按 bbox 注册）。
  List<Stroke> strokesIn(ui.Rect worldRect) {
    final x0 = (worldRect.left / cellSize).floor();
    final y0 = (worldRect.top / cellSize).floor();
    final x1 = (worldRect.right / cellSize).ceil() - 1;
    final y1 = (worldRect.bottom / cellSize).ceil() - 1;
    final found = <Stroke>{};
    for (var cx = x0; cx <= x1; cx++) {
      for (var cy = y0; cy <= y1; cy++) {
        final set = _grid['$cx:$cy'];
        if (set != null) found.addAll(set);
      }
    }
    return found.toList();
  }

  /// 可见内容包围盒（不含板擦笔画）。AI 圈注 / 适配缩放用。空文档返回 null。
  ui.Rect? get contentBounds {
    ui.Rect? acc;
    for (final s in strokes) {
      if (s.style.eraser) continue;
      final b = strokeBounds(s);
      acc = acc == null ? b : acc.expandToInclude(b);
    }
    return acc;
  }

  /// 序列化快照（AI 传输 / 未来持久化共用口径；有截断上限防膨胀）。
  Map<String, dynamic> snapshot({int maxStrokes = 400, int maxPoints = 256}) {
    final b = contentBounds;
    return <String, dynamic>{
      'count': strokes.length,
      'bounds': b == null
          ? null
          : [b.left, b.top, b.width, b.height],
      'strokes': <Map<String, dynamic>>[
        for (final s in strokes.take(maxStrokes))
          <String, dynamic>{
            'color': s.style.color.toARGB32(),
            'size': s.style.size,
            'eraser': s.style.eraser,
            'author': s.author.name,
            'points': <List<double>>[
              for (final p in s.points.take(maxPoints))
                [p.pos.dx, p.pos.dy, p.pressure],
            ],
          },
      ],
    };
  }

  // ---------------- 空间网格内部 ----------------

  static ui.Rect strokeBounds(Stroke s) {
    if (s.points.isEmpty) return ui.Rect.zero;
    var l = double.infinity, t = double.infinity;
    var r = double.negativeInfinity, b = double.negativeInfinity;
    for (final p in s.points) {
      if (p.pos.dx < l) l = p.pos.dx;
      if (p.pos.dx > r) r = p.pos.dx;
      if (p.pos.dy < t) t = p.pos.dy;
      if (p.pos.dy > b) b = p.pos.dy;
    }
    final pad = s.style.size / 2 + 2;
    return ui.Rect.fromLTRB(l - pad, t - pad, r + pad, b + pad);
  }

  void _register(Stroke s) {
    final b = strokeBounds(s);
    final x0 = (b.left / cellSize).floor();
    final y0 = (b.top / cellSize).floor();
    final x1 = (b.right / cellSize).ceil() - 1;
    final y1 = (b.bottom / cellSize).ceil() - 1;
    final cells = <String>[];
    for (var cx = x0; cx <= x1; cx++) {
      for (var cy = y0; cy <= y1; cy++) {
        final k = '$cx:$cy';
        _grid.putIfAbsent(k, () => <Stroke>{}).add(s);
        cells.add(k);
      }
    }
    _cellsOf[s] = cells;
  }

  List<String> _unregister(Stroke s) {
    final cells = _cellsOf.remove(s) ?? const <String>[];
    for (final k in cells) {
      final set = _grid[k];
      if (set == null) continue;
      set.remove(s);
      if (set.isEmpty) _grid.remove(k);
    }
    return cells;
  }

  // ---------------- 矢量擦除（几何判定） ----------------

  /// 被板擦路径碰到的粉笔笔画（按文档序返回）。
  List<Stroke> _eraseHits(Stroke eraser) {
    final candidates = strokesIn(strokeBounds(eraser));
    final hits = <Stroke>[];
    for (final s in candidates) {
      if (identical(s, eraser) || s.style.eraser) continue;
      if (_polylineHit(eraser, s)) hits.add(s);
    }
    hits.sort((a, b) => strokes.indexOf(a).compareTo(strokes.indexOf(b)));
    return hits;
  }

  /// 两条折线的最小距离 < 阈值（板擦半宽 + 笔画半宽 + 手感余量）。
  bool _polylineHit(Stroke eraser, Stroke target) {
    final thresh = (eraser.style.size + target.style.size) / 2 + 1.5;
    if (!strokeBounds(eraser).inflate(thresh).overlaps(strokeBounds(target))) {
      return false;
    }
    final ep = eraser.points;
    final tp = target.points;
    if (ep.isEmpty || tp.isEmpty) return false;
    if (ep.length == 1 && tp.length == 1) {
      return (ep.first.pos - tp.first.pos).distance < thresh;
    }
    if (ep.length == 1) return _pointToPolylineDist(ep.first.pos, tp) < thresh;
    if (tp.length == 1) return _pointToPolylineDist(tp.first.pos, ep) < thresh;
    for (var i = 0; i + 1 < ep.length; i++) {
      for (var j = 0; j + 1 < tp.length; j++) {
        if (_segSegDist(ep[i].pos, ep[i + 1].pos, tp[j].pos, tp[j + 1].pos) <
            thresh) {
          return true;
        }
      }
    }
    return false;
  }

  double _pointToPolylineDist(ui.Offset p, List<StrokePoint> pts) {
    if (pts.length == 1) return (p - pts.first.pos).distance;
    var best = double.infinity;
    for (var j = 0; j + 1 < pts.length; j++) {
      best = math.min(best, _pointSegDist(p, pts[j].pos, pts[j + 1].pos));
    }
    return best;
  }

  double _pointSegDist(ui.Offset p, ui.Offset a, ui.Offset b) {
    final ab = b - a;
    final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (len2 == 0) return (p - a).distance;
    var t = ((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / len2;
    t = t.clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }

  double _segSegDist(ui.Offset p1, ui.Offset p2, ui.Offset q1, ui.Offset q2) {
    final d3 = p2 - p1;
    final d2 = q2 - q1;
    final denom = d3.dx * d2.dy - d3.dy * d2.dx;
    if (denom != 0) {
      final qp = q1 - p1;
      final t = (qp.dx * d2.dy - qp.dy * d2.dx) / denom;
      final u = (qp.dx * d3.dy - qp.dy * d3.dx) / denom;
      if (t >= 0 && t <= 1 && u >= 0 && u <= 1) return 0;
    }
    final d = _pointSegDist;
    return math.min(
      math.min(d(p1, q1, q2), d(p2, q1, q2)),
      math.min(d(q1, p1, p2), d(q2, p1, p2)),
    );
  }
}
