import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/latin_strokes.dart';

double spanY(List<ui.Offset> pts) {
  final ys = pts.map((p) => p.dy).toList();
  return ys.reduce(math.max) - ys.reduce(math.min);
}

double spanX(List<ui.Offset> pts) {
  final xs = pts.map((p) => p.dx).toList();
  return xs.reduce(math.max) - xs.reduce(math.min);
}

void main() {
  test('i / j：先竖后点', () {
    for (final cp in [0x69, 0x6A]) {
      final g = LatinStrokes.glyph(cp)!;
      expect(g.polylines.length, 2);
      final stem = g.polylines[0];
      final dot = g.polylines[1];
      expect(spanY(stem), greaterThan(0.3), reason: '第一笔应是长竖');
      expect(spanY(dot), lessThan(0.1), reason: '第二笔应是点');
      expect(stem.first.dy, lessThan(dot.first.dy), reason: '竖在下、点在上');
    }
  });

  test('7 / T：先横后竖（斜）', () {
    final seven = LatinStrokes.glyph(0x37)!;
    expect(seven.polylines.length, 2);
    expect(spanY(seven.polylines[0]), lessThan(0.01), reason: '第一笔是横');
    expect(spanY(seven.polylines[1]), greaterThan(0.4));

    final t = LatinStrokes.glyph(0x54)!;
    expect(spanY(t.polylines[0]), lessThan(0.01), reason: 'T 第一笔是横');
    expect(spanX(t.polylines[1]), lessThan(0.01), reason: 'T 第二笔是竖');
  });

  test('a / d：先圈后竖', () {
    for (final cp in [0x61, 0x64]) {
      final g = LatinStrokes.glyph(cp)!;
      expect(g.polylines.length, 2);
      expect(spanX(g.polylines[0]), greaterThan(0.3), reason: '第一笔是圈');
      expect(spanX(g.polylines[1]), lessThan(0.01), reason: '第二笔是竖');
    }
  });

  test('未列出的字形保持字形定义顺序（不会误伤）', () {
    final b = LatinStrokes.glyph(0x62)!; // b：竖 + 圈
    expect(spanX(b.polylines[0]), lessThan(0.01));
    expect(spanX(b.polylines[1]), greaterThan(0.3));
  });
}
