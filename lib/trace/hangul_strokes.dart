import 'dart:ui' as ui;

import '../ai/stroke_library.dart' show AiStrokeSpec;
import 'hangul_data.dart';
import 'hangul_syllable.dart';

/// Hangul 誊写字形：预组合音节（가–힣）与兼容 Jamo。
///
/// 数据来自 hangul-writer（MIT），音节布局按元音形状放置初声/中声/终声，
/// 不是系统字体骨架化，也不是真实手写笔顺图——它给出的是标准笔顺中心线。
class HangulStrokes {
  HangulStrokes._();

  static const double _boxW = 1024.0;
  static const double _boxTop = 900.0;
  static const double _boxBottom = -124.0;
  static const double _boxH = _boxTop - _boxBottom;
  static const double _margin = 0.04;

  static bool isSyllable(int cp) => HangulSyllable.isSyllable(cp);

  static bool isJamo(int cp) =>
      hangulJamo.containsKey(String.fromCharCode(cp));

  static List<AiStrokeSpec> specsFor(
    int cp, {
    required ui.Offset cellOrigin,
    required double cellW,
    required double cellH,
    required ui.Color color,
    required double size,
  }) {
    List<List<ui.Offset>>? medians;
    if (isSyllable(cp)) {
      medians = HangulSyllable.medians(cp);
    } else if (isJamo(cp)) {
      final raw = hangulJamo[String.fromCharCode(cp)]!;
      medians = [
        for (final stroke in raw)
          [for (final p in stroke) ui.Offset(p[0], p[1])],
      ];
    }
    if (medians == null) return const [];

    final out = <AiStrokeSpec>[];
    for (final stroke in medians) {
      final pts = <ui.Offset>[
        for (final p in stroke)
          ui.Offset(
            cellOrigin.dx +
                (p.dx / _boxW * (1 - 2 * _margin) + _margin) * cellW,
            cellOrigin.dy +
                ((_boxTop - p.dy) / _boxH * (1 - 2 * _margin) + _margin) *
                    cellH,
          ),
      ];
      if (pts.length >= 2) {
        out.add(AiStrokeSpec(
          color: color,
          size: size,
          points: pts,
          pressures: List<double>.filled(pts.length, 1.0),
        ));
      }
    }
    return out;
  }
}
