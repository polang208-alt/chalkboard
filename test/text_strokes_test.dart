import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/text_strokes.dart';

void main() {
  const box = ui.Size(900, 600);
  const anchor = ui.Offset(450, 300);

  List<(ui.Rect, String)> oneLine(String text) => [
        (const ui.Rect.fromLTWH(60, 60, 780, 120), text),
      ];

  TextLayoutResult rewrite(String text) => TextStrokes.layout(
        lines: oneLine(text),
        imageW: 900,
        imageH: 400,
        contentBox: box,
        anchor: anchor,
        hanziLoaded: false,
      );

  group('TextStrokes 英文誊写', () {
    test('英文单词生成 Hershey 笔画，不跳过任何字符', () {
      final r = rewrite('Hello world');
      expect(r.lineCount, 1);
      expect(r.strokes, isNotEmpty);
      expect(r.skipped, isEmpty);
      expect(r.fontSize, greaterThan(0));
      final pts = r.strokes.expand((s) => s.points).toList();
      expect(pts.every((p) => p.dx.isFinite && p.dy.isFinite), isTrue);
      expect(r.strokes.every((s) => s.points.length >= 2), isTrue);
    });

    test('比例排版：Hello 的宽度小于等宽 0.5em 估算', () {
      final r = rewrite('Hello');
      final pts = r.strokes.expand((s) => s.points).toList();
      final minX = pts.map((p) => p.dx).reduce((a, b) => a < b ? a : b);
      final maxX = pts.map((p) => p.dx).reduce((a, b) => a > b ? a : b);
      expect(maxX - minX, lessThan(r.fontSize / 2.5 * 0.5 * 5));
    });

    test('未支持字符进入 skipped，英文仍然写出', () {
      final r = rewrite('Hello Привет');
      expect(r.strokes, isNotEmpty);
      expect(r.skipped, containsAll(['П', 'р', 'и', 'в', 'е', 'т']));
    });

    test('空行不产生笔画也不崩', () {
      final r = rewrite('');
      expect(r.strokes, isEmpty);
      expect(r.lineCount, 0);
    });
  });

  group('TextStrokes.write（AI 写字）', () {
    TextLayoutResult write(String text, ui.Rect rect) => TextStrokes.write(
          text: text,
          rect: rect,
          color: const ui.Color(0xFF9FD8E8),
          strokeSize: 2,
          hanziLoaded: false,
        );

    test('写进矩形：笔画不越界、颜色可指定', () {
      const rect = ui.Rect.fromLTWH(100, 100, 300, 120);
      final r = write('Hello world', rect);
      expect(r.strokes, isNotEmpty);
      expect(r.skipped, isEmpty);
      for (final s in r.strokes) {
        expect(s.color, const ui.Color(0xFF9FD8E8));
        for (final p in s.points) {
          expect(p.dx, inInclusiveRange(99, 401));
          expect(p.dy, inInclusiveRange(99, 221));
        }
      }
    });

    test('长文本自动折行且不溢出高度', () {
      const rect = ui.Rect.fromLTWH(0, 0, 200, 100);
      final r = write('the quick brown fox jumps over the lazy dog', rect);
      expect(r.lineCount, greaterThan(1));
      final ys = r.strokes.expand((s) => s.points).map((p) => p.dy);
      expect(ys.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(101));
    });

    test('显式换行按行排布', () {
      final r = write('ab\ncd', const ui.Rect.fromLTWH(0, 0, 400, 200));
      expect(r.lineCount, 2);
    });

    test('空文本不产生笔画也不崩', () {
      final r = write('   ', const ui.Rect.fromLTWH(0, 0, 100, 100));
      expect(r.strokes, isEmpty);
      expect(r.lineCount, 0);
    });

    test('未收录字符进 skipped', () {
      final r = write('Hi Привет', const ui.Rect.fromLTWH(0, 0, 400, 100));
      expect(r.skipped, containsAll(['П', 'р', 'и']));
    });
  });
}
