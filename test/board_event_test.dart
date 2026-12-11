import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/document/board_event.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';

const chalk = StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 8);
const eraser = StrokeStyle(color: ui.Color(0x00000000), size: 24, eraser: true);

Stroke line(double y) {
  final s = Stroke(chalk, <StrokePoint>[], false);
  s.points.addAll([
    StrokePoint(ui.Offset(0, y), 0.5),
    StrokePoint(ui.Offset(50, y), 0.5),
    StrokePoint(ui.Offset(100, y), 0.5),
    StrokePoint(ui.Offset(150, y), 0.5),
    StrokePoint(ui.Offset(200, y), 0.5),
  ]);
  return s;
}

void main() {
  test('事件记录：新增只记抬笔，活跃笔画不落事件', () {
    final d = BoardDocument();
    d.beginStroke(const ui.Offset(0, 0), .5, chalk, simulatedPressure: false);
    d.extendStroke(const ui.Offset(10, 0), .5);
    expect(d.drainEvents(), isEmpty);
    d.endStroke();
    final events = d.drainEvents();
    expect(events, hasLength(1));
    expect(events.single, isA<StrokesAdded>());
    expect(d.drainEvents(), isEmpty, reason: 'drain 后清空');
  });

  test('擦除拆段 → 替换事件保留下标；回放后 z 序与内容一致', () {
    final a = line(0), b = line(100);
    final d = BoardDocument()..restoreStrokes([a, b]);
    d.drainEvents();

    d.beginStroke(const ui.Offset(50, -50), .5, eraser, simulatedPressure: false);
    d.extendStroke(const ui.Offset(50, 0), .5);
    d.extendStroke(const ui.Offset(50, 50), .5);
    d.endStroke();

    final events = d.drainEvents();
    expect(events.single, isA<StrokesReplaced>());
    final replayed = replayStrokes([a, b], events);
    expect(replayed.map((s) => s.id).toList(),
        d.strokes.map((s) => s.id).toList());
    expect(replayed.length, d.strokes.length);
  });

  test('撤销擦除也能回放：替换事件反向恢复原笔', () {
    final d = BoardDocument()..restoreStrokes([line(0), line(100)]);
    d.drainEvents();
    d.beginStroke(const ui.Offset(50, -50), .5, eraser, simulatedPressure: false);
    d.extendStroke(const ui.Offset(50, 0), .5);
    d.extendStroke(const ui.Offset(50, 50), .5);
    d.endStroke();
    final afterErase = List<Stroke>.of(d.strokes);
    d.drainEvents();

    d.removeLast();
    final events = d.drainEvents();
    final replayed = replayStrokes(afterErase, events);
    expect(replayed.map((s) => s.id).toList(),
        d.strokes.map((s) => s.id).toList());
  });

  test('替换事件重复回放不产生重复笔画（journal 重复行兜底）', () {
    final a = line(0);
    final d = BoardDocument()..restoreStrokes([a]);
    d.drainEvents();
    d.beginStroke(const ui.Offset(50, -50), .5, eraser, simulatedPressure: false);
    d.extendStroke(const ui.Offset(50, 0), .5);
    d.extendStroke(const ui.Offset(50, 50), .5);
    d.endStroke();
    final events = d.drainEvents();

    final once = replayStrokes([a], events);
    final twice = replayStrokes([a], [...events, ...events]);
    expect(twice.map((s) => s.id).toList(), once.map((s) => s.id).toList(),
        reason: '同一条替换事件回放两次，结果必须一致');
  });

  test('移动与清空事件可回放', () {
    final d = BoardDocument()..restoreStrokes([line(0)]);
    d.drainEvents();
    final s = d.strokes.single;
    d.transformStrokes({s: const ui.Offset(10, 20)});
    var events = d.drainEvents();
    var replayed = replayStrokes([s], events);
    expect(replayed.single.points.first.pos, const ui.Offset(10, 20));

    d.clear();
    events = d.drainEvents();
    replayed = replayStrokes(replayed, events);
    expect(replayed, isEmpty);
  });

  test('撤销 / 重做变换都落 StrokesTransformed 事件，回放与文档一致', () {
    final d = BoardDocument()..restoreStrokes([line(0)]);
    d.drainEvents();
    final s = d.strokes.single;

    d.transformStrokes({s: const ui.Offset(10, 20)});
    d.removeLast(); // 撤销移动
    final undone = d.drainEvents();
    expect(undone.whereType<StrokesTransformed>(), hasLength(2),
        reason: '移动 + 撤销移动各一条');
    expect(replayStrokes([s], undone).single.points.first.pos,
        const ui.Offset(0, 0));
    expect(s.points.first.pos, const ui.Offset(0, 0));

    d.redoLast(); // 重做移动
    final redone = d.drainEvents();
    expect(redone.whereType<StrokesTransformed>(), hasLength(1));
    expect(replayStrokes([s], [...undone, ...redone]).single.points.first.pos,
        const ui.Offset(10, 20));
  });

  test('批量重做：整批逐笔记 StrokesAdded，回放后整批都在', () {
    final d = BoardDocument();
    d.beginBatch();
    for (var i = 0; i < 3; i++) {
      d.beginStroke(ui.Offset(0, i * 10.0), .5, chalk,
          simulatedPressure: false, author: StrokeAuthor.ai);
      d.extendStroke(ui.Offset(20, i * 10.0), .5);
      d.endStroke();
    }
    d.endBatch();
    final ids = [for (final s in d.strokes) s.id];

    d.removeLast();
    d.drainEvents();
    d.redoLast();
    final events = d.drainEvents();
    expect(events.whereType<StrokesAdded>(), hasLength(3),
        reason: '不能只记第一笔，否则崩溃重启后整批会丢');
    expect([for (final s in replayStrokes([], events)) s.id], ids);
  });
}
