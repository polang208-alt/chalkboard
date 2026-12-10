import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../engine/stroke.dart';
import 'board_event.dart';

/// 被撤销的笔画及其影响的空间格子（引擎层据此失效栅格缓存）。
class RemovedStroke {
  final Stroke stroke;
  final List<String> cells;
  const RemovedStroke(this.stroke, this.cells);
}

/// 撤销栈的操作记录：提交一笔，或一次局部擦除（若干单元，含原下标与保留段）。
class _UndoOp {
  final Stroke? committed;
  final List<Stroke>? batch;
  final List<_EraseUnit> units;
  final Stroke? trail;
  _UndoOp.commit(Stroke s)
      : committed = s,
        batch = null,
        units = const [],
        trail = null;

  /// 一次性导入（涂鸦 / 描摹）：整组笔画作为一个撤销单元。
  _UndoOp.batch(List<Stroke> s)
      : committed = null,
        batch = s,
        units = const [],
        trail = null;

  /// 局部擦除：碰到的原笔 → 拆成保留段（parts 为空 = 整条被擦）。
  /// [trail] 为这次擦除手势的轨迹，撤销时一并撤掉。
  _UndoOp.erase2(this.units, this.trail)
      : committed = null,
        batch = null;
}

/// 一次局部擦除单元：原笔画 + 它当时在文档里的下标 + 替换它的保留段。
class _EraseUnit {
  final Stroke orig;
  final int index;
  final List<Stroke> parts;
  const _EraseUnit(this.orig, this.index, this.parts);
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

  /// 本次 flush 之后尚未落盘的编辑事件（journal 用）。
  final List<BoardEvent> _pendingEvents = [];

  /// 文档修订号：任何影响内容/撤销栈的变更都单调 +1。
  /// 语义缓存、AI 快照、journal 都以它为失效/排序依据。
  int revision = 0;

  Stroke? active;
  double activeLen = 0; // 活跃笔画累计长度（双指手势"误触放弃"判据）
  ui.Offset? eraserCursor;

  /// 本次会话的擦除轨迹（session-only，不写入磁盘）。
  ///
  /// 板擦笔画本身不入 [strokes]（几何擦除后即丢弃），但 AI 观察层需要知道
  /// "这里刚被用户擦掉过"，否则会把擦除误当成空白、甚至主动复原内容。
  /// 只保留最近 [maxEraseTrails] 次手势，撤销擦除时同步移除对应轨迹。
  final List<Stroke> eraseTrails = <Stroke>[];
  static const int maxEraseTrails = 32;

  // 引擎层订阅的变更钩子（在 notifyListeners 之前调用，保证重绘时缓存已更新）
  void Function(Stroke stroke)? onStrokeCommitted;
  void Function(List<Stroke> strokes)? onStrokesRemoved;
  void Function(List<Stroke> strokes)? onStrokesRestored;

  /// 批量变换（移动/恢复点位）。oldBounds = 变换前的包围盒（模式2 chunk 失效用）。
  void Function(List<Stroke> strokes, List<ui.Rect> oldBounds)?
      onStrokesTransformed;
  void Function()? onCleared;

  /// 撤销操作栈（提交 / 擦除 / 批量导入三类操作，LIFO）。
  final List<_UndoOp> _ops = [];

  /// 重做栈：[removeLast] 弹出的操作压入此处，[redoLast] 按逆序重放。
  /// 任何绕过操作栈直接改动内容的编辑（AI 变换/移除、批量重放）都会清空它，
  /// 标准语义：编辑之后不能跨过新编辑重做。
  final List<_UndoOp> _redoOps = [];

