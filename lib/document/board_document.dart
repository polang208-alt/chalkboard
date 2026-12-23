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

/// 撤销栈的操作记录：提交一笔、一次局部擦除，或一次批量变换。
class _UndoOp {
  final Stroke? committed;
  final List<Stroke>? batch;
  final List<_EraseUnit> units;
  final Stroke? trail;

  /// 批量变换（AI 移动已有内容）：[oldPoints] 撤销用，[newPoints] 重做用。
  final Map<Stroke, List<StrokePoint>>? oldPoints;
  final Map<Stroke, List<StrokePoint>>? newPoints;

  _UndoOp.commit(Stroke s)
      : committed = s,
        batch = null,
        units = const [],
        trail = null,
        oldPoints = null,
        newPoints = null;

  /// 一次性导入（涂鸦 / 描摹）：整组笔画作为一个撤销单元。
  _UndoOp.batch(List<Stroke> s)
      : committed = null,
        batch = s,
        units = const [],
        trail = null,
        oldPoints = null,
        newPoints = null;

  /// 局部擦除：碰到的原笔 → 拆成保留段（parts 为空 = 整条被擦）。
  /// [trail] 为这次擦除手势的轨迹，撤销时一并撤掉。
  _UndoOp.erase2(this.units, this.trail)
      : committed = null,
        batch = null,
        oldPoints = null,
        newPoints = null;

  _UndoOp.transform(this.oldPoints, this.newPoints)
      : committed = null,
        batch = null,
        units = const [],
        trail = null;

  /// 一轮 AI 编辑 = 同一批落笔（[strokes]）+ 同一批变换（old → new），一次撤销。
  _UndoOp.batchTransform(List<Stroke> strokes, this.oldPoints, this.newPoints)
      : committed = null,
        batch = strokes,
        units = const [],
        trail = null;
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

  /// 擦除拆段：同一批里既有移除（原笔/旧保留段）又有插入（新保留段）。
  ///
  /// 实时擦除一帧可能拆好几次；接了这个钩子，引擎一次失效/重建即可，
  /// 不用先 removed 再 restored 跑两遍全量重放。未接时回退到 removed + restored。
  /// [region] 是这次真正被擦掉的区域（板擦新走过的线段按命中阈值外扩）：
  /// 模式2 只失效相交的 chunk，不必按整条笔画的包围盒失效（长斜笔会近乎整板）。
  void Function(List<Stroke> removed, List<Stroke> added, ui.Rect region)?
      onStrokesReplaced;

  void Function()? onCleared;

  /// 撤销操作栈（提交 / 擦除 / 批量导入 / 批量变换四类操作，LIFO）。
  final List<_UndoOp> _ops = [];

  /// 重做栈：[removeLast] 弹出的操作压入此处，[redoLast] 按逆序重放。
  /// 任何绕过操作栈直接改动内容的编辑（AI 直接改点位、批量重放）都会清空它，
  /// 标准语义：编辑之后不能跨过新编辑重做。
  final List<_UndoOp> _redoOps = [];

  /// 非 null 时表示正在批量导入；期间提交的 AI 笔画会合成一个撤销单元。
  List<Stroke>? _batchStrokes;

  /// 批量嵌套深度：两处异步流程（AI 落笔 / 描摹导入）交错时，
  /// 内层 beginBatch 不再覆盖外层已收集的批次状态，等最外层 endBatch 才结算。
  int _batchDepth = 0;

  /// 批量期间的变换（移动前 / 移动后点位）；[endBatch] 时与批量笔画合成一个撤销单元。
  Map<Stroke, List<StrokePoint>>? _batchOld;
  Map<Stroke, List<StrokePoint>>? _batchNew;

  /// 批量落笔期间结算出的板擦撤销单元：先挂在这里，[endBatch] 时排在批量单元之后。
  List<_UndoOp>? _batchEraseOps;

  /// 正在进行的板擦手势（实时擦除会话）；null = 没有板擦在走。
  _EraseSession? _erase;

  final Map<String, Set<Stroke>> _grid = {};
  final Map<Stroke, List<String>> _cellsOf = {};

  BoardDocument({this.cellSize = 256.0});

