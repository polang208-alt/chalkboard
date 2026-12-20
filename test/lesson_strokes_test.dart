import 'dart:ui' as ui;

import 'package:chalkboard_mvp/ai/lesson_strokes.dart';
import 'package:chalkboard_mvp/ai/visual_lesson_transport.dart';
import 'package:flutter_test/flutter_test.dart';

LessonMark _mark(
  String kind,
  List<(double, double)> points, {
  String color = 'white',
  String? text,
}) =>
    (
      kind: kind,
      color: color,
      points: [for (final p in points) ui.Offset(p.$1, p.$2)],
      text: text,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const target = ui.Rect.fromLTWH(100, 50, 360, 260);
  ui.Color colorOf(String name) => switch (name) {
        'yellow' => const ui.Color(0xFFEBD65A),
        'blue' => const ui.Color(0xFFA7C6E9),
        _ => const ui.Color(0xFFF6F1E4),
      };

  Future<LessonStrokeResult> build(List<LessonMark> marks) => LessonStrokes.toSpecs(
        (title: 't', caption: 'c', marks: marks),
        target: target,
        colorOf: colorOf,
      );

  test('折线：映射到目标矩形内，按间距补点', () async {
    final r = await build([_mark('line', [(18, 18), (342, 18)])]);
    expect(r.strokes, hasLength(1));
    final points = r.strokes.single.points;
    expect(points.first, const ui.Offset(118, 68));
    expect(points.last, const ui.Offset(442, 68));
    expect(points.length, greaterThan(10));
    expect(r.strokes.single.color, const ui.Color(0xFFF6F1E4));
  });

  test('箭头：主干 + 头部两翼，颜色跟随图元', () async {
    final r = await build([_mark('arrow', [(40, 40), (200, 40)], color: 'yellow')]);
    expect(r.strokes, hasLength(2));
    expect(r.strokes.first.color, const ui.Color(0xFFEBD65A));
    final head = r.strokes.last.points;
    expect(head, hasLength(3));
    expect(head[1], r.strokes.first.points.last);
  });

  test('椭圆与三次贝塞尔：采样成闭合 / 连续折线', () async {
    final r = await build([
      _mark('ellipse', [(40, 40), (200, 120)]),
      _mark('curve', [(40, 200), (100, 150), (160, 250), (220, 200)]),
    ]);
    expect(r.strokes, hasLength(2));
    final oval = r.strokes.first.points;
    expect(oval.first, oval.last);
    expect(oval.length, greaterThan(30));
    expect(r.strokes.last.points.first, const ui.Offset(140, 250));
    expect(r.strokes.last.points.last, const ui.Offset(320, 250));
  });

  test('标签：写成真实笔顺的粉笔字；笔触跟着字号走；没有字形时告警不静默丢', () async {
    final ok = await build([_mark('label', [(180, 130)], text: '底')]);
    expect(ok.strokes, isNotEmpty);
    expect(ok.warnings, isEmpty);
    for (final s in ok.strokes) {
      expect(s.points.length, greaterThanOrEqualTo(2));
      // 20 高的格子 → 字号约 15 → 笔触约 1.4；固定 3.2 时笔画比字还宽，会糊。
      expect(s.size, lessThan(2.0));
    }

    final missing = await build([_mark('label', [(180, 130)], text: '\u{1F600}')]);
    expect(missing.strokes, isEmpty);
    expect(missing.warnings, hasLength(1));
  });

  test('板书缩小时：字号有下限，笔触不跟着变粗', () async {
    const small = ui.Rect.fromLTWH(0, 0, 223, 161); // 0.62 倍
    final r = await LessonStrokes.toSpecs(
      (title: 't', caption: 'c', marks: [_mark('label', [(180, 130)], text: '底')]),
      target: small,
      colorOf: colorOf,
    );
    expect(r.strokes, isNotEmpty);
    var top = double.infinity, bottom = -double.infinity;
    for (final s in r.strokes) {
      expect(s.size, lessThan(1.6));
      for (final p in s.points) {
        top = p.dy < top ? p.dy : top;
        bottom = p.dy > bottom ? p.dy : bottom;
      }
    }
    // 字号下限 18（世界单位）→ 字高不会缩成看不清的小字。
    expect(bottom - top, greaterThan(9));
  });
}
