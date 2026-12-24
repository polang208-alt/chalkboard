import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/ocr_boxes.dart';
import 'package:chalkboard_mvp/trace/transcribe_gate.dart';

void main() {
  group('誊写资格', () {
    test('英文句子可誊写', () {
      final g = TranscribeGate.count(['Hello world', 'Chalk notes 2026']);
      expect(g.textChars, 20);
      expect(g.unsupported, 0);
      expect(g.allows, isTrue);
    });

    test('中文可誊写，标点/数字不单独计数', () {
      expect(TranscribeGate.count(['今天天气很好。']).allows, isTrue);
      final digits = TranscribeGate.count(['2026-12-05']);
      expect(digits.textChars, 0);
      expect(digits.allows, isFalse);
    });

    test('短标注/孤字母不改写', () {
      expect(TranscribeGate.count(['R10']).allows, isFalse);
      expect(TranscribeGate.count(['PCB']).allows, isFalse);
    });

    test('日语/韩语已支持；西里尔仍未支持时不静默改写', () {
      expect(TranscribeGate.count(['こんにちは世界']).allows, isTrue);
      expect(TranscribeGate.count(['안녕하세요']).allows, isTrue);
      expect(TranscribeGate.count(['Привет мир']).allows, isFalse);
    });

    test('中文夹少量生僻字仍可誊写，英文夹一个重音字母也可', () {
      expect(TranscribeGate.count(['今天天气很好，窗外的花影摇曳']).allows, isTrue);
      expect(TranscribeGate.count(['café notes']).allows, isTrue);
    });

    test('重音字母已支持；未支持文字超过 2 个时拒绝', () {
      expect(TranscribeGate.count(['Hello café notes']).allows, isTrue);
      expect(TranscribeGate.count(['Hello café über naïve']).allows, isTrue);
      expect(TranscribeGate.count(['Hello Привет мир']).allows, isFalse);
    });
  });

  group('醒目的短文字（allowsOcr）', () {
    OcrLine line(String text, double h, double score) =>
        OcrLine(Rect.fromLTWH(0, 0, 200, h), text, score);

    test('长文字照旧放行', () {
      expect(TranscribeGate.allowsOcr([line('Hello world', 20, 0.9)], imageH: 800),
          isTrue);
    });

    test('木块上的 NEW / NE：行高 28% 图高、置信 0.94 → 放行', () {
      expect(TranscribeGate.allowsOcr([line('NEW', 123, 0.94)], imageH: 441),
          isTrue);
      expect(TranscribeGate.allowsOcr([line('NE', 121, 0.93)], imageH: 441),
          isTrue);
    });

    test('工程图上的小标注 R10 / PCB：字号小 → 不放行', () {
      expect(TranscribeGate.allowsOcr([line('R10', 20, 0.99)], imageH: 800),
          isFalse);
      expect(TranscribeGate.allowsOcr([line('PCB', 24, 0.99)], imageH: 800),
          isFalse);
    });

    test('大字但置信度低 / 未支持文字 → 不放行', () {
      expect(TranscribeGate.allowsOcr([line('NEW', 123, 0.5)], imageH: 441),
          isFalse);
      expect(
          TranscribeGate.allowsOcr([line('Привет', 123, 0.95)], imageH: 441),
          isFalse);
    });
  });
}
