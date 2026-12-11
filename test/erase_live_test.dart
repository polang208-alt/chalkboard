import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/document/board_event.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';

const chalk = StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 8);
const eraser = StrokeStyle(color: ui.Color(0x00000000), size: 24, eraser: true);

/// 一条 y 固定的横线：x 从 0 到 200，每 20 一个采样点（局部擦除需要两侧各有 ≥2 点）。
Stroke line(double y) {
  final s = Stroke(chalk, <StrokePoint>[], false);
  for (var x = 0.0; x <= 200.0; x += 20.0) {
    s.points.add(StrokePoint(ui.Offset(x, y), .5));
  }
  return s;
}

BoardDocument docWith(List<Stroke> strokes) =>
    BoardDocument(cellSize: 100)..restoreStrokes(strokes);

/// 从 (100,-60) 落点，划到 (100,0)：正好把 y=0 的线从中间擦断。
void eraseMiddle(BoardDocument d) {
  d.beginStroke(const ui.Offset(100, -60), .5, eraser,
      simulatedPressure: false);
  d.extendStroke(const ui.Offset(100, 0), .5);
}

void main() {
  group('板擦实时擦除（边走边生效）', () {
    test('未抬笔文档已经变化，抬笔只做结算', () {
      final d = docWith([line(0)]);
      d.drainEvents();

      d.beginStroke(const ui.Offset(100, -60), .5, eraser,
          simulatedPressure: false);
      expect(d.erasing, isTrue);
      expect(d.strokes, hasLength(1), reason: '落点离得远：还没碰到');

      d.extendStroke(const ui.Offset(100, 0), .5);
      expect(d.strokes, hasLength(2), reason: '划过线中央 → 立刻断成两截');
      expect(
        d.strokes.every((s) => s.points.every((p) => p.pos.dx != 100)),
        isTrue,
        reason: '板擦路径上的采样点已被擦掉',
      );
      expect(d.strokes.any((s) => s.points.first.pos.dx < 100), isTrue,
          reason: '左段在');
      expect(d.strokes.any((s) => s.points.last.pos.dx > 100), isTrue,
          reason: '右段在');
      expect(d.eraseTrails, isEmpty, reason: '轨迹等抬笔才登记');
      expect(d.drainEvents(), isEmpty, reason: '事件也等抬笔才产生');

      d.endStroke();
      expect(d.erasing, isFalse);
      expect(d.strokes, hasLength(2));
      expect(d.eraseTrails, hasLength(1));
      expect(d.drainEvents().single, isA<StrokesReplaced>());
    });

    test('整次手势只算一次撤销：多段命中后撤销一次全部还原', () {
      final d = docWith([line(0), line(200)]);
      d.beginStroke(const ui.Offset(100, -60), .5, eraser,
          simulatedPressure: false);
      d.extendStroke(const ui.Offset(100, 0), .5);
      d.extendStroke(const ui.Offset(100, 200), .5);
      d.endStroke();
      expect(d.strokes, hasLength(4), reason: '两条线各断成两截');

      expect(d.removeLast(), isNull, reason: '撤销的是擦除，不是落笔');
      expect(d.strokes, hasLength(2));
      expect(d.strokes.first.points.first.pos.dy, 0, reason: 'z 序不变');
      expect(d.strokes.last.points.first.pos.dy, 200);
    });

    test('同一手势两次擦到同一条笔画：撤销仍还原整条原笔', () {
      final d = docWith([line(0)]);
      final orig = d.strokes.single;

      eraseMiddle(d);
      expect(d.strokes, hasLength(2));

      d.extendStroke(const ui.Offset(40, 0), .5); // 往回擦左段
      d.extendStroke(const ui.Offset(-40, 0), .5); // 一路擦到线的左端之外
      d.endStroke();
      expect(d.strokes.any((s) => identical(s, orig)), isFalse);
      expect(
        d.strokes.every((s) => s.points.every((p) => p.pos.dx >= 120)),
        isTrue,
        reason: '左段被整段擦掉，只剩右段',
      );

      d.removeLast();
      expect(d.strokes, hasLength(1));
      expect(identical(d.strokes.single, orig), isTrue,
          reason: '撤销回到手势开始前的那一条');
    });

    test('整次手势只产生一条替换事件，回放结果与文档一致', () {
      final a = line(0), b = line(200);
      final d = docWith([a, b]);
      d.drainEvents();

      d.beginStroke(const ui.Offset(100, -60), .5, eraser,
          simulatedPressure: false);
      d.extendStroke(const ui.Offset(100, 0), .5);
      d.extendStroke(const ui.Offset(100, 200), .5);
      d.endStroke();

      final events = d.drainEvents();
      expect(events, hasLength(1));
      expect(events.single, isA<StrokesReplaced>());
      final replayed = replayStrokes([a, b], events);
      expect(replayed.map((s) => s.id).toList(),
          d.strokes.map((s) => s.id).toList());
    });

    test('手势中途 cancelActive：已擦部分保留，仍是一次可撤销的擦除', () {
      final d = docWith([line(0)]);
      eraseMiddle(d);
      d.cancelActive();

      expect(d.erasing, isFalse);
      expect(d.active, isNull);
      expect(d.strokes, hasLength(2), reason: '已经擦掉的不会凭空回来');

      d.removeLast();
      expect(d.strokes, hasLength(1));
    });

    test('板擦还按着就撤销：先结算手势，再撤销这次擦除', () {
      final d = docWith([line(0)]);
      eraseMiddle(d);

      expect(d.removeLast(), isNull);
      expect(d.erasing, isFalse);
      expect(d.strokes, hasLength(1));
      expect(d.eraseTrails, isEmpty);
    });

    test('空间网格跟着实时拆段走', () {
      final d = docWith([line(0)]);
      final orig = d.strokes.single;
      eraseMiddle(d);

      final hit = d.strokesIn(const ui.Rect.fromLTWH(-10, -10, 220, 20));
      expect(hit, hasLength(2), reason: '网格里只剩两截保留段');
      expect(hit.any((s) => identical(s, orig)), isFalse,
          reason: '原笔已从网格注销');
      expect(hit.every((s) => s.points.every((p) => p.pos.dx != 100)), isTrue,
          reason: '缺口处不再有笔画');
    });

    test('拆段走 onStrokesReplaced（一次通知）', () {
      final d = docWith([line(0)]);
      var replaced = 0;
      var removedCalls = 0;
      d.onStrokesReplaced = (removed, added, region) {
        replaced++;
        expect(removed, hasLength(1), reason: '被拆掉的原笔');
        expect(added, hasLength(2), reason: '两截保留段');
      };
      d.onStrokesRemoved = (_) => removedCalls++;

      eraseMiddle(d);
      d.endStroke();

      expect(replaced, 1);
      expect(removedCalls, 0, reason: '接了新钩子就不再走两段式');
    });

    test('未接新钩子时回退到 removed + restored', () {
      final d = docWith([line(0)]);
      List<Stroke>? removed;
      List<Stroke>? restored;
      d.onStrokesRemoved = (l) => removed = l;
      d.onStrokesRestored = (l) => restored = l;

      eraseMiddle(d);
      d.endStroke();

      expect(removed, hasLength(1));
      expect(restored, hasLength(2));
    });

    test('擦过但没擦到（近失）：不占撤销栈、不留轨迹、不写事件', () {
      final d = docWith([line(0)]);
      d.drainEvents();

      // 板擦 24 / 粉笔 8 → 命中阈值 17.5；在 y=30 处横擦：擦不到，
      // 但会被候选查询（外扩 60）查到——修复前这种手势会白占一次撤销。
      d.beginStroke(const ui.Offset(0, 30), .5, eraser,
          simulatedPressure: false);
      d.extendStroke(const ui.Offset(200, 30), .5);
      d.endStroke();

      expect(d.strokes, hasLength(1));
      expect(d.canUndo, isFalse, reason: '近失不压撤销栈');
      expect(d.eraseTrails, isEmpty, reason: '近失不留擦除轨迹');
      expect(d.drainEvents(), isEmpty, reason: '近失不写 journal 事件');
    });

    test('整条手势都没擦到：不占撤销栈、不留轨迹、不产生事件', () {
      final d = docWith([line(0)]);
      d.drainEvents();

      d.beginStroke(const ui.Offset(600, -60), .5, eraser,
          simulatedPressure: false);
      d.extendStroke(const ui.Offset(600, 60), .5);
      d.endStroke();

      expect(d.strokes, hasLength(1));
      expect(d.eraseTrails, isEmpty);
      expect(d.drainEvents(), isEmpty);
      expect(d.canUndo, isFalse);
    });

    test('擦除是新编辑：重做栈失效', () {
      final d = BoardDocument(cellSize: 100);
      for (final y in [0.0, 200.0]) {
        d.beginStroke(ui.Offset(0, y), .5, chalk, simulatedPressure: false);
        for (var x = 20.0; x <= 200.0; x += 20.0) {
          d.extendStroke(ui.Offset(x, y), .5);
        }
        d.endStroke();
      }
      d.removeLast(); // 撤销第二条 → 重做栈非空
      expect(d.canRedo, isTrue);

      eraseMiddle(d);
      d.endStroke();
      expect(d.canRedo, isFalse);
    });
  });
}
