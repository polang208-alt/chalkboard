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

    test('板擦笔画标记与光标生命周期', () {
      final d = BoardDocument();
      d.beginStroke(const Offset(20, 20), .5, const StrokeStyle.eraser(),
          simulatedPressure: true);
      expect(d.eraserCursor, isNotNull);
      d.extendStroke(const Offset(60, 40), .5);
      expect(d.eraserCursor, const Offset(60, 40));
      d.endStroke();
      expect(d.eraserCursor, isNull);
      expect(d.strokes.first.style.eraser, isTrue);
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
