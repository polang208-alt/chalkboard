import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/engine/board_engine.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';

const chalk = StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 8);
const eraser = StrokeStyle(color: ui.Color(0x00000000), size: 24, eraser: true);

void drawLine(BoardDocument d,
    {double y = 0, StrokeAuthor author = StrokeAuthor.human}) {
  d.beginStroke(ui.Offset(0, y), .5, chalk,
      simulatedPressure: false, author: author);
  for (final x in [50.0, 100.0, 150.0, 200.0]) {
    d.extendStroke(ui.Offset(x, y), .5);
  }
  d.endStroke();
}

void eraseAt(BoardDocument d, double x, {double y = 0}) {
  d.beginStroke(ui.Offset(x, y - 60), .5, eraser, simulatedPressure: false);
  d.extendStroke(ui.Offset(x, y), .5);
  d.extendStroke(ui.Offset(x, y + 60), .5);
  d.endStroke();
}

void main() {
  group('重做（redo）', () {
    test('提交 → 撤销 → 重做：笔画与钩子都回来', () {
      final d = BoardDocument();
      var committed = 0;
      var removed = 0;
      d.onStrokeCommitted = (_) => committed++;
      d.onStrokesRemoved = (_) => removed++;

      drawLine(d);
      expect(d.canUndo, isTrue);
      expect(d.canRedo, isFalse);

      d.removeLast();
      expect(d.strokes, isEmpty);
      expect(d.canRedo, isTrue);
      expect(committed, 1);
      expect(removed, 1);

      d.redoLast();
      expect(d.strokes, hasLength(1));
      expect(d.canRedo, isFalse);
      expect(d.canUndo, isTrue);
      expect(committed, 2, reason: '重放走提交钩子（引擎据此增量烘焙）');
      expect(removed, 1);
    });

    test('撤销后再写新笔画：重做栈失效', () {
      final d = BoardDocument();
      drawLine(d);
      d.removeLast();
      expect(d.canRedo, isTrue);

      drawLine(d);
      expect(d.canRedo, isFalse, reason: '新编辑跨过撤销点，重做必须失效');
      d.redoLast();
      expect(d.strokes, hasLength(1), reason: 'redoLast 对空栈是 no-op');
    });

    test('批量导入（涂鸦/描摹）整组撤销 → 整组重做，z 序正确', () {
      final d = BoardDocument();
      d.beginBatch();
      drawLine(d, y: 0, author: StrokeAuthor.ai);
      drawLine(d, y: 100, author: StrokeAuthor.ai);
      d.endBatch();
      expect(d.strokes, hasLength(2));

      d.removeLast();
      expect(d.strokes, isEmpty);
      d.redoLast();
      expect(d.strokes, hasLength(2));
      expect(d.strokes.first.points.first.pos.dy, 0);
      expect(d.strokes.last.points.first.pos.dy, 100);
    });

    test('批量期间人类自己落笔：各算各的撤销单元，不被 AI 那一轮吞掉', () {
      final d = BoardDocument();
      d.beginBatch();
      drawLine(d, y: 0, author: StrokeAuthor.ai);
      drawLine(d, y: 100); // 用户在 AI 落笔期间写的一笔
      drawLine(d, y: 200, author: StrokeAuthor.ai);
      d.endBatch();
      expect(d.strokes, hasLength(3));

      d.removeLast(); // 只撤 AI 那一轮
      expect(d.strokes, hasLength(1));
      expect(d.strokes.single.points.first.pos.dy, 100);

      d.removeLast(); // 再撤用户那一笔
      expect(d.strokes, isEmpty);
    });

    test('局部擦除：撤销还原整条 → 重做重新拆成两截，轨迹也回来', () {
      final d = BoardDocument();
      drawLine(d);
      eraseAt(d, 100);
      expect(d.strokes.length, 2, reason: '中间被擦断成两截');
      expect(d.eraseTrails.length, 1);

      d.removeLast(); // 撤销擦除
      expect(d.strokes.length, 1);
      expect(d.eraseTrails, isEmpty);

      d.redoLast(); // 重做擦除
      expect(d.strokes.length, 2, reason: '保留段按原下标放回');
      expect(d.eraseTrails.length, 1, reason: '擦除轨迹随重做恢复');

      d.removeLast(); // 再撤销一次仍能回到整条
      expect(d.strokes.length, 1);
      expect(d.eraseTrails, isEmpty);
    });

    test('AI 批量落笔期间用户擦了一下：撤销到底再重做，不越界、不留残段', () {
      final d = BoardDocument();
      // 第一轮 AI
      d.beginBatch();
      drawLine(d, y: 0, author: StrokeAuthor.ai);
      d.endBatch();
      // 第二轮 AI 写到一半，用户用板擦擦断了其中一笔，AI 继续写完
      d.beginBatch();
      drawLine(d, y: 100, author: StrokeAuthor.ai);
      drawLine(d, y: 200, author: StrokeAuthor.ai);
      eraseAt(d, 100, y: 200);
      drawLine(d, y: 300, author: StrokeAuthor.ai);
      d.endBatch();
      expect(d.strokes.length, 5, reason: '1 + 1 + 2（第二笔断成两截）+ 1');

      while (d.canUndo) {
        d.removeLast();
      }
      expect(d.strokes, isEmpty);

      while (d.canRedo) {
        d.redoLast();
      }
      expect(d.strokes.length, 5);
      expect(d.strokes.where((s) => s.points.first.pos.dy == 200), hasLength(2),
          reason: '被擦断的那一笔重做后仍是两截');
      expect(d.eraseTrails.length, 1);
    });

    test('整批重做：一次 onStrokesRestored，不逐笔 onStrokeCommitted', () {
      final d = BoardDocument();
      d.beginBatch();
      drawLine(d, y: 0, author: StrokeAuthor.ai);
      drawLine(d, y: 100, author: StrokeAuthor.ai);
      d.endBatch();
      var committed = 0;
      var restored = 0;
      d.onStrokeCommitted = (_) => committed++;
      d.onStrokesRestored = (_) => restored++;

      d.removeLast();
      d.redoLast();
      expect(d.strokes, hasLength(2));
      expect(committed, 0, reason: '逐笔烘焙会为每一笔分配一张全视口位图');
      expect(restored, 1, reason: '整批一次全量重放');
    });

    test('清空与 AI 变换都使重做失效', () {
      final d = BoardDocument();
      drawLine(d);
      d.removeLast();
      expect(d.canRedo, isTrue);

      d.clear();
      expect(d.canRedo, isFalse);
      d.redoLast();
      expect(d.strokes, isEmpty);

      // AI 变换现在进普通撤销栈，但它仍是一次新编辑：重做必须失效。
      final d2 = BoardDocument();
      drawLine(d2);
      drawLine(d2, y: 100);
      final target = d2.strokes.first;
      d2.removeLast(); // 撤销后一笔，重做栈非空，且第一笔仍可变换
      expect(d2.canRedo, isTrue);
      d2.transformStrokes({target: const ui.Offset(10, 0)});
      expect(d2.canRedo, isFalse, reason: '变换是新编辑，重做必须失效');
    });

    test('AI 移动进普通撤销栈：撤销写回原点位，重做再移动，缓存失效钩子都触发', () {
      final d = BoardDocument();
      drawLine(d);
      final s = d.strokes.single;
      final before = List.of(s.points);
      var transformed = 0;
      d.onStrokesTransformed = (moved, _) => transformed += moved.length;

      d.transformStrokes({s: const ui.Offset(40, 0)});
      expect(s.points.first.pos, const ui.Offset(40, 0));
      expect(transformed, 1);
      expect(d.canUndo, isTrue, reason: '移动本身占一个撤销位');

      d.removeLast();
      expect(s.points.first.pos, before.first.pos, reason: '撤销：写回移动前');
      expect(transformed, 2, reason: '撤销也要触发缓存失效');
      expect(d.canRedo, isTrue);

      d.redoLast();
      expect(s.points.first.pos, const ui.Offset(40, 0), reason: '重做：写回移动后');
      expect(transformed, 3);
    });
  });

  group('引擎透传', () {
    test('BoardEngine.redoLastStroke 与 canRedo', () {
      final e = BoardEngine(id: 0, useRaster: false);
      drawLine(e.doc);
      e.removeLastStroke();
      expect(e.strokes, isEmpty);
      expect(e.canRedo, isTrue);
      e.redoLastStroke();
      expect(e.strokes, hasLength(1));
      expect(e.canRedo, isFalse);
      e.dispose();
    });
  });
}
