import 'dart:math' as math;
import 'dart:ui' show Brightness, Color;

import 'package:chalkboard_mvp/ui/app_palette.dart';
import 'package:flutter_test/flutter_test.dart';

/// WCAG 2.x 相对亮度对比度（只测不透明色）。
double _luminance(Color c) {
  final v = c.toARGB32();
  double channel(int shift) {
    final s = ((v >> shift) & 0xFF) / 255.0;
    return s <= 0.04045 ? s / 12.92 : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0);
}

double _contrast(Color fg, Color bg) {
  final a = _luminance(fg);
  final b = _luminance(bg);
  final hi = a > b ? a : b;
  final lo = a > b ? b : a;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('色板对比度（WCAG AA 正文 ≥4.5）', () {
    for (final brightness in Brightness.values) {
      for (final accent in AccentChoice.values) {
        test('${brightness.name} · ${accent.name}', () {
          final p = AppPalette.of(brightness, accent);
          for (final surface in [p.page, p.card]) {
            expect(_contrast(p.label, surface), greaterThanOrEqualTo(4.5),
                reason: 'label on $surface');
            expect(_contrast(p.secondaryLabel, surface),
                greaterThanOrEqualTo(4.5),
                reason: 'secondaryLabel on $surface');
            expect(_contrast(p.tertiaryLabel, surface),
                greaterThanOrEqualTo(4.5),
                reason: 'tertiaryLabel on $surface');
            expect(_contrast(p.accent, surface), greaterThanOrEqualTo(4.5),
                reason: 'accent on $surface');
            expect(_contrast(p.ai, surface), greaterThanOrEqualTo(4.5),
                reason: 'ai on $surface');
            expect(_contrast(p.danger, surface), greaterThanOrEqualTo(4.5),
                reason: 'danger on $surface');
          }
          expect(_contrast(p.onAccent, p.accentFill),
              greaterThanOrEqualTo(4.5),
              reason: 'onAccent on accentFill');
        });
      }
    }

    test('浅色三级灰与危险色换到达标色', () {
      final p = AppPalette.of(Brightness.light, AccentChoice.yellow);
      expect(p.tertiaryLabel, const Color(0xFF6E6E73));
      expect(p.danger, const Color(0xFFC42B1B));
    });

    test('强调色文字与填充拆成两个 token（黄浅色、蓝深色、蓝浅色填充同值）', () {
      final darkBlue = AppPalette.of(Brightness.dark, AccentChoice.blue);
      expect(darkBlue.accent, isNot(darkBlue.accentFill));
      final lightYellow = AppPalette.of(Brightness.light, AccentChoice.yellow);
      expect(lightYellow.accent, isNot(lightYellow.accentFill));
    });
  });
}
