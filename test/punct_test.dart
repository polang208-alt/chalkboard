import 'dart:ui' show Color, Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/punct_strokes.dart';

void main() {
  group('PunctStrokes（誊写标点/数字自绘笔画）', () {
    test('全角/半角标点共享形状', () {
      expect(PunctStrokes.strokes('，'.runes.first),
          PunctStrokes.strokes(','.runes.first));
      expect(PunctStrokes.strokes('。'.runes.first),
          PunctStrokes.strokes('.'.runes.first));
      expect(PunctStrokes.strokes('？'.runes.first),
          PunctStrokes.strokes('?'.runes.first));
    });

    test('数字 0-9 全收录，每笔 ≥2 点', () {
      for (var cp = 0x30; cp <= 0x39; cp++) {
        final s = PunctStrokes.strokes(cp);
        expect(s, isNotNull, reason: 'missing digit ${String.fromCharCode(cp)}');
        for (final stroke in s!) {
          expect(stroke.length, greaterThanOrEqualTo(2));
        }
      }
    });

    test('未收录返回 null（汉字/字母由调用方处理）', () {
      expect(PunctStrokes.strokes('汉'.runes.first), isNull);
      expect(PunctStrokes.strokes('A'.runes.first), isNull);
    });

    test('specsFor 换算到 cell 坐标（0..100 → cellW/cellH）', () {
      final specs = PunctStrokes.specsFor(
        '，'.runes.first,
        cellOrigin: const Offset(100, 200),
        cellW: 50,
        cellH: 50,
        color: const Color(0xFFFFFFFF),
        size: 3,
      );
      expect(specs, isNotEmpty);
      for (final spec in specs) {
        expect(spec.color, const Color(0xFFFFFFFF));
        expect(spec.size, 3);
        // 所有点落在 cell 内（0..50 偏移）
        for (final p in spec.points) {
          expect(p.dx, inInclusiveRange(100, 150));
          expect(p.dy, inInclusiveRange(200, 250));
        }
      }
    });

    test('isFullWidth：CJK/全角标点 true，ASCII false', () {
      expect(PunctStrokes.isFullWidth('汉'.runes.first), isTrue);
      expect(PunctStrokes.isFullWidth('，'.runes.first), isTrue);
      expect(PunctStrokes.isFullWidth('9'.runes.first), isFalse);
      expect(PunctStrokes.isFullWidth(' '.runes.first), isFalse);
    });
  });
}
