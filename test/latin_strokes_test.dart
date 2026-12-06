import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/latin_strokes.dart';

void main() {
  group('Hershey Latin 字形', () {
    test('ASCII 33..126 全部可解析，且步进为正', () {
      for (var cp = 33; cp <= 126; cp++) {
        final g = LatinStrokes.glyph(cp);
        expect(g, isNotNull, reason: '缺字 ${String.fromCharCode(cp)}');
        expect(g!.polylines, isNotEmpty,
            reason: '${String.fromCharCode(cp)} 没有笔画');
        expect(g.advanceEm, greaterThan(0),
            reason: '${String.fromCharCode(cp)} 步进为 0');
        expect(
            g.polylines.every((l) => l.length >= 2), isTrue,
            reason: '${String.fromCharCode(cp)} 有单点笔画');
      }
      expect(LatinStrokes.glyph(0x20), isNull); // 空格只参与排版
      expect(LatinStrokes.glyph(0x4E2D), isNull); // 汉字不走拉丁字形
      expect(LatinStrokes.glyph(0x00E9), isNull); // 重音字母暂未支持
    });

    test('归一化：大写 A 在基线上方，小写 g 有降部', () {
      final a = LatinStrokes.glyph(0x41)!;
      final ys = a.polylines.expand((l) => l).map((p) => p.dy).toList();
      expect(ys.every((y) => y >= 0), isTrue); // y 向上，基线 0
      expect(ys.reduce(math.max), closeTo(0.70, 0.02)); // cap height ≈ 0.7em

      final g = LatinStrokes.glyph(0x67)!;
      final gy = g.polylines.expand((l) => l).map((p) => p.dy).reduce(math.min);
      expect(gy, lessThan(0)); // g/p/q/y 的降部低于基线
    });

    test('比例步进：A/W/空格符合 Hershey 数据', () {
      expect(LatinStrokes.advanceEm(0x41), closeTo(0.504, 0.01)); // A
      expect(LatinStrokes.advanceEm(0x57), closeTo(0.672, 0.01)); // W
      expect(LatinStrokes.advanceEm(0x20), closeTo(0.333, 0.005)); // 空格
    });

    test('specsFor 输出世界坐标，笔画落在基线以上', () {
      final specs = LatinStrokes.specsFor(
        0x41,
        baselineOrigin: const ui.Offset(100, 200),
        fontSize: 50,
        color: const ui.Color(0xFFF6F1E4),
        size: 2,
      );
      expect(specs, isNotEmpty);
      final pts = specs.expand((s) => s.points).toList();
      expect(pts.every((p) => p.dy <= 200.0001), isTrue); // 不越过基线
      expect(pts.map((p) => p.dx).reduce(math.min), greaterThan(100));
      expect(specs.every((s) => s.size == 2), isTrue);
    });

    test('整句逐字步进不会重叠：Hello 的五支字形总宽 < 5em', () {
      var cursor = 100.0;
      final start = cursor;
      for (final cp in 'Hello'.runes) {
        cursor += LatinStrokes.advanceEm(cp) * 50;
      }
      expect(cursor - start, lessThan(5 * 50)); // 比例字宽比等宽 0.5em 更紧凑
      expect(cursor - start, greaterThan(2 * 50));
    });
  });
}
