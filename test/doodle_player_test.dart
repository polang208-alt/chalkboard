import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/draw/doodle_library.dart' show DoodleSample;
import 'package:chalkboard_mvp/draw/doodle_player.dart' show DoodlePlayer;
import 'package:chalkboard_mvp/draw/doodle_router.dart' show DoodleSeed;
import 'package:chalkboard_mvp/trace/svg_to_strokes.dart' show SvgTraceResult;

void main() {
  const target = ui.Rect.fromLTWH(100, 200, 300, 300);
  final sample = DoodleSample([
    [
      const ui.Offset(100, 100),
      const ui.Offset(500, 300),
      const ui.Offset(900, 800)
    ],
    [const ui.Offset(200, 500), const ui.Offset(800, 500)],
  ]);

  test('生成真实笔画：点序、压感、范围、taper', () {
    final r = DoodlePlayer.build(
      sample: sample,
      target: target,
      seed: DoodleSeed(42),
      strokeSize: 2.5,
      label: '测试',
    );
    expect(r.strokes.length, 2);
    expect(r.pathCount, 2);
    expect(r.modeLabel, '测试');
    for (final s in r.strokes) {
      expect(s.points.length, greaterThanOrEqualTo(2));
      expect(s.pressures, isNotNull);
      expect(s.pressures!.length, s.points.length);
      if (s.points.length >= 3) {
        final peak = s.pressures!.reduce((a, b) => a > b ? a : b);
        expect(s.pressures!.first, lessThan(peak));
        expect(s.pressures!.last, lessThan(peak));
      }
      for (final p in s.points) {
        expect(p.dx, inInclusiveRange(target.left - 80, target.right + 80));
        expect(p.dy, inInclusiveRange(target.top - 80, target.bottom + 80));
      }
    }
  });

  test('同 seed 可复现，换 seed 至少有一处不同', () {
    SvgTraceResult build(int v) => DoodlePlayer.build(
          sample: sample,
          target: target,
          seed: DoodleSeed(v),
          strokeSize: 2.5,
          label: 'x',
        );
    final a = build(7), b = build(7), c = build(8);
    expect(a.strokes.first.points.first, b.strokes.first.points.first);
    expect(a.strokes.first.points.first, isNot(c.strokes.first.points.first));
  });
}
