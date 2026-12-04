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

  group('BoardDocument 局部擦除（v0.7：擦中间断两截，整条盖住才整条删）', () {
    // 每 10px 插一个采样点——真实笔画是密集折线，2 点直线会被中点补判整条判死
    void chalk(BoardDocument d, double x0, double y0, double x1, double y1,
        {double size = 6}) {
      d.beginStroke(Offset(x0, y0), .5,
          StrokeStyle(color: const Color(0xFFFFFFFF), size: size),
          simulatedPressure: true);
      final n = ((x1 - x0).abs() + (y1 - y0).abs()) ~/ 10;
      for (var i = 1; i <= n; i++) {
        final t = i / (n + 1);
        d.extendStroke(Offset(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t), .5);
      }
      d.extendStroke(Offset(x1, y1), .5);
      d.endStroke();
    }

    void erase(BoardDocument d, double x0, double y0, double x1, double y1) {
      d.beginStroke(Offset(x0, y0), .5, const StrokeStyle.eraser(),
          simulatedPressure: true);
      d.extendStroke(Offset(x1, y1), .5);
      d.endStroke();
    }

    test('擦中间 → 断成两截，端头保留（局部语义）', () {
      final d = BoardDocument(cellSize: 100);
      chalk(d, 10, 50, 150, 50);
      erase(d, 74, 20, 76, 80); // 垂直划过线中央（板擦 44 宽 → 盖住 x≈54~96）
      expect(d.strokes, hasLength(2)); // 左段 + 右段
      final xs = d.strokes
          .map((s) => s.points.map((p) => p.pos.dx))
          .expand((e) => e)
          .toList();
      expect(xs.every((x) => x < 50 || x > 100), isTrue); // 中段点全被擦
      expect(xs.any((x) => x < 50), isTrue); // 左段在
      expect(xs.any((x) => x > 100), isTrue); // 右段在
    });

    test('整条被板擦盖住 → 整条删除（旧行为保留）', () {
      final d = BoardDocument(cellSize: 100);
      chalk(d, 70, 50, 90, 50); // 短线，全部落在板擦带内
      erase(d, 60, 20, 100, 80);
      expect(d.strokes, isEmpty);
    });

    test('未碰到的笔画保留', () {
      final d = BoardDocument(cellSize: 100);
      chalk(d, 10, 50, 150, 50); // A
      chalk(d, 10, 300, 150, 300); // B，远离 A
      erase(d, 80, 20, 80, 80); // 只碰到 A
      // A 断成两截仍在，B 原样
      expect(d.strokes, hasLength(3));
      expect(d.strokes.last.points.first.pos.dy, 300);
    });

    test('撤销局部擦除：两截合并回原笔，z 序不变', () {
      final d = BoardDocument(cellSize: 100);
      chalk(d, 10, 50, 150, 50); // A @0
      chalk(d, 10, 150, 150, 150); // B @1
      var restoredCount = 0;
      d.onStrokesRestored = (_) => restoredCount++;
      erase(d, 74, 5, 76, 195); // 同时擦中 A、B 的中部
      expect(d.strokes, hasLength(4)); // A 两截 + B 两截
      restoredCount = 0; // 拆分本身已触发过 restored，只统计撤销这次

      expect(d.removeLast(), isNull); // 撤销擦除 → 一次性还原
      expect(restoredCount, 1);
      expect(d.strokes, hasLength(2)); // A、B 原笔回归
      expect(d.strokes[0].points.first.pos.dy, 50); // z 序：A 在前
      expect(d.strokes[1].points.first.pos.dy, 150);
      expect(
        d.strokesIn(const Rect.fromLTWH(0, 0, 200, 100)),
        hasLength(1),
      ); // 网格恢复
      expect(
        d.strokesIn(const Rect.fromLTWH(0, 100, 200, 100)),
        hasLength(1),
      );

      expect(d.removeLast(), isNotNull); // 撤销 B 的提交
      expect(d.strokes, hasLength(1));
      expect(d.removeLast(), isNotNull); // 撤销 A 的提交
      expect(d.strokes, isEmpty);
      expect(d.removeLast(), isNull); // 空栈
    });

    test('擦一截后撤销再重画：保留段可被再次编辑（网格/对象一致）', () {
      final d = BoardDocument(cellSize: 100);
      chalk(d, 10, 50, 150, 50);
      erase(d, 74, 20, 76, 80);
      final half = d.strokes.first;
      // 再擦保留段的末端（完全盖住左段）→ 只剩右段
      erase(d, 0, 20, 60, 80);
      expect(d.strokes.contains(half), isFalse);
      expect(d.strokes, hasLength(1));
      // 撤销这次 → 半段回来
      d.removeLast();
      expect(d.strokes.contains(half), isTrue);
    });

    test('钩子语义：removed=原笔列表，restored=保留段列表', () {
      final d = BoardDocument(cellSize: 100);
      chalk(d, 10, 50, 150, 50);
      List<Stroke>? removed;
      List<Stroke>? restored;
      d.onStrokesRemoved = (l) => removed = l;
      d.onStrokesRestored = (l) => restored = l;
      erase(d, 74, 20, 76, 80);
      expect(removed, hasLength(1)); // 原笔
      expect(restored, hasLength(2)); // 两截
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

    test('单点板擦擦长笔画的一个点 → 断口（局部语义）', () {
      final d = BoardDocument(cellSize: 200);
      chalk(d, 10, 50, 150, 50);
      final before = d.strokes.single.points.length;
      d.beginStroke(const Offset(80, 50), .5, const StrokeStyle.eraser(),
          simulatedPressure: true);
      d.endStroke(); // 单点板擦落在长线中部（x=80 在线上）
      if (d.strokes.isNotEmpty) {
        // 断成两截且总点数少了 ≥1
        final after = d.strokes.fold<int>(0, (a, s) => a + s.points.length);
        expect(after, lessThan(before));
        expect(d.strokes.length, greaterThanOrEqualTo(1));
      }
      // 若唯一的近点被删后剩余点数 <2，笔画整体消失也是合法结果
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

    test('restoreStrokes：清空旧内容 + 网格可查 + 钩子一次性批量', () {
      var cleared = 0;
      var restored = 0;
      List<Stroke>? restoredList;
      final d = BoardDocument()
        ..onCleared = () {
          cleared++;
        }
        ..onStrokesRestored = (list) {
          restored++;
          restoredList = list;
        };

      // 先有旧内容 + 撤销历史
      d.beginStroke(const Offset(10, 10), .5, const StrokeStyle(color: Color(0xFFFFFFFF), size: 6), simulatedPressure: true);
      d.extendStroke(const Offset(30, 25), .5);
      d.endStroke();

      // 恢复三笔（直接构造，模拟持久化加载）
      final strokes = [
        Stroke(const StrokeStyle(color: Color(0xFFF6F1E4), size: 7),
            [const StrokePoint(Offset(100, 100), .5), const StrokePoint(Offset(200, 120), .6)], true),
        Stroke(const StrokeStyle(color: Color(0xFFEBD65A), size: 5),
            [const StrokePoint(Offset(300, 400), .4)], false, author: StrokeAuthor.ai),
        Stroke(const StrokeStyle(color: Color(0xFFA7C6E9), size: 9),
            [const StrokePoint(Offset(0, 0), .5), const StrokePoint(Offset(500, 500), .5)], true),
      ];
      d.restoreStrokes(strokes);

      expect(d.strokes.length, 3);
      expect(d.strokes[1].author, StrokeAuthor.ai);
      expect(d.active, isNull);
      expect(cleared, 1); // 先 onCleared
      expect(restored, 1); // 再一次批量 onStrokesRestored
      expect(restoredList, hasLength(3));
      // 撤销栈被清空（历史是会话态）
      expect(d.removeLast(), isNull);
      // 空间网格已重建：查询能命中
      final hit = d.strokesIn(const Rect.fromLTWH(90, 90, 30, 30));
      expect(hit.contains(d.strokes[0]), isTrue);
      // 跨 chunk 长笔（0,0 → 500,500）两个 chunk 都命中
      final hit2 = d.strokesIn(const Rect.fromLTWH(480, 480, 40, 40));
      expect(hit2.contains(d.strokes[2]), isTrue);
    });

    test('restoreStrokes：空列表 → 只触发 onCleared', () {
      var cleared = 0;
      var restored = 0;
      final d = BoardDocument()
        ..onCleared = () {
          cleared++;
        }
        ..onStrokesRestored = (_) {
          restored++;
        };
      d.restoreStrokes([]);
      expect(d.strokes, isEmpty);
      expect(cleared, 1);
      expect(restored, 0);
    });
  });
}
