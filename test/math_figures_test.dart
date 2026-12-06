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

  test('坐标系：尺寸按单位缩放，含刻度与数字', () {
    final r = lay(r'\axes{-3}{3}{-2}{2}');
    expect(r.warnings, isEmpty);
    // 左留白 0.85 + 6 格 × 0.7 + 右 0.35 = 5.4em
    expect(r.width, closeTo(5.4 * 60, 0.001));
    // 上留白 0.28 + 2 格 × 0.7 = 1.68em
    expect(r.ascent, closeTo(1.68 * 60, 0.001));
    // 下留白 0.62 + 2 格 × 0.7 = 2.02em
    expect(r.descent, closeTo(2.02 * 60, 0.001));
    expect(r.strokes, isNotEmpty);
  });

  test('坐标轴范围过大：不标数字但保留轴与刻度', () {
    final r = lay(r'\axes{-20}{20}{-20}{20}');
    expect(r.warnings.any((w) => w.contains('省略刻度数字')), isTrue);
    expect(r.strokes, isNotEmpty);
  });

  test('坐标轴参数不合法：降级为普通文本并告警', () {
    final r = lay(r'\axes{3}{-3}{-2}{2}');
    expect(r.warnings.any((w) => w.contains('\\axes')), isTrue);
    expect(r.strokes, isNotEmpty);
  });

  test('圆：半径决定宽高，一笔闭合', () {
    final r = lay(r'\circle{1.5}');
    expect(r.warnings, isEmpty);
    expect(r.width, closeTo(3.24 * 60, 0.001));
    expect(r.ascent, closeTo(1.5 * 60, 0.001));
    expect(r.descent, closeTo(1.5 * 60, 0.001));
    final first = r.strokes.first;
    expect(first.points.first.dx, closeTo(first.points.last.dx, 0.001));
    expect(first.points.first.dy, closeTo(first.points.last.dy, 0.001));
  });

  test('直角三角形与正方形：边长换算 + 直角记号', () {
    final t = lay(r'\triangle{3}{2}');
    expect(t.warnings, isEmpty);
    expect(t.width, closeTo(3.24 * 60, 0.001));
    expect(t.ascent, closeTo(2 * 60, 0.001));
    // 三条边 + 直角记号两条短线
    expect(t.strokes.length, 5);

    final s = lay(r'\square{2}');
    expect(s.width, closeTo(2.24 * 60, 0.001));
    expect(s.ascent, closeTo(2 * 60, 0.001));
    expect(s.strokes.length, 4);
  });

  test('几何参数非正数：降级并告警', () {
    final r = lay(r'\circle{0}');
    expect(r.warnings.any((w) => w.contains('正数')), isTrue);
    expect(r.strokes, isNotEmpty);
  });
}
