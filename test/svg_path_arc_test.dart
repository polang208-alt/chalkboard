import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/svg_path.dart';
import 'package:chalkboard_mvp/trace/svg_sketch.dart';

void main() {
  test('A 椭圆弧：半圆路径能采样出多点且落在包围盒内', () {
    final ps = SvgPathParser.parse('M 10 50 A 40 40 0 0 1 90 50', sampleStep: 4);
    expect(ps, hasLength(1));
    expect(ps.first.points.length, greaterThan(8));
    for (final p in ps.first.points) {
      expect(p.dx, inInclusiveRange(9, 91));
      expect(p.dy, inInclusiveRange(9, 91));
    }
    expect((ps.first.points.last - const ui.Offset(90, 50)).distance,
        lessThan(1.5));
  });

  test('相对 a 弧 + 闭合也能解析', () {
    final ps = SvgPathParser.parse(
        'M 50 10 a 40 40 0 1 1 0 80 a 40 40 0 1 1 0 -80 Z',
        sampleStep: 4);
    expect(ps, isNotEmpty);
    expect(ps.first.points.length, greaterThan(20));
    expect(ps.first.closed, isTrue);
  });

  test('参数不足不会抛异常（坏输出容错）', () {
    expect(() => SvgPathParser.parse('M 10 10 L 20'), returnsNormally);
    expect(() => SvgPathParser.parse('M 10 10 A 20 20 0 0 1'), returnsNormally);
    expect(() => SvgPathParser.parse('M 10 10 C 1 2 3'), returnsNormally);
  });

  test('Z 后紧跟数字不死循环（r10 回归：曾原地打转卡死 UI）', () {
    expect(() => SvgPathParser.parse('M 0 0 L 10 10 Z 5 5'), returnsNormally);
    final ps = SvgPathParser.parse('M 0 0 L 10 10 Z 5 5 Z', sampleStep: 4);
    expect(ps, isNotEmpty);
    // 大量垃圾 token 也必须在有界步数内返回
    expect(() => SvgPathParser.parse('M 0 0 Z ${'1 ' * 5000}'), returnsNormally);
    expect(() => SvgPathParser.parse('M 0 0 L 5 5 Z ${'9 ' * 50} L 1 1'),
        returnsNormally);
  });

  test('真实模型常见输出：逗号/负号/多子路径', () {
    final ps = SvgPathParser.parse(
      'M100,200 C120,150 180,150 200,200 L200,250 L100,250 Z '
      'M130,80 Q140,60 150,80 Q160,100 130,80',
      sampleStep: 3,
    );
    expect(ps.length, greaterThanOrEqualTo(2));
  });

  test('SvgSketch：含弧的月亮路径能画出笔画', () {
    final r = SvgSketch.toSpecs(
      'M 50 10 A 40 40 0 1 1 50 90 A 30 30 0 1 1 50 10 Z',
      target: const ui.Rect.fromLTWH(100, 100, 200, 200),
      color: const ui.Color(0xFFF6F1E4),
      strokeSize: 3,
    );
    expect(r.isEmpty, isFalse);
    expect(r.strokes, isNotEmpty);
  });
}
