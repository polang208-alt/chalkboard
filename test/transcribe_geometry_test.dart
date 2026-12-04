import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/transcribe_geometry.dart';

// 用户原照经 PP-OCRv6 检出的真实行框（原图坐标，1170x620）。
const _lines = <(Rect, String)>[
  (Rect.fromLTRB(23.6, 41.9, 1156.6, 229.3), '先生说写诗要有起承转合'),
  (Rect.fromLTRB(39.0, 171.7, 1130.1, 407.8), '我望向窗外的花影摇曳'),
  (Rect.fromLTRB(69.1, 327.9, 1133.2, 581.0), '却写下了你，你，你，你'),
];

List<double> _worldYs(double contentH) {
  final g = TranscribeLayout.compute(
    lines: _lines,
    w: 1170,
    h: 620,
    contentW: 900,
    contentH: contentH,
  );
  // fontSize/cx/cy 是 renderScale(2.5) 像素空间；除回 2.5 得世界坐标。
  return [for (final l in g.laid) l.cy / 2.5];
}

void main() {
  group('TranscribeLayout 行距', () {
    test('画布高度变化不改变行距（修复"行距太大"的核心不变量）', () {
      final tall = _worldYs(2600);
      final short = _worldYs(1000);
      for (var i = 1; i < tall.length; i++) {
        final gapTall = tall[i] - tall[i - 1];
        final gapShort = short[i] - short[i - 1];
        expect((gapTall - gapShort).abs(), lessThan(0.5),
            reason: '第 $i 行间距不应随画布高度变化');
      }
    });

    test('行距在合理区间（≈1.0–1.9× 字格，不再 4× 铺满）', () {
      final g = TranscribeLayout.compute(
        lines: _lines,
        w: 1170,
        h: 620,
        contentW: 900,
        contentH: 2600,
      );
      final cellWorld = g.fontSize / 2.5;
      final ys = [for (final l in g.laid) l.cy / 2.5];
      for (var i = 1; i < ys.length; i++) {
        final ratio = (ys[i] - ys[i - 1]) / cellWorld;
        expect(ratio, inInclusiveRange(1.0, 1.9),
            reason: '第 $i 行间距/字格 = $ratio 应在 1.0–1.9');
      }
    });

    test('行序自上而下、字号为正', () {
      final g = TranscribeLayout.compute(
        lines: _lines,
        w: 1170,
        h: 620,
        contentW: 900,
        contentH: 1500,
      );
      expect(g.fontSize, greaterThan(0));
      expect(g.laid.length, 3);
      expect(g.laid[0].cy, lessThan(g.laid[1].cy));
      expect(g.laid[1].cy, lessThan(g.laid[2].cy));
    });

    test('空文本行被跳过、单行不崩', () {
      final g = TranscribeLayout.compute(
        lines: const [(Rect.fromLTRB(0, 0, 400, 80), '')],
        w: 800,
        h: 600,
        contentW: 800,
        contentH: 1000,
      );
      expect(g.laid, isEmpty);
      expect(g.fontSize, greaterThan(0));
    });
  });
}
