import 'dart:ui' show Color, Offset, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';

void main() {
  group('BoardDocument 编辑生命周期', () {
    test('提交/撤销/清空走钩子，撤销返回受影响 cells', () {
      final d = BoardDocument(cellSize: 100);
      var committed = 0;
      var removed = 0;
      var cleared = 0;
      d.onStrokeCommitted = (_) => committed++;
      d.onStrokesRemoved = (_) => removed++;
      d.onCleared = () => cleared++;

      d.beginStroke(const Offset(10, 10), .5,
          const StrokeStyle(color: Color(0xFFFFFFFF), size: 6),
          simulatedPressure: true);
      d.extendStroke(const Offset(150, 10), .5);
      final s = d.endStroke();

      expect(s, isNotNull);
      expect(committed, 1);
      expect(d.strokes, hasLength(1));

      final r = d.removeLast();
      expect(r, isNotNull);
      expect(r!.cells, containsAll(['0:0', '1:0']));
      expect(removed, 1);

      d.clear();
      expect(cleared, 1);
      expect(d.strokes, isEmpty);
      expect(d.isEmpty, isTrue);
    });

    test('cancelActive 丢弃未提交笔画', () {
      final d = BoardDocument();
      d.beginStroke(const Offset(5, 5), .5,
          const StrokeStyle(color: Color(0xFFFFFFFF), size: 6),
          simulatedPressure: true);
      d.endStroke();
      d.beginStroke(const Offset(50, 50), .5,
          const StrokeStyle(color: Color(0xFFFFFFFF), size: 6),
          simulatedPressure: true);
      d.extendStroke(const Offset(52, 50), .5);
      d.cancelActive();
      expect(d.active, isNull);
      expect(d.strokes, hasLength(1));
    });

    test('板擦光标生命周期（矢量擦除：笔迹不入文档）', () {
      final d = BoardDocument();
      d.beginStroke(const Offset(20, 20), .5, const StrokeStyle.eraser(),
          simulatedPressure: true);
      expect(d.eraserCursor, isNotNull);
      d.extendStroke(const Offset(60, 40), .5);
      expect(d.eraserCursor, const Offset(60, 40));
      d.endStroke();
      expect(d.eraserCursor, isNull);
      expect(d.strokes, isEmpty); // 板擦笔迹不再提交进文档
    });
  });

  group('BoardDocument 矢量擦除', () {
    void chalk(BoardDocument d, double x0, double y0, double x1, double y1) {
      d.beginStroke(Offset(x0, y0), .5,
          const StrokeStyle(color: Color(0xFFFFFFFF), size: 6),
          simulatedPressure: true);
      d.extendStroke(Offset(x1, y1), .5);
      d.endStroke();
    }

    void erase(BoardDocument d, double x0, double y0, double x1, double y1) {
      d.beginStroke(Offset(x0, y0), .5, const StrokeStyle.eraser(),
          simulatedPressure: true);
      d.extendStroke(Offset(x1, y1), .5);
      d.endStroke();
    }

    test('相交粉笔整条删除；板擦笔迹不入文档', () {
      final d = BoardDocument(cellSize: 100);
      chalk(d, 10, 50, 150, 50);
      erase(d, 80, 20, 80, 80); // 垂直划过线中央
      expect(d.strokes, isEmpty);
    });

    test('未碰到的笔画保留', () {
      final d = BoardDocument(cellSize: 100);
      chalk(d, 10, 50, 150, 50); // A
      chalk(d, 10, 300, 150, 300); // B，远离 A
      erase(d, 80, 20, 80, 80); // 只碰到 A
      expect(d.strokes, hasLength(1));
      expect(d.strokes.first.points.first.pos.dy, 300);
    });

    test('撤销擦除恢复笔画与空间网格；LIFO 序正确', () {
      final d = BoardDocument(cellSize: 100);
      chalk(d, 10, 50, 150, 50); // A @0
      chalk(d, 10, 150, 150, 150); // B @1
      var restored = 0;
      d.onStrokesRestored = (_) => restored++;
      erase(d, 80, 5, 80, 195); // 同时擦掉 A、B
      expect(d.strokes, isEmpty);

      expect(d.removeLast(), isNull); // 撤销擦除 → 恢复
      expect(restored, 1);
      expect(d.strokes, hasLength(2));
      expect(
        d.strokesIn(const Rect.fromLTWH(0, 0, 200, 100)),
        hasLength(1),
      ); // A（y=50）网格恢复
      expect(
        d.strokesIn(const Rect.fromLTWH(0, 100, 200, 100)),
        hasLength(1),
      ); // B（y=150）网格恢复

      expect(d.removeLast(), isNotNull); // 撤销 B 的提交
      expect(d.strokes, hasLength(1));
      expect(d.removeLast(), isNotNull); // 撤销 A 的提交
      expect(d.strokes, isEmpty);
      expect(d.removeLast(), isNull); // 空栈
    });

    test('点按擦除（单点板擦命中单点粉笔）', () {
      final d = BoardDocument();
      d.beginStroke(const Offset(100, 100), .5,
          const StrokeStyle(color: Color(0xFFFFFFFF), size: 6),
          simulatedPressure: true);
      d.endStroke(); // 单点粉笔
      d.beginStroke(const Offset(100, 100), .5, const StrokeStyle.eraser(),
          simulatedPressure: true);
      d.endStroke(); // 单点板擦
      expect(d.strokes, isEmpty);
    });
  });

  group('BoardDocument 空间查询', () {
    test('跨 chunk 长笔画命中所有相交 chunk 查询', () {
      final d = BoardDocument(cellSize: 100);
      d.beginStroke(const Offset(10, 50), .5,
          const StrokeStyle(color: Color(0xFFFFFFFF), size: 6),
          simulatedPressure: true);
      d.extendStroke(const Offset(350, 50), .5);
      d.endStroke();

      expect(d.strokesIn(const Rect.fromLTWH(0, 0, 100, 100)), hasLength(1));
      expect(d.strokesIn(const Rect.fromLTWH(250, 0, 100, 100)), hasLength(1));
      expect(d.strokesIn(const Rect.fromLTWH(500, 500, 50, 50)), isEmpty);
    });

    test('撤销后空间网格同步清除', () {
      final d = BoardDocument(cellSize: 100);
      d.beginStroke(const Offset(10, 50), .5,
          const StrokeStyle(color: Color(0xFFFFFFFF), size: 6),
          simulatedPressure: true);
      d.extendStroke(const Offset(150, 50), .5);
      d.endStroke();
      d.removeLast();
      expect(d.strokesIn(const Rect.fromLTWH(0, 0, 200, 100)), isEmpty);
    });
  });

  group('BoardDocument 快照与包围盒', () {
    test('contentBounds 排除板擦、合并粉笔 bbox', () {
      final d = BoardDocument();
      d.beginStroke(const Offset(10, 10), .5,
          const StrokeStyle(color: Color(0xFFFFFFFF), size: 6),
          simulatedPressure: true);
      d.extendStroke(const Offset(110, 130), .5);
      d.endStroke();
      d.beginStroke(const Offset(500, 500), .5, const StrokeStyle.eraser(),
          simulatedPressure: true);
      d.extendStroke(const Offset(600, 600), .5);
      d.endStroke();

      final b = d.contentBounds!;
      expect(b.left, lessThanOrEqualTo(7));
      expect(b.top, lessThanOrEqualTo(7));
      expect(b.right, greaterThanOrEqualTo(113));
      expect(b.bottom, greaterThanOrEqualTo(133));
      expect(b.right, lessThan(400)); // 板擦不算内容
    });

    test('snapshot 可序列化结构', () {
      final d = BoardDocument();
      d.beginStroke(const Offset(10, 10), .5,
          const StrokeStyle(color: Color(0xFFFFFFFF), size: 6),
          simulatedPressure: true);
      d.extendStroke(const Offset(30, 25), .5);
      d.endStroke();

      final snap = d.snapshot();
      expect(snap['count'], 1);
      final list = snap['strokes'] as List;
      expect(list, hasLength(1));
      expect((list.first as Map)['points'], isA<List>());
      expect(snap['bounds'], isNotNull);
    });
  });
}
