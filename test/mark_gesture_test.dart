import 'dart:math' as math;
import 'dart:ui' show Color, Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/mark_gesture.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';

Stroke _mk(List<Offset> pts) {
  const style = StrokeStyle(color: Color(0xFFF6F1E4), size: 6);
  return Stroke(
    style,
    [for (final p in pts) StrokePoint(p, .5)],
    true,
  );
}

void main() {
  group('classifyMark 几何分类', () {
    test('整圆 → circle，region 覆盖圆心', () {
      const c = Offset(200, 300), r = 80.0;
      final pts = <Offset>[
        for (var i = 0; i <= 30; i++)
          c + Offset(r * math.cos(i / 30 * 2 * math.pi),
              r * math.sin(i / 30 * 2 * math.pi)),
      ];
      final m = classifyMark(_mk(pts));
      expect(m, isNotNull);
      expect(m!.kind, MarkKind.circle);
      expect(m.region.contains(c), isTrue);
    });

    test('半开环 + 末端回钩（问号形）→ question', () {
      const c = Offset(100, 100), r = 40.0;
      final pts = <Offset>[ 
        // 弧：从 -160° 扫到 100°（留缺口）
        for (var i = 0; i <= 20; i++)
          c + Offset(
            r * math.cos((-160 + i * 13) * math.pi / 180),
            r * math.sin((-160 + i * 13) * math.pi / 180),
          ),
        // 钩：往回带
        const Offset(88, 152),
        const Offset(82, 158),
        const Offset(78, 148),
      ];
      final m = classifyMark(_mk(pts));
      expect(m, isNotNull);
      expect(m!.kind, MarkKind.question);
      expect(m.anchor, const Offset(78, 148));
    });

    test('长主干 + 末端短回钩 → arrow，方向沿主干', () {
      final pts = <Offset>[
        const Offset(50, 300),
        for (var x = 62.0; x <= 330; x += 14) Offset(x, 300),
        // 回钩
        const Offset(344, 312),
        const Offset(338, 318),
        const Offset(326, 310),
        const Offset(318, 302),
        const Offset(316, 300),
      ];
      final m = classifyMark(_mk(pts));
      expect(m, isNotNull);
      expect(m!.kind, MarkKind.arrow);
      expect(m.direction, isNotNull);
      expect(m.direction!.dx, greaterThan(0.9)); // 主方向 ≈ +x
      expect(m.anchor, const Offset(316, 300));
    });

    test('一笔之字自交 → cross，anchor = 交点', () {
      final cross = <Offset>[
        // 段1：左上→右下对角
        for (var t = 0.0; t <= 1; t += 0.125)
          Offset(100 + t * 140, 100 + t * 140),
        // 段2：右上→左下对角（与段1 相交于中心）
        for (var t = 0.0; t <= 1; t += 0.125)
          Offset(240 - t * 140, 100 + t * 140),
      ];
      final m = classifyMark(_mk(cross));
      expect(m, isNotNull);
      expect(m!.kind, MarkKind.cross);
      expect(m.anchor, const Offset(170, 170));
    });

    test('长横线 → 非标记', () {
      final pts = <Offset>[
        for (var x = 40.0; x <= 400; x += 16) Offset(x, 200),
      ];
      expect(classifyMark(_mk(pts)), isNull);
    });

    test('普通曲线（正弦）→ 非标记', () {
      final pts = <Offset>[
        for (var i = 0; i <= 40; i++)
          Offset(40.0 + i * 12, 200 + 40 * math.sin(i * 0.4)),
      ];
      expect(classifyMark(_mk(pts)), isNull);
    });

    test('板擦笔画 → 非标记', () {
      final s = Stroke(
        const StrokeStyle.eraser(),
        [
          for (var i = 0; i < 20; i++)
            StrokePoint(Offset(50.0 + i * 10, 100), .5),
        ],
        true,
      );
      expect(classifyMark(s), isNull);
    });

    test('单点/超短涂 → 非标记', () {
      expect(classifyMark(_mk(const [Offset(10, 10)])), isNull);
      expect(
        classifyMark(_mk(const [Offset(10, 10), Offset(14, 12), Offset(12, 15)])),
        isNull,
      );
    });
  });
}
