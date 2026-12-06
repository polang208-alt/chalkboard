import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/math_strokes.dart';
import 'package:chalkboard_mvp/trace/text_strokes.dart';

void main() {
  const syms = '×÷√²³≤≥≠≈±π∑∫∞°％';

  test('全部符号都有字形，且每笔至少两点', () {
    for (final ch in syms.runes) {
      expect(MathStrokes.isSupported(ch), isTrue,
          reason: String.fromCharCode(ch));
      final shape = MathStrokes.strokes(ch)!;
      expect(shape, isNotEmpty);
      for (final stroke in shape) {
        expect(stroke.length, greaterThanOrEqualTo(2));
      }
    }
  });

  test('步进合理：运算符 < 全宽，上标更窄', () {
    expect(MathStrokes.advanceEm(0xD7), lessThan(1.0));
    expect(MathStrokes.advanceEm(0xB2), lessThan(MathStrokes.advanceEm(0xD7)));
    expect(MathStrokes.advanceEm(0x221A), 1.0);
    expect(MathStrokes.advanceEm(0x41), 0); // 非数学符号返回 0
  });

  test('换算成世界坐标笔画，落在字格内', () {
    const origin = ui.Offset(100, 100);
    final specs = MathStrokes.specsFor(0xD7,
        cellOrigin: origin,
        cellW: 50,
        cellH: 50,
        color: const ui.Color(0xFFFFFFFF),
        size: 2);
    expect(specs.length, 2);
    for (final s in specs) {
      for (final p in s.points) {
        expect(p.dx, inInclusiveRange(100, 150));
        expect(p.dy, inInclusiveRange(100, 150));
      }
    }
  });

  test('接入 TextStrokes：算式不再被跳过', () {
    final r = TextStrokes.write(
      text: '3 × 4 ÷ 2 = 6 ≠ 7 ≤ 8 √9 π',
      rect: const ui.Rect.fromLTWH(0, 0, 600, 80),
      color: const ui.Color(0xFF9FD8E8),
      strokeSize: 2,
      hanziLoaded: false,
    );
    expect(r.strokes, isNotEmpty);
    expect(r.skipped, isEmpty);
  });

  test('上标 ² ³ 与度 ° 步进更窄（不会挤占整格）', () {
    final r = TextStrokes.write(
      text: 'x²',
      rect: const ui.Rect.fromLTWH(0, 0, 200, 80),
      color: const ui.Color(0xFFFFFFFF),
      strokeSize: 2,
      hanziLoaded: false,
    );
    final xs = r.strokes.expand((s) => s.points).map((p) => p.dx);
    expect(xs.reduce((a, b) => a > b ? a : b), lessThan(200));
  });
}