  /// 非 null 时表示正在批量导入；期间提交的笔画会合成一个撤销单元。
  List<Stroke>? _batchStrokes;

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
    active = Stroke(
        style, <StrokePoint>[StrokePoint(p, pressure)], simulatedPressure,
        author: author);
    activeLen = 0;
    if (style.eraser) eraserCursor = p;
    revision++;
    notifyListeners();
  }

  void extendStroke(ui.Offset p, double pressure) {
    final a = active;
    if (a == null) return;
    activeLen += (p - a.points.last.pos).distance;
    a.points.add(StrokePoint(p, pressure));
    if (a.style.eraser) eraserCursor = p;
    revision++;
    notifyListeners();
  }

  /// 提交当前笔画（注册空间网格 + 触发引擎烘焙钩子）。
  ///
  /// 局部擦除：板擦笔画不入文档——抬笔时按几何拆分碰到的粉笔笔画
  /// （擦中间 → 断成两截；整条被盖住才整条删）。返回 null。
  Stroke? endStroke() {
    final a = active;
    if (a == null) return null;
    active = null;
    eraserCursor = null;

    if (a.style.eraser) {
      final old = _applyErase(a);
      revision++;
      if (old.isNotEmpty) {
        _pendingEvents.add(StrokesReplaced(revision, [
          for (final u in old)
            ReplaceUnit(u.index, [u.orig.id],
                [for (final p in u.parts) p]),
        ]));
      }
      notifyListeners();
      return null;
    }

    strokes.add(a);
    _register(a);
    final batch = _batchStrokes;
    if (batch != null) {
      batch.add(a);
    } else {
      _ops.add(_UndoOp.commit(a));
      _redoOps.clear(); // 新编辑使重做失效
    }
    onStrokeCommitted?.call(a);
    revision++;
    _pendingEvents.add(StrokesAdded(revision, a));
    notifyListeners();
    return a;
  }

  void cancelActive() {
    active = null;
    eraserCursor = null;
    revision++;
    notifyListeners();
  }

  /// 把接下来提交的若干笔画合并成一个撤销单元。
  /// 与引擎层 beginImport/endImport 配对使用，调用方必须 try/finally 收口。
  void beginBatch() {
    _batchStrokes = <Stroke>[];
  }

  void endBatch() {
    final b = _batchStrokes;
    _batchStrokes = null;
    if (b == null || b.isEmpty) return;
    _redoOps.clear(); // 新编辑使重做失效
    if (b.length == 1) {
      _ops.add(_UndoOp.commit(b.first));
    } else {
      _ops.add(_UndoOp.batch(b));
    }
  }

  /// 重做上一步撤销的操作（与 [removeLast] 互为逆操作）。
  /// 重放顺序与当初一致：commit/batch 追加到 z 序末尾，擦除按原下标还原保留段。
  void redoLast() {
    if (_redoOps.isEmpty) return;
    final op = _redoOps.removeLast();
    final batch = op.batch;
    if (batch != null) {
      for (final s in batch) {
        strokes.add(s);
        _register(s);
        onStrokeCommitted?.call(s); // 逐笔增量烘焙：追加在末尾，z 序正确
      }
      _ops.add(op);
      revision++;
      _pendingEvents.add(StrokesAdded(revision, batch.first));
      notifyListeners();
      return;
    }
    final committed = op.committed;
    if (committed != null) {
      strokes.add(committed);
      _register(committed);
      onStrokeCommitted?.call(committed);
      _ops.add(op);
      revision++;
      _pendingEvents.add(StrokesAdded(revision, committed));
      notifyListeners();
      return;
    }
    if (op.units.isNotEmpty) {
      // 重做局部擦除：按当初的顺序把 orig 换回保留段。
      final removedOrig = <Stroke>[];
      final restoredParts = <Stroke>[];
      for (final u in op.units) {
        final oi = strokes.indexOf(u.orig);
        if (oi >= 0) strokes.removeAt(oi);
        for (final p in u.parts) {
          final i = strokes.indexOf(p);
          if (i >= 0) strokes.removeAt(i);
        }
        _unregister(u.orig);
        removedOrig.add(u.orig);
        for (final p in u.parts) {
          strokes.insert(u.index, p);
          _register(p);
          restoredParts.add(p);
        }
      }
      onStrokesRemoved?.call(removedOrig);
      onStrokesRestored?.call(restoredParts);
      if (op.trail != null) {
        eraseTrails.add(op.trail!);
        if (eraseTrails.length > maxEraseTrails) {
          eraseTrails.removeAt(0);
        }
      }
      _ops.add(op);
      revision++;
      _pendingEvents.add(StrokesReplaced(revision, [
        for (final u in op.units)
          ReplaceUnit(u.index, [u.orig.id], [for (final p in u.parts) p]),
      ]));
      notifyListeners();
    }
  }

  bool get canRedo => _redoOps.isNotEmpty;

  bool get canUndo => _ops.isNotEmpty;

  /// 撤销上一步操作。
  ///
  /// 上一步是提交 → 移除该笔（返回 RemovedStroke）；
  /// 上一步是擦除 → 把被删笔画按原下标放回（LIFO 保证下标仍有效），返回 null。
  RemovedStroke? removeLast() {
    if (_ops.isEmpty) return null;
    final op = _ops.removeLast();
    // 压入重做栈（真正改动过内容的操作才有资格被重做）。
    final batch = op.batch;
    if (batch != null) {
      final removed = <Stroke>[];
      final cells = <String>[];
      for (final s in batch.reversed) {
        final i = strokes.lastIndexOf(s);
        if (i < 0) continue;
        strokes.removeAt(i);
        cells.addAll(_unregister(s));
        removed.add(s);
      }
      if (removed.isEmpty) return null;
      _redoOps.add(op);
      onStrokesRemoved?.call(removed);
      revision++;
      _pendingEvents
          .add(StrokesRemoved(revision, [for (final s in removed) s.id]));
      notifyListeners();
      return RemovedStroke(removed.first, cells);
    }
    final committed = op.committed;
    if (committed != null) {
      final i = strokes.lastIndexOf(committed);
      if (i >= 0) {
        strokes.removeAt(i);
        _redoOps.add(op);
      }
      final cells = _unregister(committed);
      if (i >= 0) onStrokesRemoved?.call([committed]);
      revision++;
      _pendingEvents.add(StrokesRemoved(revision, [committed.id]));
      notifyListeners();
      return RemovedStroke(committed, cells);
    }
    if (op.units.isNotEmpty) {
      // 撤销局部擦除：逆序还原每个单元（先应用的单元下标被后应用的插入位移，
      // 逆序撤销时下标恰好还原）。
      final removedParts = <Stroke>[];
      final restored = <Stroke>[];
      for (final u in op.units.reversed) {
        final end = u.index + u.parts.length;
        final structuralOk =
            u.parts.isEmpty || identical(strokes[u.index], u.parts.first);
        if (structuralOk) {
          strokes.removeRange(u.index, end);
        } else {
          // 防御：结构被其他操作扰动时按对象找回
          for (final p in u.parts) {
            final i = strokes.indexOf(p);
            if (i >= 0) strokes.removeAt(i);
          }
        }
        for (final p in u.parts) {
          _unregister(p);
          removedParts.add(p);
        }
        strokes.insert(u.index, u.orig);
        _register(u.orig);
        restored.add(u.orig);
      }
      _redoOps.add(op);
      onStrokesRemoved?.call(removedParts);
      onStrokesRestored?.call(restored);
      if (op.trail != null) eraseTrails.remove(op.trail);
      revision++;
      _pendingEvents.add(StrokesReplaced(revision, [
        for (final u in op.units.reversed)
          ReplaceUnit(u.index, [for (final p in u.parts) p.id], [u.orig]),
      ]));
      notifyListeners();
      return null;
    }
    // 单元列表为空 = 一次没碰到任何笔画的手势：无可撤销内容
    return null;
  }

  /// 清空全部笔画。返回被清空的笔画（供快照/撤销栈扩展用）。
  List<Stroke> clear() {
    final old = List<Stroke>.of(strokes);
    strokes.clear();
    active = null;
    eraserCursor = null;
    eraseTrails.clear();
    _grid.clear();
    _cellsOf.clear();
    _ops.clear();
    _redoOps.clear();
    _batchStrokes = null;
    onCleared?.call();
    revision++;
    _pendingEvents.add(BoardCleared(revision));
    notifyListeners();
    return old;
  }

  /// 批量恢复笔画（持久化加载 / 项目切换用）：清空现内容后按序注入并重建空间网格。
  ///
  /// 语义：
  /// - 撤销栈是会话态，不随持久化恢复（恢复后 undo 无历史，与笔记类应用一致）；
  /// - 通知走 onCleared + onStrokesRestored 一次批量——两种引擎对 restored
  ///   都是全量重放缓存，避免逐笔烘焙；
  /// - 输入 list 不拷贝、直接持有（调用方应传入自建列表，不与活动笔画共享引用）。
  void restoreStrokes(List<Stroke> list, {int revision = 0}) {
    this.revision = revision;
    _pendingEvents.clear();
    strokes.clear();
    active = null;
    eraserCursor = null;
    eraseTrails.clear();
    _grid.clear();
    _cellsOf.clear();
    _ops.clear();
    _redoOps.clear();
    _batchStrokes = null;
    for (final s in list) {
      strokes.add(s);
      _register(s);
    }
    onCleared?.call();
    if (list.isNotEmpty) onStrokesRestored?.call(List.of(list));
    notifyListeners();
  }

  // ---------------- AI 整板编辑（v0.5：批量变换 + 装饰管理） ----------------

  /// 批量平移笔画（AI 粗稿整理）。重新注册空间网格并触发缓存失效。
  /// 不进撤销栈——AI 编辑的撤销走独立的 AiEditRecord（右下角 ↩ 按钮）。
  void transformStrokes(Map<Stroke, ui.Offset> deltas) {
    if (deltas.isEmpty) return;
    _redoOps.clear(); // 绕过操作栈的编辑使重做失效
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
    revision++;
    _pendingEvents.add(StrokesTransformed(revision, {
      for (final s in moved) s.id: copyPoints(s.points),
    }));
    notifyListeners();
  }

  /// 恢复笔画点位（AI 撤销：把移动过的笔画写回旧坐标）。
  void applyStrokePoints(Map<Stroke, List<StrokePoint>> old) {
    _redoOps.clear(); // 绕过操作栈的编辑使重做失效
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
    revision++;
    _pendingEvents.add(StrokesTransformed(revision, {
      for (final s in moved) s.id: copyPoints(s.points),
    }));
    notifyListeners();
  }

  /// 按对象移除笔画（AI 撤销其装饰；不进撤销栈）。
  void removeStrokes(List<Stroke> list) {
    _redoOps.clear(); // 绕过操作栈的编辑使重做失效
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
    revision++;
    _pendingEvents
        .add(StrokesRemoved(revision, [for (final s in removed) s.id]));
    notifyListeners();
  }

  /// 取走尚未落盘的事件（调用方保存成功后丢弃；失败应重新排队）。
  List<BoardEvent> drainEvents() {
    final out = List<BoardEvent>.of(_pendingEvents);
    _pendingEvents.clear();
    return out;
  }

  /// 把事件放回待落盘队列（保存失败时调用，保持顺序）。
  void requeueEvents(List<BoardEvent> events) {
    if (events.isEmpty) return;
    _pendingEvents.insertAll(0, events);
  }

  /// 启动回放：按事件恢复内容，不产生 undo/事件。
  void applyEvents(Iterable<BoardEvent> events) {
    final merged = replayStrokes(strokes, events, revision: revision);
    var maxRev = revision;
    for (final e in events) {
      if (e.revision > maxRev) maxRev = e.revision;
    }
    strokes
      ..clear()
      ..addAll(merged);
    _grid.clear();
    _cellsOf.clear();
    for (final s in strokes) {
      _register(s);
    }
    revision = maxRev;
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
      'bounds': b == null ? null : [b.left, b.top, b.width, b.height],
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

  // ---------------- 矢量擦除（几何判定，v0.7 局部擦除） ----------------

  /// 应用一次板擦抬笔：碰到的粉笔按几何拆段（擦中间 → 断成两截），
  /// 整条被盖住才整条删。一次手势的所有命中合并为一个撤销操作。
  List<_EraseUnit> _applyErase(Stroke eraser) {
    final candidates = strokesIn(strokeBounds(eraser));
    final plans = <Stroke, List<Stroke>>{}; // 空列表 = 整条删；null = 未命中
    for (final s in candidates) {
      if (identical(s, eraser) || s.style.eraser) continue;
      final plan = _splitPlan(eraser, s);
      if (plan == null) continue;
      plans[s] = plan;
    }
    if (plans.isEmpty) return const [];

    // 按文档序应用；每单元的下标在应用时刻现查（前面的插入会位移后面的）。
    final order = plans.keys.toList()
      ..sort((x, y) => strokes.indexOf(x).compareTo(strokes.indexOf(y)));
    final units = <_EraseUnit>[];
    final restoredParts = <Stroke>[];
    for (final s in order) {
      final idx = strokes.indexOf(s);
      _unregister(s);
      strokes.removeAt(idx);
      final parts = plans[s]!;
      if (parts.isNotEmpty) {
        strokes.insertAll(idx, parts);
        for (final p in parts) {
          _register(p);
        }
        restoredParts.addAll(parts);
      }
      units.add(_EraseUnit(s, idx, parts));
    }
    _ops.add(_UndoOp.erase2(units, eraser));
    eraseTrails.add(eraser);
    if (eraseTrails.length > maxEraseTrails) {
      eraseTrails.removeAt(0);
    }
    onStrokesRemoved?.call(List.of(units.map((u) => u.orig)));
    if (restoredParts.isNotEmpty) onStrokesRestored?.call(restoredParts);
    return units;
  }

  /// 拆段计划：null = 未碰到；空列表 = 整条被擦；否则为保留段（同风格/作者/z 语义）。
  List<Stroke>? _splitPlan(Stroke eraser, Stroke target) {
    final thresh = (eraser.style.size + target.style.size) / 2 + 1.5;
    if (!strokeBounds(eraser).inflate(thresh).overlaps(strokeBounds(target))) {
      return null;
    }
    final ep = eraser.points;
    final tp = target.points;
    if (ep.isEmpty || tp.isEmpty) return null;
    if (tp.length == 1) {
      return _nearPolyline(tp.first.pos, ep, thresh) ? const <Stroke>[] : null;
    }
    if (ep.length == 1) {
      // 单点板擦：只擦最近的一个点（近似旧单点行为）
      var nearest = -1;
      var best = thresh;
      for (var i = 0; i < tp.length; i++) {
        final d = (tp[i].pos - ep.first.pos).distance;
        if (d < best) {
          best = d;
          nearest = i;
        }
      }
      if (nearest < 0) return null;
      final erased = List<bool>.filled(tp.length, false);
      erased[nearest] = true;
      return _partsFrom(tp, erased, target);
    }
    final erased = List<bool>.filled(tp.length, false);
    for (var i = 0; i < tp.length; i++) {
      if (_nearPolyline(tp[i].pos, ep, thresh)) erased[i] = true;
    }
    // 长段中点补判：擦除从两点之间穿过、两端点都不在阈值内的情况
    for (var i = 0; i + 1 < tp.length; i++) {
      if (erased[i] || erased[i + 1]) continue;
      final mid = ui.Offset(
        (tp[i].pos.dx + tp[i + 1].pos.dx) / 2,
        (tp[i].pos.dy + tp[i + 1].pos.dy) / 2,
      );
      if (_nearPolyline(mid, ep, thresh)) {
        erased[i] = true;
        erased[i + 1] = true;
      }
    }
    if (!erased.contains(true)) return null;
    return _partsFrom(tp, erased, target);
  }

  /// 按擦除标记把采样点序列切成保留段（连续 ≥2 点成段，孤立点丢弃）。
  List<Stroke> _partsFrom(
      List<StrokePoint> tp, List<bool> erased, Stroke target) {
    final parts = <Stroke>[];
    var run = <StrokePoint>[];
    void flush() {
      if (run.length >= 2) {
        parts.add(Stroke(target.style, List.of(run), target.simulatedPressure,
            author: target.author));
      }
      run = <StrokePoint>[];
    }

    for (var i = 0; i < tp.length; i++) {
      if (erased[i]) {
        flush();
      } else {
        run.add(tp[i]);
      }
    }
    flush();
    return parts;
  }

  /// 点到折线的最小距离是否小于阈值（带早退，长板擦路径不白算）。
  bool _nearPolyline(ui.Offset p, List<StrokePoint> pts, double thresh) {
    if (pts.length == 1) return (p - pts.first.pos).distance < thresh;
    for (var j = 0; j + 1 < pts.length; j++) {
      if (_pointSegDist(p, pts[j].pos, pts[j + 1].pos) < thresh) return true;
    }
    return false;
  }

  double _pointSegDist(ui.Offset p, ui.Offset a, ui.Offset b) {
    final ab = b - a;
    final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (len2 == 0) return (p - a).distance;
    var t = ((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / len2;
    t = t.clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }
}
