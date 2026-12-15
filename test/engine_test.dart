import 'dart:ui' show Color, Offset, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/engine/board_engine.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';

void main() {
  const style = StrokeStyle(color: Color(0xFFFFFFFF), size: 6.0);

  group('BoardEngine 笔画机制（栅格关闭）', () {
    test('生命周期：begin -> extend -> end 入列，active 清空', () {
      final e = BoardEngine(id: 0, useRaster: false);
      e.setViewport(const Size(400, 800), 1.0);
      e.beginStroke(const Offset(10, 10), 0.5, style, simulatedPressure: true);
      e.extendStroke(const Offset(30, 25), 0.5);
      e.extendStroke(const Offset(50, 40), 0.5);
      expect(e.active, isNotNull);
      expect(e.activeLen, closeTo(50, 1));
      e.endStroke();
      expect(e.active, isNull);
      expect(e.strokes, hasLength(1));
      expect(e.strokes.first.points, hasLength(3));
    });

    test('undo 弹栈，clear 清空，空栈返回 null', () {
      final e = BoardEngine(id: 0, useRaster: false);
      e.setViewport(const Size(400, 800), 1.0);
      for (var i = 0; i < 3; i++) {
        e.beginStroke(Offset(10.0 + i * 10, 10), 0.5, style, simulatedPressure: true);
        e.extendStroke(Offset(30.0 + i * 10, 25), 0.5);
        e.endStroke();
      }
      expect(e.strokes, hasLength(3));
      final removed = e.removeLastStroke();
      expect(removed, isNotNull);
      expect(e.strokes, hasLength(2));
      e.clearBoard();
      expect(e.strokes, isEmpty);
      expect(e.removeLastStroke(), isNull);
    });

    test('cancelActive 丢弃未提交笔画，不影响已提交', () {
      final e = BoardEngine(id: 0, useRaster: false);
      e.setViewport(const Size(400, 800), 1.0);
      e.beginStroke(const Offset(5, 5), 0.5, style, simulatedPressure: true);
      e.endStroke();
      e.beginStroke(const Offset(50, 50), 0.5, style, simulatedPressure: true);
      e.extendStroke(const Offset(52, 50), 0.5);
      e.cancelActive();
      expect(e.active, isNull);
      expect(e.strokes, hasLength(1));
    });

    test('板擦光标生命周期（矢量擦除：笔迹不入文档）', () {
      final e = BoardEngine(id: 0, useRaster: false);
      e.setViewport(const Size(400, 800), 1.0);
      e.beginStroke(const Offset(20, 20), 0.5, const StrokeStyle.eraser(),
          simulatedPressure: true);
      expect(e.eraserCursor, isNotNull);
      e.extendStroke(const Offset(60, 40), 0.5);
      expect(e.eraserCursor, const Offset(60, 40));
      e.endStroke();
      expect(e.eraserCursor, isNull);
      expect(e.strokes, isEmpty); // 板擦笔迹不再提交进文档
    });
  });

  group('BoardEngine 生命周期', () {
    testWidgets('dispose 后帧末回调不再执行（擦除与销毁同帧）', (tester) async {
      final e = BoardEngine(id: 0, useRaster: true);
      e.setViewport(const Size(400, 800), 1.0);
      // 一笔粉笔 + 一段命中它的擦除 → 触发 _onReplaced → 排一个帧末重建回调
      e.beginStroke(const Offset(0, 0), .5, style, simulatedPressure: true);
      for (var x = 20.0; x <= 200.0; x += 20.0) {
        e.extendStroke(Offset(x, 0), .5);
      }
      e.endStroke();
      e.beginStroke(const Offset(100, -60), .5,
          const StrokeStyle.eraser(size: 24), simulatedPressure: true);
      e.extendStroke(const Offset(100, 0), .5);
      e.endStroke();

      e.dispose();
      // 修复前：回调里 notifyListeners() 会抛 used-after-dispose
      await tester.pump();
    });

    testWidgets('引擎已销毁后调用 endImport 不抛（导入收尾不碰已销毁引擎）',
        (tester) async {
      final e = BoardEngine(id: 0, useRaster: true);
      e.setViewport(const Size(400, 800), 1.0);
      e.beginStroke(const Offset(10, 10), .5, style, simulatedPressure: true);
      e.extendStroke(const Offset(120, 80), .5);
      e.endStroke();
      e.beginImport();
      e.dispose();
      // 修复前：_rebuildRaster 后 notifyListeners() 会抛 used-after-dispose
      expect(e.endImport, returnsNormally);
      await tester.pump();
    });
  });

  group('StrokeStyle', () {
    test('板擦默认恒宽', () {
      const s = StrokeStyle.eraser();
      expect(s.eraser, isTrue);
      expect(s.thinning, 0.0);
      expect(s.size, 44.0);
    });
  });
}
