import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';

void main() {
  StrokeStyle style =
      const StrokeStyle(color: ui.Color(0xFFFFFFFF), size: 3, streamline: 0.25);

  BoardDocument docWith({required int strokes, required bool batched}) {
    final d = BoardDocument();
    if (batched) d.beginBatch();
    for (var i = 0; i < strokes; i++) {
      d.beginStroke(ui.Offset(i * 10.0, 100), 0.5, style,
          simulatedPressure: false, author: StrokeAuthor.ai);
      d.extendStroke(ui.Offset(i * 10.0 + 5, 120), 0.5);
      d.endStroke();
    }
    if (batched) d.endBatch();
    return d;
  }

  test('批量导入：一次撤销移除整组，而不是逐笔', () {
    final d = docWith(strokes: 8, batched: true);
    expect(d.strokes.length, 8);
    final r = d.removeLast();
    expect(r, isNotNull);
    expect(d.strokes.length, 0);
    expect(d.removeLast(), isNull);
  });

  test('非批量：仍保持逐笔撤销（旧行为不变）', () {
    final d = docWith(strokes: 8, batched: false);
    expect(d.removeLast(), isNotNull);
    expect(d.strokes.length, 7);
  });

  test('批量结束会通知监听者：撤销栈在 endBatch 才入栈', () {
    final d = BoardDocument();
    var notified = 0;
    d.addListener(() => notified++);
    d.beginBatch();
    for (var i = 0; i < 3; i++) {
      d.beginStroke(ui.Offset(i * 10.0, 100), 0.5, style,
          simulatedPressure: false, author: StrokeAuthor.ai);
      d.extendStroke(ui.Offset(i * 10.0 + 5, 120), 0.5);
      d.endStroke();
    }
    expect(d.canUndo, isFalse, reason: '整批还没结算，撤销栈是空的');
    final before = notified;
    d.endBatch();
    expect(d.canUndo, isTrue);
    expect(notified, greaterThan(before),
        reason: '否则界面的撤销 / 重做可用态会停在旧值');
  });

  test('批量导入前后还有用户自己的笔画时，撤销不误伤', () {
    final d = BoardDocument();
    d.beginStroke(const ui.Offset(0, 0), 0.5, style, simulatedPressure: false);
    d.extendStroke(const ui.Offset(5, 5), 0.5);
    d.endStroke();
    d.beginBatch();
    for (var i = 0; i < 3; i++) {
      d.beginStroke(ui.Offset(i * 10.0, 100), 0.5, style,
          simulatedPressure: false, author: StrokeAuthor.ai);
      d.extendStroke(ui.Offset(i * 10.0 + 5, 120), 0.5);
      d.endStroke();
    }
    d.endBatch();
    expect(d.strokes.length, 4);
    expect(d.removeLast(), isNotNull);
    expect(d.strokes.length, 1); // 只剩用户那一笔
    expect(d.removeLast(), isNotNull);
    expect(d.strokes.length, 0);
  });

  test('空批量不留撤销项', () {
    final d = BoardDocument();
    d.beginBatch();
    d.endBatch();
    expect(d.removeLast(), isNull);
  });

  test('beginBatch 嵌套：内层结束不结算，最外层结束才结算（不丢已收集的批次）', () {
    final d = BoardDocument();
    void aiStroke(double x) {
      d.beginStroke(ui.Offset(x, 100), 0.5, style,
          simulatedPressure: false, author: StrokeAuthor.ai);
      d.extendStroke(ui.Offset(x + 5, 120), 0.5);
      d.endStroke();
    }

    d.beginBatch(); // 外层（如 AI 一轮落笔）
    aiStroke(0);
    d.beginBatch(); // 嵌套（另一条异步流程交错）
    aiStroke(20);
    d.endBatch(); // 内层结束：不结算
    expect(d.removeLast(), isNull, reason: '外层还没结束，不应有可撤销单元');
    d.endBatch(); // 最外层：两笔合成一个撤销单元
    expect(d.removeLast(), isNotNull);
    expect(d.strokes, isEmpty, reason: '一次撤销应撤掉嵌套期间的整批笔画');
  });

  test('AI 一轮 = 移动 + 落笔：一次撤销全部还原', () {
    final d = BoardDocument();
    d.beginStroke(const ui.Offset(0, 0), 0.5, style, simulatedPressure: false);
    d.extendStroke(const ui.Offset(50, 0), 0.5);
    d.endStroke();
    final human = d.strokes.single;

    d.beginBatch();
    d.transformStrokes({human: const ui.Offset(100, 0)});
    for (var i = 0; i < 2; i++) {
      d.beginStroke(ui.Offset(i * 10.0, 200), 0.5, style,
          simulatedPressure: false, author: StrokeAuthor.ai);
      d.extendStroke(ui.Offset(i * 10.0 + 5, 220), 0.5);
      d.endStroke();
    }
    d.endBatch();
    expect(d.strokes, hasLength(3));
    expect(human.points.first.pos, const ui.Offset(100, 0));

    final r = d.removeLast();
    expect(r, isNotNull);
    expect(d.strokes, hasLength(1), reason: 'AI 落笔与移动一起撤掉');
    expect(human.points.first.pos, const ui.Offset(0, 0), reason: '原稿回到原位');
    expect(d.removeLast(), isNotNull, reason: '原稿自己的撤销位还在');
    expect(d.strokes, isEmpty);
  });

  test('只有移动没有落笔：仍是一个可撤销单元', () {
    final d = BoardDocument();
    d.beginStroke(const ui.Offset(0, 0), 0.5, style, simulatedPressure: false);
    d.extendStroke(const ui.Offset(50, 0), 0.5);
    d.endStroke();
    final human = d.strokes.single;

    d.beginBatch();
    d.transformStrokes({human: const ui.Offset(30, 40)});
    d.endBatch();
    expect(human.points.first.pos, const ui.Offset(30, 40));

    d.removeLast();
    expect(human.points.first.pos, const ui.Offset(0, 0));
    expect(d.strokes, hasLength(1));
  });
}
