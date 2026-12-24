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

  group('TextStrokes.layoutInBoxes（图文混排原位重写）', () {
    const chalk = ui.Color(0xFFF6F1E4);
    TextLayoutResult boxes(List<(ui.Rect, String)> b) =>
        TextStrokes.layoutInBoxes(
          boxes: b,
          color: chalk,
          hanziLoaded: false,
        );

    test('每行写进自己的框：不出框、颜色一致、行数只算画出来的行', () {
      const top = ui.Rect.fromLTWH(10, 20, 220, 30);
      const bottom = ui.Rect.fromLTWH(40, 110, 90, 60);
      final r = boxes([(top, 'Hello world'), (bottom, 'AB')]);
      expect(r.lineCount, 2);
      expect(r.skipped, isEmpty);
      expect(r.strokes, isNotEmpty);
      expect(r.strokes.every((s) => s.color == chalk), isTrue);
      var inTop = 0, inBottom = 0;
      for (final s in r.strokes) {
        for (final p in s.points) {
          expect(p.dx.isFinite && p.dy.isFinite, isTrue);
          final a = top.inflate(2).contains(p);
          final b = bottom.inflate(2).contains(p);
          // 两个框相距很远：每个点必须恰好落在其中一个框里。
          expect(a || b, isTrue, reason: '点 ($p) 越出了文字框');
          if (a) inTop++;
          if (b) inBottom++;
        }
      }
      expect(inTop, greaterThan(0), reason: '第一行写出来了');
      expect(inBottom, greaterThan(0), reason: '第二行写出来了');
    });

    test('字号按各自的框定：矮框的笔画更细', () {
      const tall = ui.Rect.fromLTWH(0, 0, 400, 80);
      const short = ui.Rect.fromLTWH(0, 200, 400, 16);
      final r = boxes([(tall, 'HELLO'), (short, 'HELLO')]);
      expect(r.strokes.map((s) => s.size).toSet().length, 2,
          reason: '两行字号不同 → 笔宽不同');
      // 顶行封顶 2.4；底行最终字格约 20 → 笔宽约 1.1。
      expect(r.strokes.where((s) => s.size == 2.4), isNotEmpty);
      final shortSizes = r.strokes.map((s) => s.size).where((s) => s < 2.4);
      expect(shortSizes.every((s) => s > 0.9 && s < 1.3), isTrue);
    });

    test('空行、纯未收录行整行留白；半句可画时未收录字符进 skipped', () {
      const blank = ui.Rect.fromLTWH(0, 0, 200, 30);
      const unsupported = ui.Rect.fromLTWH(0, 40, 200, 30);
      const partial = ui.Rect.fromLTWH(0, 80, 400, 30);
      final r = boxes([
        (blank, '   '),
        (unsupported, 'Привет'),
        (partial, 'Hello world Привет'),
      ]);
      expect(r.lineCount, 1, reason: '只有第三行画出来了');
      expect(r.skipped, containsAll(['П', 'р', 'и', 'в', 'е', 'т']));
      expect(r.strokes, isNotEmpty);
      for (final s in r.strokes) {
        for (final p in s.points) {
          expect(partial.inflate(2).contains(p), isTrue,
              reason: '空行 / 纯未收录行不该有笔画');
        }
      }
    });

    test('退化框（零宽 / 非有限坐标）不产生笔画也不崩', () {
      final r = boxes([
        (const ui.Rect.fromLTWH(0, 0, 0, 30), 'Hello'),
        (ui.Rect.fromLTWH(double.nan, 0, 10, 10), 'Hello'),
        (const ui.Rect.fromLTWH(0, 0, 20, 30), ''),
      ]);
      expect(r.strokes, isEmpty);
      expect(r.lineCount, 0);
      expect(r.fontSize, 0);
    });

    test('短词 NEW（3 个字母）也原位写出——图文混排不再卡 4 字门槛', () {
      const box = ui.Rect.fromLTWH(81, 287, 468, 123);
      final r = boxes([(box, 'NEW')]);
      expect(r.lineCount, 1);
      expect(r.strokes, isNotEmpty);
      for (final s in r.strokes) {
        for (final p in s.points) {
          expect(box.inflate(2).contains(p), isTrue);
        }
      }
    });

    test('文字铺满自己的框：宽木块上的 NEW 不再缩在左边', () {
      const box = ui.Rect.fromLTWH(81, 287, 468, 123);
      final r = boxes([(box, 'NEW')]);
      var minX = double.infinity, maxX = -double.infinity;
      var minY = double.infinity, maxY = -double.infinity;
      for (final s in r.strokes) {
        for (final p in s.points) {
          if (p.dx < minX) minX = p.dx;
          if (p.dx > maxX) maxX = p.dx;
          if (p.dy < minY) minY = p.dy;
          if (p.dy > maxY) maxY = p.dy;
        }
      }
      // 横向：从框左边铺到框右边（字间距铺满）；纵向：墨迹占框高 88%，上下各留 6%。
      expect(minX, closeTo(box.left, 0.01));
      expect(maxX, closeTo(box.right, 0.01));
      expect(minY, closeTo(box.top + box.height * 0.06, 0.01));
      expect(maxY, closeTo(box.bottom - box.height * 0.06, 0.01));
    });

    test('重叠的两行只写第一行（不叠写两遍）', () {
      // 旧 OCR 合并留下的重叠框：N EW 的大框 + 落在它里面的 E 框。
      const big = ui.Rect.fromLTWH(81, 287, 468, 123);
      const inner = ui.Rect.fromLTWH(209, 291, 170, 117);
      final onlyBig = boxes([(big, 'N EW')]);
      final r = boxes([(big, 'N EW'), (inner, 'E')]);
      expect(r.lineCount, 1, reason: '重叠的第二行跳过');
      expect(r.strokes.length, onlyBig.strokes.length);
    });
  });
}
