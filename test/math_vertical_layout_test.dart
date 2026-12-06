import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/math_layout.dart';

void main() {
  MathLayoutResult lay(String tex, {double fs = 60}) => MathLayout.layout(
        tex,
        origin: ui.Offset.zero,
        fontSize: fs,
        color: const ui.Color(0xFF9FD8E8),
        strokeSize: 2,
        hanziLoaded: false,
      );

  test('竖式乘法：多行 + 两条横线，结果行落在基线上', () {
    final r = lay(r'\vmul{123}{45}');
    expect(r.warnings, isEmpty);
    expect(r.strokes, isNotEmpty);

    final rules = r.strokes
        .where((s) =>
            s.points.length == 2 &&
            (s.points.first.dy - s.points.last.dy).abs() < 0.001 &&
            (s.points.first.dx - s.points.last.dx).abs() > r.width * 0.9)
        .toList();
    expect(rules.length, 2, reason: '乘数行下一条、总分积上一条');

    final maxY = r.strokes
        .expand((s) => s.points)
        .map((p) => p.dy)
        .reduce(math.max);
    expect(maxY, lessThanOrEqualTo(r.descent + 0.01));

    // 5 行（123 / ×45 / 615 / 4920 / 5535）很高，不是单行数学式。
    expect(r.ascent, greaterThan(3.5 * 60));
    expect(r.width, greaterThan(4 * 60 * 0.5));
  });

  test('竖式加法：结果占满最宽列，横线只有一条', () {
    final r = lay(r'\vadd{99}{1}');
    expect(r.warnings, isEmpty);
    final rules = r.strokes.where((s) =>
        s.points.length == 2 &&
        (s.points.first.dy - s.points.last.dy).abs() < 0.001);
    expect(rules.length, 1);
    expect(r.ascent, greaterThan(2 * 60));
  });

  test('measure 与 layout 尺寸一致（竖式同样成立）', () {
    final (w, asc, desc) = MathLayout.measure(r'\vmul{12}{34}');
    final r = lay(r'\vmul{12}{34}');
    expect(w * 60, closeTo(r.width, 0.001));
    expect(asc * 60, closeTo(r.ascent, 0.001));
    expect(desc * 60, closeTo(r.descent, 0.001));
  });

  test('长除法：厂字括号 + 分步横线', () {
    final r = lay(r'\vdiv{288}{12}');
    expect(r.warnings, isEmpty);
    final lines = r.strokes
        .where((s) => s.points.length == 2)
        .toList();
    // 2 条分步横线 + 括号的竖线/横线
    expect(lines.length, greaterThanOrEqualTo(4));
    final vertical = lines.where(
        (s) => (s.points.first.dx - s.points.last.dx).abs() < 0.001);
    expect(vertical, isNotEmpty, reason: '厂字竖线');
    expect(r.ascent, greaterThan(3 * 60));
  });

  test('长除法参数不合法：降级为普通文本并告警', () {
    final r = lay(r'\vdiv{3}{12}');
    expect(r.warnings.any((w) => w.contains('除数')), isTrue);
    expect(r.strokes, isNotEmpty);
  });

  test('参数不是整数：降级为普通文本并告警，不丢内容', () {
    final r = lay(r'\vadd{1.5}{2}');
    expect(r.warnings.any((w) => w.contains('整数')), isTrue);
    expect(r.strokes, isNotEmpty);
    expect(r.width, greaterThan(0));
  });
}
