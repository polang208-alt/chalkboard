import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/hangul_strokes.dart';

void main() {
  const origin = ui.Offset(10, 20);
  const size = 40.0;

  List<dynamic> specs(int cp) => HangulStrokes.specsFor(
        cp,
        cellOrigin: origin,
        cellW: size,
        cellH: size,
        color: const ui.Color(0xFFF6F1E4),
        size: 2,
      );

  group('Hangul 誊写', () {
    test('音节范围识别', () {
      expect(HangulStrokes.isSyllable(0xAC00), isTrue); // 가
      expect(HangulStrokes.isSyllable(0xD7A3), isTrue); // 힣
      expect(HangulStrokes.isSyllable(0x4E00), isFalse);
      expect(HangulStrokes.isJamo(0x3131), isTrue); // ㄱ
    });

    test('音节生成笔画且落在字格内', () {
      for (final ch in '가나다라마바사아자차카타파하한글안녕하세요과워의'.runes) {
        final s = specs(ch);
        expect(s, isNotEmpty, reason: String.fromCharCode(ch));
        final pts = s.expand((spec) => spec.points).toList();
        for (final p in pts) {
          expect(p.dx, inInclusiveRange(origin.dx - 0.01, origin.dx + size + 0.01));
          expect(p.dy, inInclusiveRange(origin.dy - 0.01, origin.dy + size + 0.01));
        }
      }
    });

    test('终声参与：한 比 하 多笔画', () {
      expect(specs(0xD55C).length, greaterThan(specs(0xD558).length)); // 한 vs 하
    });

    test('混合元音与兼容 jamo 可用', () {
      expect(specs(0xACFC), isNotEmpty); // 과
      expect(specs(0x3131), isNotEmpty); // ㄱ
    });
  });
}