  bool get hasActive => active != null;
  bool get isEmpty => strokes.isEmpty && active == null;

  /// 板擦手势进行中：文档正被边走边改写，而替换事件要等抬笔才产生。
  ///
  /// 持久化层据此推迟落盘——手势中途的快照配上抬笔后的事件会错位，
  /// 重启回放会多出重复的保留段。
  bool get erasing => _erase != null;

  // ---------------- 编辑（人类与 AI 走同一扇门） ----------------

  void beginStroke(
    ui.Offset p,
    double pressure,
    StrokeStyle style, {
    required bool simulatedPressure,
    StrokeAuthor author = StrokeAuthor.human,
  }) {
    if (_erase != null) _settleErase(); // 上一手势没抬笔就来了新笔：先结算
    active = Stroke(
        style, <StrokePoint>[StrokePoint(p, pressure)], simulatedPressure,
        author: author);
    activeLen = 0;
    if (style.eraser) {
      eraserCursor = p;
      _erase = _EraseSession(active!, List<Stroke>.of(strokes));
      _eraseLive(p, null); // 落点即擦：点按也要立刻有反馈
    }
    revision++;
    notifyListeners();
  }

  void extendStroke(ui.Offset p, double pressure) {
    final a = active;
    if (a == null) return;
    final prev = a.points.last.pos;
    activeLen += (p - prev).distance;
    a.points.add(StrokePoint(p, pressure));
    if (a.style.eraser) {
      eraserCursor = p;
      _eraseLive(prev, p); // 只拿新走过的这一段去命中，代价与手势长度无关
    }
    revision++;
    notifyListeners();
  }

