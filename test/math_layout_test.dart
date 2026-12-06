import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/math_layout.dart';
import 'package:chalkboard_mvp/trace/text_strokes.dart';

void main() {
  MathLayoutResult lay(String tex, {double fs = 60}) => MathLayout.layout(
        tex,
        origin: ui.Offset.zero,
        fontSize: fs,
        color: const ui.Color(0xFF9FD8E8),
        strokeSize: 2,
        hanziLoaded: false,
      );

  test('分式：分数线 + 上下两行，宽度大于单字符', () {
    final r = lay(r'\frac{1}{2}');
    expect(r.strokes, isNotEmpty);
    expect(r.width, greaterThan(60 * 0.5));
    // 分数线是一条水平合成笔画。
    final bars = r.strokes.where(
        (s) => s.points.length == 2 && s.points.first.dy == s.points.last.dy);
    expect(bars, isNotEmpty);
    expect(r.ascent, greaterThan(0));
    expect(r.descent, greaterThan(0));
  });

  test('上下标：比普通字符更高/更深，且宽度包含指数', () {
    final base = lay('x');
    final sup = lay('x^2');
    expect(sup.width, greaterThan(base.width));
    expect(sup.ascent, greaterThan(base.ascent));
    final sub = lay('x_1');
    expect(sub.descent, greaterThan(base.descent));
  });

  test('根号：横线盖住被开方数', () {
    final r = lay(r'\sqrt{9+1}');
    final radicand = lay('9+1');
    expect(r.width, greaterThan(radicand.width));
    final top = r.strokes
        .expand((s) => s.points)
        .map((p) => p.dy)
        .reduce((a, b) => a < b ? a : b);
    expect(top, lessThan(0)); // 根号顶部在基线之上
  });

  test('带次数的根号', () {
    final r = lay(r'\sqrt[3]{8}');
    expect(r.strokes, isNotEmpty);
    expect(r.warnings, isEmpty);
  });

  test('符号宏映射到已有字形；未知宏降级为文本并告警', () {
    expect(lay(r'\times').warnings, isEmpty);
    expect(lay(r'\pi').warnings, isEmpty);
    final bad = lay(r'\alpha');
    expect(bad.warnings.any((w) => w.contains('alpha')), isTrue);
    expect(bad.strokes, isNotEmpty); // 降级成普通文本，仍然画出来
  });

  test('measure 与 layout 尺寸一致（em 线性）', () {
    final m = MathLayout.measure(r'\frac{a}{b}');
    final r = lay(r'\frac{a}{b}', fs: 100);
    expect(r.width, closeTo(m.$1 * 100, 0.01));
    expect(r.ascent, closeTo(m.$2 * 100, 0.01));
  });

  test(r'write：\$...\$ 与普通文本混排，全部落在矩形内', () {
    final r = TextStrokes.write(
      text: r'x = $\frac{-b \pm \sqrt{b^2-4ac}}{2a}$ done',
      rect: const ui.Rect.fromLTWH(0, 0, 600, 140),
      color: const ui.Color(0xFF9FD8E8),
      strokeSize: 2,
      hanziLoaded: false,
    );
    expect(r.strokes, isNotEmpty);
    expect(r.skipped, isEmpty);
    for (final s in r.strokes) {
      for (final p in s.points) {
        expect(p.dx, inInclusiveRange(-1, 601));
        expect(p.dy, inInclusiveRange(-1, 141));
      }
    }
  });

  test(r'write：未配对的 \$ 告警并按普通字符排', () {
    final r = TextStrokes.write(
      text: r'价格 $5',
      rect: const ui.Rect.fromLTWH(0, 0, 400, 80),
      color: const ui.Color(0xFFFFFFFF),
      strokeSize: 2,
      hanziLoaded: false,
    );
    expect(r.warnings.any((w) => w.contains('配对')), isTrue);
    expect(r.strokes, isNotEmpty);
  });

  test('空数学式不崩', () {
    expect(lay('').strokes, isEmpty);
    expect(lay(r'\frac{}{}').strokes, isNotEmpty);
  });
}
