import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;

import '../ai/stroke_library.dart' show AiStrokeSpec;
import 'japanese_kana.dart';
import 'svg_path.dart';

/// 日语誊写字形：假名用 Hershey 单线字形，汉字用 KanjiVG 笔顺中心线。
///
/// - 假名数据随代码打包（约 28KB），立即可用；小假名由基字缩放合成，
///   濁音/半濁音的「ゔ/ヴ」等由基字 + 点组成。
/// - 常用汉字（2136 字）按需从 asset 加载，只在检测到假名时才读取。
/// - 两者统一输出世界坐标 `AiStrokeSpec`，与中文/英文共用粉笔渲染管线。
class JapaneseStrokes {
  JapaneseStrokes._();

  static const String _kanjiAsset = 'assets/japanese/kanjivg_joyo.txt';
  static const double _kanaMargin = 0.04;
  static const double _kanjiMargin = 0.04;
  static const double _kanjiBox = 109.0;

  static Map<int, List<String>>? _kanji;

  static bool isKana(int cp) =>
      (cp >= 0x3041 && cp <= 0x3097) || (cp >= 0x30A1 && cp <= 0x30FA);

  static bool isSmallKana(int cp) =>
      _smallBase.containsKey(cp) || _dakutenBase.containsKey(cp);

  static bool isKanji(int cp) => _kanji?.containsKey(cp) ?? false;

  static bool hasKana(String text) => text.runes.any(isKana);

  static Future<bool> ensureKanjiLoaded() async {
    if (_kanji != null) return true;
    try {
      final raw = await rootBundle.loadString(_kanjiAsset);
      final map = <int, List<String>>{};
      for (final line in const LineSplitter().convert(raw)) {
        if (line.isEmpty) continue;
        final parts = line.split('\t');
        if (parts.length < 2) continue;
        final cp = int.tryParse(parts.first, radix: 16);
        if (cp == null) continue;
        map[cp] = parts.sublist(1);
      }
      _kanji = map;
      return true;
    } catch (_) {
      _kanji = null;
      return false;
    }
  }

  @visibleForTesting
  static void debugLoadKanji(Map<int, List<String>> data) => _kanji = data;

  @visibleForTesting
  static void debugReset() {
    _kanji = null;
  }

  static List<AiStrokeSpec> specsFor(
    int cp, {
    required ui.Offset cellOrigin,
    required double cellW,
    required double cellH,
    required ui.Color color,
    required double size,
  }) {
    if (isKana(cp))
      return _kanaSpecs(cp, cellOrigin, cellW, cellH, color, size);
    final paths = _kanji?[cp];
    if (paths == null) return const [];
    final out = <AiStrokeSpec>[];
    for (final d in paths) {
      for (final poly in SvgPathParser.parse(d, sampleStep: 2.5)) {
        final pts = <ui.Offset>[
          for (final p in poly.points)
            ui.Offset(
              cellOrigin.dx +
                  (p.dx / _kanjiBox * (1 - 2 * _kanjiMargin) + _kanjiMargin) *
                      cellW,
              cellOrigin.dy +
                  (p.dy / _kanjiBox * (1 - 2 * _kanjiMargin) + _kanjiMargin) *
                      cellH,
            ),
        ];
        if (pts.length >= 2) out.add(_spec(pts, color, size));
      }
    }
    return out;
  }

  static List<AiStrokeSpec> _kanaSpecs(
    int cp,
    ui.Offset origin,
    double cellW,
    double cellH,
    ui.Color color,
    double size,
  ) {
    final dakuten = _dakutenBase[cp];
    final base = dakuten ?? _smallBase[cp] ?? cp;
    final path = kanaPaths[base];
    if (path == null) return const [];
    final spanX = kanaMaxX - kanaMinX;
    final spanY = kanaMaxY - kanaMinY;
    final small = _smallBase.containsKey(cp);
    final centerX = origin.dx + cellW / 2;
    final centerY = origin.dy + cellH / 2;

    final out = <AiStrokeSpec>[];
    for (final poly in SvgPathParser.parse(path, sampleStep: 1.0)) {
      final pts = <ui.Offset>[
        for (final p in poly.points)
          ui.Offset(
            origin.dx +
                ((p.dx - kanaMinX) / spanX * (1 - 2 * _kanaMargin) +
                        _kanaMargin) *
                    cellW,
            origin.dy +
                ((p.dy - kanaMinY) / spanY * (1 - 2 * _kanaMargin) +
                        _kanaMargin) *
                    cellH,
          ),
      ];
      if (small) {
        for (var i = 0; i < pts.length; i++) {
          pts[i] = ui.Offset(
            centerX + (pts[i].dx - centerX) * 0.72,
            centerY + (pts[i].dy - centerY) * 0.72,
          );
        }
      }
      if (pts.length >= 2) out.add(_spec(pts, color, size));
    }

    if (dakuten != null) {
      // 右上两点（濁点）。
      out.add(_spec([
        ui.Offset(origin.dx + 0.56 * cellW, origin.dy + 0.20 * cellH),
        ui.Offset(origin.dx + 0.74 * cellW, origin.dy + 0.10 * cellH),
      ], color, size));
      out.add(_spec([
        ui.Offset(origin.dx + 0.60 * cellW, origin.dy + 0.30 * cellH),
        ui.Offset(origin.dx + 0.78 * cellW, origin.dy + 0.20 * cellH),
      ], color, size));
    }
    return out;
  }

  static AiStrokeSpec _spec(
    List<ui.Offset> pts,
    ui.Color color,
    double size,
  ) =>
      AiStrokeSpec(
        color: color,
        size: size,
        points: pts,
        pressures: List<double>.filled(pts.length, 1.0),
      );

  /// 小假名 → 基字（缩放合成）。
  static const Map<int, int> _smallBase = {
    0x3041: 0x3042, // ぁ
    0x3043: 0x3044, // ぃ
    0x3045: 0x3046, // ぅ
    0x3047: 0x3048, // ぇ
    0x3049: 0x304A, // ぉ
    0x3063: 0x3064, // っ
    0x3083: 0x3084, // ゃ
    0x3085: 0x3086, // ゅ
    0x3087: 0x3088, // ょ
    0x308E: 0x308F, // ゎ
    0x30A1: 0x30A2, // ァ
    0x30A3: 0x30A4, // ィ
    0x30A5: 0x30A6, // ゥ
    0x30A7: 0x30A8, // ェ
    0x30A9: 0x30AA, // ォ
    0x30C3: 0x30C4, // ッ
    0x30E3: 0x30E4, // ャ
    0x30E5: 0x30E6, // ュ
    0x30E7: 0x30E8, // ョ
    0x30EE: 0x30EF, // ヮ
    0x3095: 0x304B, // ゕ
    0x3096: 0x3051, // ゖ
    0x30F5: 0x30AB, // ヵ
    0x30F6: 0x30B1, // ヶ
  };

  /// 基字 + 濁点合成的假名。
  static const Map<int, int> _dakutenBase = {
    0x3094: 0x3046, // ゔ
    0x30F4: 0x30A6, // ヴ
    0x30F7: 0x30EF, // ヷ
    0x30F8: 0x30F0, // ヸ
    0x30F9: 0x30F1, // ヹ
    0x30FA: 0x30F2, // ヺ
  };
}
