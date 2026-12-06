import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/japanese_strokes.dart';

void main() {
  const origin = ui.Offset(10, 20);
  const size = 40.0;

  List<dynamic> specs(int cp) => JapaneseStrokes.specsFor(
        cp,
        cellOrigin: origin,
        cellW: size,
        cellH: size,
        color: const ui.Color(0xFFF6F1E4),
        size: 2,
      );

  group('日语假名', () {
    test('假名范围与小假名识别', () {
      expect(JapaneseStrokes.isKana(0x3042), isTrue); // あ
      expect(JapaneseStrokes.isKana(0x30A2), isTrue); // ア
      expect(JapaneseStrokes.isKana(0x4E00), isFalse); // 汉字
      expect(JapaneseStrokes.isSmallKana(0x3063), isTrue); // っ
      expect(JapaneseStrokes.hasKana('こんにちは世界'), isTrue);
      expect(JapaneseStrokes.hasKana('Hello world'), isFalse);
    });

    test('基本假名与濁音假名都有笔画', () {
      for (final cp in 'あいうえおかきくけこさしすせそたちつてと'
          'なにぬねのはひふへほまみむめもやゆよらりるれろわをん'
          'アイウエオカキクケコサシスセソタチツテトナニヌネノ'
          'ハヒフヘホマミムメモヤユヨラリルレロワヲン'.runes) {
        expect(specs(cp), isNotEmpty, reason: String.fromCharCode(cp));
      }
      expect(specs(0x304C), isNotEmpty); // が
      expect(specs(0x30BF), isNotEmpty); // タ
    });

    test('小假名由基字缩放，仍落在字格内', () {
      final small = specs(0x3063); // っ
      expect(small, isNotEmpty);
      final pts = small.expand((s) => s.points).toList();
      for (final p in pts) {
        expect(p.dx, inInclusiveRange(origin.dx, origin.dx + size + 0.01));
        expect(p.dy, inInclusiveRange(origin.dy, origin.dy + size + 0.01));
      }
    });

    test('ゔ/ヴ = 基字 + 濁点', () {
      final u = specs(0x3046);
      final vu = specs(0x3094);
      expect(vu.length, greaterThan(u.length));
    });
  });

  group('日语汉字（KanjiVG）', () {
    tearDown(() => JapaneseStrokes.debugReset());

    test('按需加载后可查中心线，未加载时返回空', () {
      expect(JapaneseStrokes.isKanji(0x4E00), isFalse);
      expect(specs(0x4E00), isEmpty);

      JapaneseStrokes.debugLoadKanji({
        0x4E00: ['M11,54.25c3.19,0.62,6.25,0.75,9.73,0.5'],
      });
      expect(JapaneseStrokes.isKanji(0x4E00), isTrue);
      final s = specs(0x4E00);
      expect(s, isNotEmpty);
      final pts = s.expand((spec) => spec.points).toList();
      expect(pts.length, greaterThan(2)); // 贝塞尔被采样成多点
      for (final p in pts) {
        expect(p.dx, inInclusiveRange(origin.dx, origin.dx + size + 0.01));
      }
    });
  });
}
