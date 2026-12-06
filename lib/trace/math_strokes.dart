import 'dart:ui' as ui;

import '../ai/stroke_library.dart' show AiStrokeSpec;

/// 数学符号单线字形（手绘，0..100 字形框，y 向下）。
///
/// 之前算式只能写 ASCII 的 `+ - * / = ^ %`，`× ÷ √ ² ³ ≤ ≥ ≠ ≈ ± π` 等全部没有
/// 字形——AI 就算算对了，符号也会被跳过并告警。这里补上最常用的一批，
/// 让「续写算式」至少符号能写对（分式/上下标等二维排版仍不在此列）。
class MathStrokes {
  MathStrokes._();

  static const Map<int, List<List<(double, double)>>> _strokes = {
    // × 乘号
    0xD7: [
      [(18, 22), (82, 78)],
      [(82, 22), (18, 78)],
    ],
    // ÷ 除号
    0xF7: [
      [(16, 50), (84, 50)],
      [(50, 20), (58, 26), (50, 32), (42, 26), (50, 20)],
      [(50, 68), (58, 74), (50, 80), (42, 74), (50, 68)],
    ],
    // ± 正负号
    0xB1: [
      [(50, 14), (50, 56)],
      [(26, 35), (74, 35)],
      [(22, 78), (78, 78)],
    ],
    // √ 根号
    0x221A: [
      [(10, 56), (24, 60), (40, 88), (58, 12), (92, 12)],
    ],
    // ² 上标二（写在字格右上）
    0xB2: [
      [
        (52, 16),
        (62, 9),
        (74, 11),
        (76, 21),
        (66, 32),
        (52, 44),
        (78, 44),
      ],
    ],
    // ³ 上标三
    0xB3: [
      [
        (52, 13),
        (66, 9),
        (76, 15),
        (72, 24),
        (62, 26),
        (74, 32),
        (76, 42),
        (64, 48),
        (52, 43),
      ],
    ],
    // ° 度
    0xB0: [
      [
        (50, 12),
        (62, 18),
        (66, 30),
        (58, 42),
        (44, 42),
        (36, 30),
        (40, 18),
        (50, 12),
      ],
    ],
    // ≤ 小于等于
    0x2264: [
      [(80, 16), (22, 38), (80, 60)],
      [(22, 80), (80, 80)],
    ],
    // ≥ 大于等于
    0x2265: [
      [(20, 16), (78, 38), (20, 60)],
      [(20, 80), (78, 80)],
    ],
    // ≠ 不等于
    0x2260: [
      [(16, 36), (84, 36)],
      [(16, 64), (84, 64)],
      [(62, 16), (38, 84)],
    ],
    // ≈ 约等于
    0x2248: [
      [(14, 38), (30, 28), (50, 38), (70, 48), (86, 38)],
      [(14, 68), (30, 58), (50, 68), (70, 78), (86, 68)],
    ],
    // π 圆周率
    0x3C0: [
      [(16, 26), (84, 26)],
      [(36, 26), (32, 84)],
      [(64, 26), (64, 70), (74, 84)],
    ],
    // ∑ 求和
    0x2211: [
      [(80, 14), (20, 14), (52, 50), (20, 86), (80, 86)],
    ],
    // ∫ 积分
    0x222B: [
      [(72, 10), (58, 16), (50, 32), (50, 68), (42, 84), (28, 90)],
    ],
    // ∞ 无穷
    0x221E: [
      [
        (50, 50),
        (36, 32),
        (20, 36),
        (14, 50),
        (20, 64),
        (36, 68),
        (50, 50),
        (64, 32),
        (80, 36),
        (86, 50),
        (80, 64),
        (64, 68),
        (50, 50),
      ],
    ],
    // ％ 全角百分号
    0xFF05: [
      [(74, 14), (26, 86)],
      [(28, 18), (38, 14), (44, 24), (38, 34), (28, 30), (28, 18)],
      [(62, 66), (72, 62), (78, 72), (72, 82), (62, 78), (62, 66)],
    ],
  };

  static bool isSupported(int cp) => _strokes.containsKey(cp);

  static List<List<(double, double)>>? strokes(int cp) => _strokes[cp];

  /// 排版步进（em）：运算符略窄；上标与度更窄。
  static double advanceEm(int cp) {
    if (!isSupported(cp)) return 0;
    return switch (cp) {
      0xB2 || 0xB3 || 0xB0 => 0.55,
      0xD7 || 0xF7 || 0xB1 || 0x2264 || 0x2265 || 0x2260 || 0x2248 => 0.85,
      _ => 1.0,
    };
  }

  /// 换算成世界坐标笔画（cell 左上角 cellOrigin，字形框 0..100 等比铺入）。
  static List<AiStrokeSpec> specsFor(
    int cp, {
    required ui.Offset cellOrigin,
    required double cellW,
    required double cellH,
    required ui.Color color,
    required double size,
  }) {
    final shape = strokes(cp);
    if (shape == null) return const [];
    final out = <AiStrokeSpec>[];
    for (final stroke in shape) {
      final pts = <ui.Offset>[
        for (final (gx, gy) in stroke)
          ui.Offset(
            cellOrigin.dx + gx / 100 * cellW,
            cellOrigin.dy + gy / 100 * cellH,
          ),
      ];
      if (pts.length < 2) continue;
      out.add(AiStrokeSpec(
        color: color,
        size: size,
        points: pts,
        pressures: List<double>.filled(pts.length, 1.0),
      ));
    }
    return out;
  }
}