  /// 提交当前笔画（注册空间网格 + 触发引擎烘焙钩子）。
  ///
  /// 局部擦除：板擦笔画不入文档——命中的粉笔在**手势进行中**就已按几何拆段
  /// （擦中间 → 断成两截；整条被盖住才整条删），抬笔只做结算：
  /// 整次手势登记为一个撤销单元 + 一条擦除轨迹 + 一条替换事件。返回 null。
  Stroke? endStroke() {
    final a = active;
    if (a == null) return null;
    active = null;
    eraserCursor = null;

    if (a.style.eraser) {
      _finishErase();
      revision++;
      notifyListeners();
      return null;
    }

    strokes.add(a);
    _register(a);
    final batch = _batchStrokes;
    if (batch != null && a.author == StrokeAuthor.ai) {
      batch.add(a);
    } else {
      // 批量导入期间用户自己落的一笔不进 AI 的撤销单元：
      // 否则撤销 AI 那一轮会连带撤掉用户自己的笔迹。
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
    if (_erase != null) {
      // 板擦已经边走边改了文档：丢弃手势等于让已擦掉的内容凭空回来。
      // 这里改为结算——已擦部分保留，仍是一次可撤销的擦除。
      _settleErase();
      return;
    }
    active = null;
    eraserCursor = null;
    revision++;
    notifyListeners();
  }

  /// 板擦手势被外部编辑打断（撤销/重做/AI 落笔/批量导入）：
  /// 先结算成一次普通擦除，否则会话里记的下标与保留段会失效。
  void _settleErase() {
    if (_erase == null) return;
    active = null;
    eraserCursor = null;
    _finishErase();
    revision++;
    notifyListeners();
  }

  /// 把接下来提交的若干 AI 笔画合并成一个撤销单元（AI 一轮落笔 = 一次撤销）。
  /// 期间人类自己的落笔仍各自成单元。调用方必须 try/finally 收口。
  void beginBatch() {
    if (_batchDepth > 0) {
      // 嵌套：沿用外层批次（不能清空已收集的笔画/变换，否则先提交的
      // AI 笔画会失去撤销记录），等最外层 endBatch 统一结算。
      _batchDepth++;
      return;
    }
    if (_erase != null) _settleErase();
    _batchDepth = 1;
    _batchStrokes = <Stroke>[];
    _batchOld = null;
    _batchNew = null;
    _batchEraseOps = null;
  }

  void endBatch() {
    if (_batchDepth == 0) return;
    if (_batchDepth > 1) {
      _batchDepth--;
      return;
    }
    _batchDepth = 0;
    final b = _batchStrokes;
    final bo = _batchOld;
    final bn = _batchNew;
    final erases = _batchEraseOps ?? const <_UndoOp>[];
    _batchStrokes = null;
    _batchOld = null;
    _batchNew = null;
    _batchEraseOps = null;
    final strokes = b ?? const <Stroke>[];
    if (strokes.isEmpty && bo == null) {
      // 批量里什么都没落下：期间的擦除照常入栈。
      for (final op in erases) {
        _ops.add(op);
      }
      if (erases.isNotEmpty) {
        _redoOps.clear();
        notifyListeners(); // 撤销栈变了：canUndo / canRedo 的监听者要知道
      }
      return;
    }
    _redoOps.clear(); // 新编辑使重做失效
    if (bo != null && bn != null) {
      // 移动 + 落笔合成一个撤销单元：撤销一次撤掉整轮 AI 编辑。
      _ops.add(_UndoOp.batchTransform(strokes, bo, bn));
    } else if (strokes.length == 1) {
      _ops.add(_UndoOp.commit(strokes.first));
    } else {
      _ops.add(_UndoOp.batch(strokes));
    }
    // 批量期间的擦除排在批量之后：撤销时先还原被擦的笔画，再撤整批；
    // 重做时先整批回来，再重新擦。顺序反过来（「批量 → 擦除 → 批量」交错）
    // 会让擦除单元指向已经不在文档里的笔画，撤销到底再重做就越界。
    for (final op in erases) {
      _ops.add(op);
    }
    // 批量期间单笔提交时撤销栈还没变（整批算一个单元），到这里才入栈：
    // 通知一次，撤销 / 重做的可用态才跟得上。
    notifyListeners();
  }

  /// 重做上一步撤销的操作（与 [removeLast] 互为逆操作）。
  /// 重放顺序与当初一致：commit/batch 追加到 z 序末尾，擦除按原下标还原保留段。
  void redoLast() {
    if (_erase != null) _settleErase();
    if (_redoOps.isEmpty) return;
    final op = _redoOps.removeLast();
    final newPts = op.newPoints;
    if (newPts != null) {
      // 重做批量变换（可能带同一轮的 AI 落笔）：
      // 先把点位写回移动后，再把这批笔画按原顺序追加回去。
      final (moved, oldBounds) = _writePoints(newPts);
      final restored = <Stroke>[];
      final batch = op.batch;
      if (batch != null) {
        for (final s in batch) {
          strokes.add(s);
          _register(s);
          restored.add(s);
        }
        // 整批一次通知引擎全量重放。逐笔增量烘焙会为每一笔分配一张全视口
        // 位图（390×844@3x ≈ 12MB），一轮 AI 几百笔同帧分配会撑爆显存。
        if (restored.isNotEmpty) onStrokesRestored?.call(restored);
      }
      if (moved.isEmpty && restored.isEmpty) return;
      _ops.add(op);
      _afterPointsWritten(moved, oldBounds);
      for (final s in restored) {
        revision++;
        _pendingEvents.add(StrokesAdded(revision, s));
      }
      if (restored.isNotEmpty) notifyListeners();
      return;
    }
    final batch = op.batch;
    if (batch != null) {
      for (final s in batch) {
        strokes.add(s);
        _register(s);
      }
      // 整批一次全量重放（见上）：不逐笔烘焙。
      onStrokesRestored?.call(batch);
      _ops.add(op);
      for (final s in batch) {
        revision++;
        _pendingEvents.add(StrokesAdded(revision, s)); // 逐笔记事件：整批都能回放
      }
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
      // 重做局部擦除：把每个单元的原笔换回保留段，位置取原笔当前所在处
      // （正常情况下就是结算时的下标；结构被扰动时也不会越界）。
      final removedOrig = <Stroke>[];
      final restoredParts = <Stroke>[];
      for (final u in op.units) {
        final oi = strokes.indexOf(u.orig);
        // 原笔已不在文档里（被更早的撤销带走）：这次擦除无从重做，跳过。
        if (oi < 0) continue;
        strokes.removeAt(oi);
        for (final p in u.parts) {
          final i = strokes.indexOf(p);
          if (i >= 0) strokes.removeAt(i);
        }
        _unregister(u.orig);
        removedOrig.add(u.orig);
        for (final p in u.parts) {
          strokes.insert(oi, p);
          _register(p);
          restoredParts.add(p);
        }
      }
      if (removedOrig.isEmpty) return; // 没有可重做的内容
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
  /// 上一步是擦除 → 把被删笔画按原下标放回（LIFO 保证下标仍有效），返回 null；
  /// 上一步是批量变换（可能带同一轮 AI 落笔）→ 撤掉那批笔画并把点位写回移动前。
  RemovedStroke? removeLast() {
    if (_erase != null) _settleErase(); // 板擦还按着就撤销：先把手势结算成一次擦除
    if (_ops.isEmpty) return null;
    final op = _ops.removeLast();
    // 压入重做栈（真正改动过内容的操作才有资格被重做）。
    final oldPts = op.oldPoints;
    if (oldPts != null) {
      // 撤销批量变换（可能带同一轮的 AI 落笔）：
      // 先撤掉这批笔画，再把被移动的笔画写回移动前的点位。
      final removed = <Stroke>[];
      final cells = <String>[];
      final batch = op.batch;
      if (batch != null) {
        for (final s in batch.reversed) {
          final i = strokes.lastIndexOf(s);
          if (i < 0) continue;
          strokes.removeAt(i);
          cells.addAll(_unregister(s));
          removed.add(s);
        }
      }
      final (moved, oldBounds) = _writePoints(oldPts);
      if (removed.isEmpty && moved.isEmpty) return null;
      _redoOps.add(op);
      if (removed.isNotEmpty) {
        onStrokesRemoved?.call(removed);
        revision++;
        _pendingEvents
            .add(StrokesRemoved(revision, [for (final s in removed) s.id]));
      }
      _afterPointsWritten(moved, oldBounds);
      return removed.isEmpty ? null : RemovedStroke(removed.first, cells);
    }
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
        final structuralOk = u.index >= 0 &&
            end <= strokes.length &&
            (u.parts.isEmpty || identical(strokes[u.index], u.parts.first));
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
        strokes.insert(u.index.clamp(0, strokes.length), u.orig);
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
    _erase = null; // 内容整体作废：进行中的板擦会话一并丢弃
    eraseTrails.clear();
    _grid.clear();
    _cellsOf.clear();
    _ops.clear();
    _redoOps.clear();
    _batchStrokes = null;
    _batchOld = null;
    _batchNew = null;
    _batchEraseOps = null;
    _batchDepth = 0;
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
    _erase = null; // 换成另一份内容：进行中的板擦会话一并丢弃
    eraseTrails.clear();
    _grid.clear();
    _cellsOf.clear();
    _ops.clear();
    _redoOps.clear();
    _batchStrokes = null;
    _batchOld = null;
    _batchNew = null;
    _batchEraseOps = null;
    _batchDepth = 0;
    for (final s in list) {
      strokes.add(s);
      _register(s);
    }
    onCleared?.call();
    if (list.isNotEmpty) onStrokesRestored?.call(List.of(list));
    notifyListeners();
  }

  // ---------------- AI 整板编辑（v0.5：批量变换 + 装饰管理） ----------------

  /// 批量平移笔画（AI 整理 / 意图执行的 move 动作）。重新注册空间网格并触发缓存失效。
  /// 整批变换压入普通撤销栈：工具坞的撤销/重做能撤掉 AI 的移动。
  void transformStrokes(Map<Stroke, ui.Offset> deltas) {
    if (deltas.isEmpty) return;
    if (_erase != null) _settleErase();
    final moved = <Stroke>[];
    final oldBounds = <ui.Rect>[];
    final oldPoints = <Stroke, List<StrokePoint>>{};
    final newPoints = <Stroke, List<StrokePoint>>{};
    for (final e in deltas.entries) {
      final s = e.key;
      if (!strokes.contains(s)) continue;
      final d = e.value;
      if (d == ui.Offset.zero) continue;
      oldBounds.add(strokeBounds(s)); // 移动前采集
      oldPoints[s] = copyPoints(s.points);
      for (var i = 0; i < s.points.length; i++) {
        final p = s.points[i];
        s.points[i] = StrokePoint(p.pos + d, p.pressure);
      }
      newPoints[s] = copyPoints(s.points);
      _unregister(s);
      _register(s);
      moved.add(s);
    }
    if (moved.isEmpty) return;
    if (_batchStrokes != null) {
      // 批量期间（AI 一轮编辑）：变换并入同一个撤销单元。
      final bo = _batchOld ??= <Stroke, List<StrokePoint>>{};
      final bn = _batchNew ??= <Stroke, List<StrokePoint>>{};
      for (final e in oldPoints.entries) {
        bo.putIfAbsent(e.key, () => e.value); // 同一条被移动两次：以最初的旧点位为准
      }
      bn.addAll(newPoints);
    } else {
      _ops.add(_UndoOp.transform(oldPoints, newPoints));
    }
    _redoOps.clear(); // 新编辑使重做失效
    onStrokesTransformed?.call(moved, oldBounds);
    revision++;
    _pendingEvents.add(StrokesTransformed(revision, {
      for (final s in moved) s.id: copyPoints(s.points),
    }));
    notifyListeners();
  }

  /// 把一批笔画的点位整体写成给定坐标（撤销 / 重做变换共用）。
  /// 返回 (改动的笔画, 改前包围盒)。
  (List<Stroke>, List<ui.Rect>) _writePoints(
      Map<Stroke, List<StrokePoint>> points) {
    final moved = <Stroke>[];
    final oldBounds = <ui.Rect>[];
    for (final e in points.entries) {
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
    return (moved, oldBounds);
  }

  /// 写入点位后的收尾：失效回调 + 事件 + 通知（撤销 / 重做变换共用）。
  void _afterPointsWritten(List<Stroke> moved, List<ui.Rect> oldBounds) {
    if (moved.isEmpty) return;
    onStrokesTransformed?.call(moved, oldBounds);
    revision++;
    _pendingEvents.add(StrokesTransformed(revision, {
      for (final s in moved) s.id: copyPoints(s.points),
    }));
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
    if (_erase != null) _settleErase();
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
    // 全量替换后必须通知引擎（与 restoreStrokes 同口径）：先清位图/缓存
    // （覆盖被移除的旧笔画区域），再按新笔画集合重建；否则位图/ChunkCache
    // 会停留在旧内容上。
    onCleared?.call();
    if (strokes.isNotEmpty) onStrokesRestored?.call(List<Stroke>.of(strokes));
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

  // ---------------- 矢量擦除（几何判定，v0.7 局部擦除 / v0.9.12 实时生效） ----------------

  /// 候选查询的外扩余量：目标笔宽未知，先宽松取候选，再逐个用精确阈值过滤。
  static const double _eraseQueryPad = 48;

  /// 板擦新走过的一段（[b] 为 null 表示只有落点）：把命中的笔画就地拆段。
  ///
  /// 只拿这一段去命中，代价与手势已经走了多长无关；同一手势里再次擦到某个
  /// 保留段时继续拆它，但归属仍是同一个单元（撤销一次还原整条原笔）。
  void _eraseLive(ui.Offset a, ui.Offset? b) {
    final s = _erase;
    if (s == null) return;
    final eraser = s.eraser;
    final seg = b == null ? ui.Rect.fromPoints(a, a) : ui.Rect.fromPoints(a, b);
    final candSet =
        strokesIn(seg.inflate(eraser.style.size / 2 + _eraseQueryPad)).toSet();
    if (candSet.isEmpty) return;
    // 单趟按文档序取候选（原来的 sort 在比较器里调 indexOf，是 O(k·log k·n)）。
    final ordered = <(int, Stroke)>[
      for (var i = 0; i < strokes.length; i++)
        if (candSet.contains(strokes[i])) (i, strokes[i]),
    ];

    final removed = <Stroke>[];
    final added = <Stroke>[];
    ui.Rect? region;
    // 前面单元的拆段会让后面候选的下标整体位移（+保留段数 -1）。
    var shift = 0;
    for (final (origIndex, target) in ordered) {
      if (identical(target, eraser) || target.style.eraser) continue;
      final thresh = (eraser.style.size + target.style.size) / 2 + 1.5;
      final hitRect = seg.inflate(thresh);
      if (!hitRect.overlaps(strokeBounds(target))) continue;
      final erased = _erasedFlags(target.points, a, b, thresh);
      if (erased == null) continue;
      var at = origIndex + shift;
      if (at < 0 || at >= strokes.length || !identical(strokes[at], target)) {
        at = strokes.indexOf(target); // 防御：结构被扰动时按对象找回
        if (at < 0) continue;
      }
      // 命中之后才建立单元：擦过但没擦到（近失）的手势不占撤销栈、
      // 不留擦除轨迹、不写 journal 事件。
      final unit = s.leaves[target] ?? _adoptEraseUnit(s, target);
      if (unit == null) continue;
      final parts = _partsFrom(target.points, erased, target);
      _unregister(target);
      strokes.removeAt(at);
      s.leaves.remove(target);
      unit.deadIds.add(target.id);
      if (parts.isNotEmpty) {
        strokes.insertAll(at, parts);
        for (final p in parts) {
          _register(p);
          s.leaves[p] = unit;
        }
      }
      unit.parts = _spliced(unit.parts, target, parts);
      shift += parts.length - 1;
      // 外扩 4：保留段的新端点（原来在笔画中段、现在是端点）的笔帽也会变
      final r = hitRect.inflate(4);
      region = region == null ? r : region.expandToInclude(r);
      removed.add(target);
      added.addAll(parts);
    }
    if (removed.isEmpty) return;
    if (onStrokesReplaced != null) {
      onStrokesReplaced!(removed, added, region ?? seg);
    } else {
      // 旧引擎没接新钩子：退回「先 removed 再 restored」的两段式通知。
      onStrokesRemoved?.call(removed);
      if (added.isNotEmpty) onStrokesRestored?.call(added);
    }
  }

  /// 第一次碰到某个笔画：建立单元，记下它在手势开始时的下标。
  _LiveUnit? _adoptEraseUnit(_EraseSession s, Stroke target) {
    final orderIndex = s.order.indexOf(target);
    if (orderIndex < 0) return null; // 手势开始后才进文档的笔画：不纳入本次擦除
    final unit = _LiveUnit(target, orderIndex);
    s.units[target] = unit;
    s.leaves[target] = unit;
    return unit;
  }

  /// 这段板擦擦掉了目标的哪些采样点；null = 没碰到。
  List<bool>? _erasedFlags(
      List<StrokePoint> tp, ui.Offset a, ui.Offset? b, double thresh) {
    if (tp.isEmpty) return null;
    if (tp.length == 1) {
      final hit = b == null
          ? (tp.first.pos - a).distance < thresh
          : _pointSegDist(tp.first.pos, a, b) < thresh;
      return hit ? const <bool>[true] : null;
    }
    final erased = List<bool>.filled(tp.length, false);
    if (b == null) {
      // 单点板擦：只擦最近的一个点（与旧的一次性语义一致）
      var nearest = -1;
      var best = thresh;
      for (var i = 0; i < tp.length; i++) {
        final d = (tp[i].pos - a).distance;
        if (d < best) {
          best = d;
          nearest = i;
        }
      }
      if (nearest < 0) return null;
      erased[nearest] = true;
      return erased;
    }
    var any = false;
    for (var i = 0; i < tp.length; i++) {
      if (_pointSegDist(tp[i].pos, a, b) < thresh) {
        erased[i] = true;
        any = true;
      }
    }
    // 长段中点补判：板擦从两点之间穿过、两端点都不在阈值内的情况
    for (var i = 0; i + 1 < tp.length; i++) {
      if (erased[i] || erased[i + 1]) continue;
      final mid = ui.Offset(
        (tp[i].pos.dx + tp[i + 1].pos.dx) / 2,
        (tp[i].pos.dy + tp[i + 1].pos.dy) / 2,
      );
      if (_pointSegDist(mid, a, b) < thresh) {
        erased[i] = true;
        erased[i + 1] = true;
        any = true;
      }
    }
    return any ? erased : null;
  }

  /// 结算一次板擦手势：整次手势登记为**一个**撤销单元 + 一条擦除轨迹 + 一条替换事件。
  ///
  /// 单元下标在这里统一结算：按手势开始时的顺序排序后，第 i 个单元前面有
  /// （orderIndex - i）条没被碰到的笔画和前面各单元的保留段。这个下标对撤销
  /// （最终文档里块的起点）和 journal 回放（先移除原笔再插入）同时成立。
  void _finishErase() {
    final s = _erase;
    _erase = null;
    if (s == null || s.units.isEmpty) return; // 没擦到：不占撤销栈、不留轨迹
    final units = s.units.values.toList()
      ..sort((x, y) => x.orderIndex.compareTo(y.orderIndex));
    var leavesBefore = 0;
    for (var i = 0; i < units.length; i++) {
      final u = units[i];
      u.index = u.orderIndex - i + leavesBefore;
      leavesBefore += u.parts.length;
    }
    final op = _UndoOp.erase2(
        [for (final u in units) _EraseUnit(u.orig, u.index, List.of(u.parts))],
        s.eraser);
    if (_batchStrokes != null) {
      // AI 批量落笔期间的擦除：先挂起，endBatch 时排在批量单元之后。
      (_batchEraseOps ??= []).add(op);
    } else {
      _ops.add(op);
    }
    _redoOps.clear(); // 擦除是新编辑：重做栈失效
    eraseTrails.add(s.eraser);
    if (eraseTrails.length > maxEraseTrails) {
      eraseTrails.removeAt(0);
    }
    _pendingEvents.add(StrokesReplaced(revision, [
      for (final u in units)
        ReplaceUnit(u.index, [
          u.orig.id,
          // 手势中途拆出来的中间保留段：快照若落在手势中途，回放时也要清掉。
          for (final id in u.deadIds)
            if (id != u.orig.id && !u.parts.any((p) => p.id == id)) id,
        ], List.of(u.parts)),
    ]));
  }

  /// 把 [parts] 里的 [old] 换成 [newParts]（保持块内顺序）。
  List<Stroke> _spliced(
      List<Stroke> parts, Stroke old, List<Stroke> newParts) {
    final out = <Stroke>[];
    for (final p in parts) {
      if (identical(p, old)) {
        out.addAll(newParts);
      } else {
        out.add(p);
      }
    }
    return out;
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

  double _pointSegDist(ui.Offset p, ui.Offset a, ui.Offset b) {
    final ab = b - a;
    final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (len2 == 0) return (p - a).distance;
    var t = ((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / len2;
    t = t.clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }
}

/// 实时擦除会话：一次板擦手势期间，文档边走边被改写。
class _EraseSession {
  final Stroke eraser;

  /// 手势开始时的笔画顺序（只存引用）：单元的原始下标、撤销与事件的下标都由它结算，
  /// 不受手势中途插入/删除保留段的影响。
  final List<Stroke> order;

  /// 原笔 → 单元。同一手势内多次命中同一原笔（含它的保留段）仍算一个单元。
  final Map<Stroke, _LiveUnit> units = {};

  /// 当前在文档里的保留段 → 所属单元（再次命中保留段时继续拆）。
  final Map<Stroke, _LiveUnit> leaves = {};

  _EraseSession(this.eraser, this.order);
}

/// 一个被擦到的原笔：orig 永远留着（撤销时原样放回），parts 是它当前的保留段。
class _LiveUnit {
  final Stroke orig;

  /// 手势开始时原笔在文档里的下标。
  final int orderIndex;

  /// 当前保留段（空 = 整条已被擦掉）。初始就是原笔本身。
  List<Stroke> parts;

  /// 结算后的块起点（手势结束时统一算）。
  int index = 0;

  /// 手势期间被拆掉、且最终不在文档里的笔画 id（事件 removedIds 用）。
  final Set<String> deadIds = {};

  _LiveUnit(this.orig, this.orderIndex) : parts = <Stroke>[orig];
}
