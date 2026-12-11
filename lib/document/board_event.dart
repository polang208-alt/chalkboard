import '../engine/stroke.dart';

/// 文档编辑事件（v2 的可回放日志）。
///
/// 只记录**已提交**的变更：活跃笔画逐点追加不产生事件，抬笔才产生一条。
/// 事件带 revision，持久化时按快照 rev 过滤重放；顺序即文档 z 序语义。
sealed class BoardEvent {
  final int revision;
  const BoardEvent(this.revision);
}

/// journal 中的一条：板号（-1 = 无限画布）+ 事件。
class JournalEntry {
  final int board;
  final BoardEvent event;
  const JournalEntry(this.board, this.event);
}

/// 新增一笔（追加到末尾）。
class StrokesAdded extends BoardEvent {
  final Stroke stroke;
  const StrokesAdded(super.revision, this.stroke);
}

/// 按 id 删除（撤销落笔/AI 移除）。
class StrokesRemoved extends BoardEvent {
  final List<String> ids;
  const StrokesRemoved(super.revision, this.ids);
}

/// 在指定下标处替换（擦除拆段 / 撤销擦除）。保 z 序。
class StrokesReplaced extends BoardEvent {
  final List<ReplaceUnit> units;
  const StrokesReplaced(super.revision, this.units);
}

class ReplaceUnit {
  final int index;
  final List<String> removedIds;
  final List<Stroke> added;
  const ReplaceUnit(this.index, this.removedIds, this.added);
}

/// 按 id 更新点位（AI 移动 / 撤销移动）。
class StrokesTransformed extends BoardEvent {
  final Map<String, List<StrokePoint>> points;
  const StrokesTransformed(super.revision, this.points);
}

/// 清空当前文档。
class BoardCleared extends BoardEvent {
  const BoardCleared(super.revision);
}

/// 把事件重放到一份笔画列表上（纯函数；存储层启动回放用）。
///
/// [revision] 是快照的 revision，事件 revision ≤ 它的会被跳过。
List<Stroke> replayStrokes(
  List<Stroke> initial,
  Iterable<BoardEvent> events, {
  int revision = 0,
  void Function(int rev)? onRevision,
}) {
  final list = List<Stroke>.of(initial);
  var rev = revision;
  for (final e in events) {
    if (e.revision <= revision) continue;
    switch (e) {
      case StrokesAdded(:final stroke):
        if (!list.any((s) => s.id == stroke.id)) list.add(stroke);
      case StrokesRemoved(:final ids):
        final set = ids.toSet();
        list.removeWhere((s) => set.contains(s.id));
      case StrokesReplaced(:final units):
        for (final u in units) {
          final removed = u.removedIds.toSet();
          list.removeWhere((s) => removed.contains(s.id));
          final at = u.index.clamp(0, list.length);
          // 幂等：journal 里可能含重复行（同一条事件被追加过多次），
          // 已存在的 id 不再插入，否则重启回放会多出重复笔画。
          final fresh = <Stroke>[
            for (final s in u.added)
              if (!list.any((e) => e.id == s.id)) s,
          ];
          list.insertAll(at, fresh);
        }
      case StrokesTransformed(:final points):
        for (final s in list) {
          final p = points[s.id];
          if (p == null) continue;
          s.points
            ..clear()
            ..addAll(p);
        }
      case BoardCleared():
        list.clear();
    }
    rev = e.revision;
  }
  onRevision?.call(rev);
  return list;
}

/// 供 UI/AI 调试的简短描述。
String describeEvent(BoardEvent e) => switch (e) {
      StrokesAdded(:final stroke) => 'add ${stroke.id}',
      StrokesRemoved(:final ids) => 'remove ${ids.length}',
      StrokesReplaced(:final units) =>
        'replace ${units.fold<int>(0, (n, u) => n + u.added.length)}',
      StrokesTransformed(:final points) => 'transform ${points.length}',
      BoardCleared() => 'clear',
    };

/// 事件里点位深拷贝（避免与文档共享可变列表）。
List<StrokePoint> copyPoints(List<StrokePoint> points) =>
    [for (final p in points) StrokePoint(p.pos, p.pressure)];
