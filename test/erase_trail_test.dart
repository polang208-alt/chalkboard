import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';

const chalk = StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 8);
const eraser = StrokeStyle(color: ui.Color(0x00000000), size: 24, eraser: true);

/// 画一条 200 长的横线（y=0），带中间采样点（局部擦除需要两侧各有 ≥2 点）。
void drawLine(BoardDocument d, {double y = 0}) {
  d.beginStroke(ui.Offset(0, y), .5, chalk, simulatedPressure: false);
  for (final x in [50.0, 100.0, 150.0, 200.0]) {
    d.extendStroke(ui.Offset(x, y), .5);
  }
  d.endStroke();
}

/// 从 (x,y-60) 竖着擦到 (x,y+60)。
void eraseAt(BoardDocument d, double x, {double y = 0}) {
  d.beginStroke(ui.Offset(x, y - 60), .5, eraser, simulatedPressure: false);
  d.extendStroke(ui.Offset(x, y), .5);
  d.extendStroke(ui.Offset(x, y + 60), .5);
  d.endStroke();
}

void main() {
  test('擦除命中：留下轨迹，撤销时轨迹一起消失', () {
    final d = BoardDocument();
    drawLine(d);
    eraseAt(d, 100);

    expect(d.strokes.length, 2, reason: '中间被擦断成两截');
    expect(d.eraseTrails.length, 1);
    expect(d.eraseTrails.first.style.eraser, isTrue);

    d.removeLast(); // 撤销擦除
    expect(d.strokes.length, 1);
    expect(d.eraseTrails, isEmpty);
  });

  test('没擦到任何笔画：不产生轨迹，也不占撤销栈', () {
    final d = BoardDocument();
    drawLine(d);
    eraseAt(d, 600);
    expect(d.eraseTrails, isEmpty);
    final only = d.strokes.single;
    expect(d.removeLast()!.stroke, only,
        reason: '撤销应撤掉上一步落笔，而不是空擦');
  });

  test('撤销落笔不会误删擦除轨迹', () {
    final d = BoardDocument();
    drawLine(d);
    eraseAt(d, 100);
    drawLine(d, y: 200);
    d.removeLast(); // 撤销后面那笔
    expect(d.eraseTrails.length, 1);
  });

  test('清空与恢复（切项目/重启加载）都不保留轨迹', () {
    final d = BoardDocument();
    drawLine(d);
    eraseAt(d, 100);
    d.clear();
    expect(d.eraseTrails, isEmpty);

    drawLine(d);
    eraseAt(d, 100);
    d.restoreStrokes(const []);
    expect(d.eraseTrails, isEmpty);
  });

  test('轨迹数量封顶，最老的先丢', () {
    final d = BoardDocument();
    for (var i = 0; i < BoardDocument.maxEraseTrails + 5; i++) {
      drawLine(d, y: i * 100.0);
      eraseAt(d, 100, y: i * 100.0);
    }
    expect(d.eraseTrails.length, BoardDocument.maxEraseTrails);
    // 窗口里留下的是最近的手势（最后一条线的 y）
    const newestY = (BoardDocument.maxEraseTrails + 4) * 100.0;
    expect(d.eraseTrails.last.points.first.pos.dy, newestY - 60);
  });
}
