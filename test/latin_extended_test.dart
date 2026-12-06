import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/stroke_library.dart' show AiStrokeSpec;
import 'package:chalkboard_mvp/trace/latin_extended.dart';
import 'package:chalkboard_mvp/trace/latin_strokes.dart';

void main() {
  List<AiStrokeSpec> specs(int cp) => LatinExtended.specsFor(
        cp,
        baselineOrigin: ui.Offset.zero,
        fontSize: 60,
        color: const ui.Color(0xFFF6F1E4),
        size: 2,
      );

  List<AiStrokeSpec> base(int cp) => LatinStrokes.specsFor(
        cp,
        baselineOrigin: ui.Offset.zero,
        fontSize: 60,
        color: const ui.Color(0xFFF6F1E4),
        size: 2,
      );

  group('拉丁扩展', () {
    test('目标字符全部支持，未支持的不伪装', () {
      for (final ch in 'éñüåøçłßàâêîôûÁÉÑÜØŁß–'.runes) {
        expect(LatinExtended.isSupported(ch), isTrue,
            reason: String.fromCharCode(ch));
        expect(LatinExtended.advanceEm(ch), greaterThan(0),
            reason: String.fromCharCode(ch));
      }
      expect(LatinExtended.isSupported(0x3042), isFalse); // 假名
      expect(LatinExtended.isSupported(0x41), isFalse); // ASCII 走原管线
    });

    test('重音字母 = 基字形 + 记号', () {
      final eSpecs = base(0x65); // e
      final accented = specs(0xE9); // é
      expect(accented.length, greaterThan(eSpecs.length));
      // 记号落在基字形上方：至少一笔的 y 高于所有基字形点。
      final baseTop = eSpecs.expand((s) => s.points).map((p) => p.dy).reduce((a, b) => a < b ? a : b);
      final accTop = accented.expand((s) => s.points).map((p) => p.dy).reduce((a, b) => a < b ? a : b);
      expect(accTop, lessThan(baseTop));
      expect(LatinExtended.advanceEm(0xE9), LatinStrokes.advanceEm(0x65));
    });

    test('ø/ł 含基字形与斜线；ß 自带三笔', () {
      expect(specs(0xF8).length, greaterThan(base(0x6F).length));
      expect(specs(0x142).length, greaterThan(base(0x6C).length));
      expect(specs(0xDF).length, 2);
    });

    test('小写 i 带重音时去掉自身点，避免双点', () {
      final iSpecs = base(0x69);
      final iAcute = specs(0xED); // í
      expect(iAcute.length, iSpecs.length); // 去一点 + 加一撇 = 不变
    });

    test('en dash 是一笔横线且不算字母', () {
      final dash = specs(0x2013);
      expect(dash.length, 1);
      expect(dash.first.points.length, 2);
      expect(LatinExtended.isLetter(0x2013), isFalse);
      expect(LatinExtended.isLetter(0xE9), isTrue);
    });

    test('æ/œ 由两个基字母并排组成', () {
      expect(specs(0xE6).length, base(0x61).length + base(0x65).length);
      expect(specs(0x153).length, base(0x6F).length + base(0x65).length);
    });

    test('所有目标字形坐标有限', () {
      for (final cp in 'éñüåøçłßà–'.runes) {
        final pts = specs(cp).expand((s) => s.points).toList();
        expect(pts.every((p) => p.dx.isFinite && p.dy.isFinite), isTrue);
      }
    });
  });
}
