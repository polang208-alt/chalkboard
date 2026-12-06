import 'dart:ui' as ui;

import 'package:unorm_dart/unorm_dart.dart' as unorm;

import '../ai/stroke_library.dart' show AiStrokeSpec;
import 'latin_strokes.dart';

/// 拉丁扩展字符：重音字母 + 特殊字母 + en dash。
///
/// 做法：NFD 分解成 ASCII 基字母 + 组合记号，基字母复用 Hershey 单线字形，
/// 记号由这里的手绘短笔画叠加。这样不需要额外字体/字库，完全离线，
/// 且和已有英文誊写共用同一套粉笔渲染器。
///
/// 不是真实手写笔顺——拉丁字形是 font-defined，见 README 的诚实边界。
class LatinExtended {
  LatinExtended._();

  static const double _spaceEm = 0.34;

  /// NFD 不分解的特殊字母。
  static const Map<int, _Special> _special = {
    0x00D8: _Special.overlayO, // Ø
    0x00F8: _Special.overlayO, // ø
    0x0141: _Special.overlayL, // Ł
    0x0142: _Special.overlayL, // ł
    0x0110: _Special.overlayD, // Đ
    0x0111: _Special.overlayD, // đ
    0x00F0: _Special.overlayD, // ð
    0x00FE: _Special.thorn, // þ
    0x014B: _Special.eng, // ŋ
    0x0131: _Special.dotlessI, // ı
    0x00DF: _Special.eszett, // ß
    0x00E6: _Special.ae, // æ
    0x00C6: _Special.ae, // Æ
    0x0153: _Special.oe, // œ
    0x0152: _Special.oe, // Œ
    0x2013: _Special.enDash, // –
  };

  static const Map<int, _Mark> _combining = {
    0x0300: _Mark.grave,
    0x0301: _Mark.acute,
    0x0302: _Mark.circumflex,
    0x0303: _Mark.tilde,
    0x0304: _Mark.macron,
    0x0306: _Mark.breve,
    0x0307: _Mark.dotAbove,
    0x0308: _Mark.diaeresis,
    0x030A: _Mark.ring,
    0x030B: _Mark.doubleAcute,
    0x030C: _Mark.caron,
    0x0327: _Mark.cedilla,
    0x0328: _Mark.ogonek,
  };

  static final Map<int, ({int base, List<_Mark> marks})?> _decomp = {};

  static bool isSupported(int cp) {
    if (cp == 0x20) return true;
    if (LatinStrokes.isSupported(cp)) return false; // ASCII 走原管线
    if (_special.containsKey(cp)) return true;
    return _decomposition(cp) != null;
  }

  /// 是否是字母（用于誊写闸门计数）；en dash 不算。
  static bool isLetter(int cp) {
    if (!isSupported(cp)) return false;
    return cp != 0x2013;
  }

  static double advanceEm(int cp) {
    if (cp == 0x20) return _spaceEm;
    final special = _special[cp];
    if (special != null) return _specialAdvance(special);
    final d = _decomposition(cp);
    if (d == null) return 0;
    final baseAdv = LatinStrokes.advanceEm(d.base);
    return baseAdv > 0 ? baseAdv : 0.5;
  }

  static List<AiStrokeSpec> specsFor(
    int cp, {
    required ui.Offset baselineOrigin,
    required double fontSize,
    required ui.Color color,
    required double size,
  }) {
    final ox = baselineOrigin.dx;
    final oy = baselineOrigin.dy;
    final special = _special[cp];
    if (special != null) {
      switch (special) {
        case _Special.overlayO:
          return [
            ..._baseSpecs(0x6F, ox, oy, fontSize, color, size),
            ..._polySpecs(_overlayO(), ox, oy, fontSize, color, size),
          ];
        case _Special.overlayL:
          return [
            ..._baseSpecs(0x6C, ox, oy, fontSize, color, size),
            ..._polySpecs(_overlayL(), ox, oy, fontSize, color, size),
          ];
        case _Special.overlayD:
          return [
            ..._baseSpecs(0x64, ox, oy, fontSize, color, size),
            ..._polySpecs(_overlayD(), ox, oy, fontSize, color, size),
          ];
        case _Special.thorn:
          return [
            ..._baseSpecs(0x62, ox, oy, fontSize, color, size),
            ..._polySpecs(_thornTail(), ox, oy, fontSize, color, size),
          ];
        case _Special.eng:
          return [
            ..._baseSpecs(0x6E, ox, oy, fontSize, color, size),
            ..._polySpecs(_engTail(), ox, oy, fontSize, color, size),
          ];
        case _Special.dotlessI:
          return _polySpecs(_dotlessI(), ox, oy, fontSize, color, size);
        case _Special.eszett:
          return _polySpecs(_eszett(), ox, oy, fontSize, color, size);
        case _Special.ae:
          return [
            ..._baseSpecs(0x61, ox, oy, fontSize, color, size),
            ..._baseSpecs(
                0x65, ox + 0.45 * fontSize, oy, fontSize, color, size),
          ];
        case _Special.oe:
          return [
            ..._baseSpecs(0x6F, ox, oy, fontSize, color, size),
            ..._baseSpecs(
                0x65, ox + 0.45 * fontSize, oy, fontSize, color, size),
          ];
        case _Special.enDash:
          return _polySpecs(_enDash(), ox, oy, fontSize, color, size);
      }
    }

    final d = _decomposition(cp);
    if (d == null) return const [];
    final baseAdv = LatinStrokes.advanceEm(d.base);
    final cx = baseAdv / 2;
    final high = _isTallBase(d.base);
    final noDot = (d.base == 0x69 || d.base == 0x6A) && d.marks.isNotEmpty;
    final out = <AiStrokeSpec>[
      ..._baseSpecs(d.base, ox, oy, fontSize, color, size, dotless: noDot),
    ];
    for (final mark in d.marks) {
      out.addAll(_polySpecs(
          _markPolylines(mark, cx, high), ox, oy, fontSize, color, size));
    }
    return out;
  }

  // ---------------- 笔画工具 ----------------

  static List<AiStrokeSpec> _baseSpecs(
    int cp,
    double ox,
    double oy,
    double fs,
    ui.Color color,
    double size, {
    bool dotless = false,
  }) {
    final glyph = LatinStrokes.glyph(cp);
    if (glyph == null) return const [];
    final lines =
        dotless ? glyph.polylines.where(_notDot).toList() : glyph.polylines;
    final out = <AiStrokeSpec>[];
    for (final line in lines) {
      final pts = <ui.Offset>[
        for (final p in line) ui.Offset(ox + p.dx * fs, oy - p.dy * fs),
      ];
      if (pts.length >= 2) {
        out.add(_spec(pts, color, size));
      }
    }
    return out;
  }

  /// [polys] 是相对字符原点的 em 坐标（y 向上，基线 0）。
  static List<AiStrokeSpec> _polySpecs(
    List<List<ui.Offset>> polys,
    double ox,
    double oy,
    double fs,
    ui.Color color,
    double size,
  ) {
    final out = <AiStrokeSpec>[];
    for (final line in polys) {
      final pts = <ui.Offset>[
        for (final p in line) ui.Offset(ox + p.dx * fs, oy - p.dy * fs),
      ];
      if (pts.length >= 2) {
        out.add(_spec(pts, color, size));
      }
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

  // ---------------- 内部数据 ----------------

  static ({int base, List<_Mark> marks})? _decomposition(int cp) {
    final cached = _decomp[cp];
    if (cached != null) return cached;
    final runes = unorm.nfd(String.fromCharCode(cp)).runes.toList();
    if (runes.length < 2 || !LatinStrokes.isSupported(runes.first)) {
      return _decomp[cp] = null;
    }
    final marks = <_Mark>[];
    for (final r in runes.skip(1)) {
      final m = _combining[r];
      if (m == null) return _decomp[cp] = null;
      marks.add(m);
    }
    final result = (base: runes.first, marks: marks);
    return _decomp[cp] = result;
  }

  static bool _notDot(List<ui.Offset> line) {
    var lo = double.infinity, hi = -double.infinity;
    for (final p in line) {
      if (p.dy < lo) lo = p.dy;
      if (p.dy > hi) hi = p.dy;
    }
    return !(hi - lo < 0.10 && hi > 0.5);
  }

  static bool _isTallBase(int cp) {
    if (cp >= 0x41 && cp <= 0x5A) return true;
    return const [0x62, 0x64, 0x66, 0x68, 0x6B, 0x6C, 0x74].contains(cp);
  }

  static List<List<ui.Offset>> _markPolylines(_Mark m, double cx, bool high) {
    final y = high ? 0.74 : 0.52;
    const h = 0.12;
    const dot = 0.0015;
    switch (m) {
      case _Mark.acute:
        return [
          [ui.Offset(cx - 0.06, y), ui.Offset(cx + 0.09, y + h)]
        ];
      case _Mark.grave:
        return [
          [ui.Offset(cx + 0.06, y), ui.Offset(cx - 0.09, y + h)]
        ];
      case _Mark.circumflex:
        return [
          [
            ui.Offset(cx - 0.11, y),
            ui.Offset(cx, y + h),
            ui.Offset(cx + 0.11, y)
          ]
        ];
      case _Mark.tilde:
        return [
          [
            ui.Offset(cx - 0.11, y + 0.03),
            ui.Offset(cx - 0.04, y + h),
            ui.Offset(cx + 0.03, y + 0.02),
            ui.Offset(cx + 0.11, y + h - 0.02)
          ]
        ];
      case _Mark.macron:
        return [
          [ui.Offset(cx - 0.11, y + 0.06), ui.Offset(cx + 0.11, y + 0.06)]
        ];
      case _Mark.breve:
        return [
          [
            ui.Offset(cx - 0.10, y + h),
            ui.Offset(cx - 0.05, y + 0.01),
            ui.Offset(cx + 0.05, y + 0.01),
            ui.Offset(cx + 0.10, y + h)
          ]
        ];
      case _Mark.dotAbove:
        return [
          [ui.Offset(cx, y + 0.05), ui.Offset(cx + dot, y + 0.05)]
        ];
      case _Mark.diaeresis:
        return [
          [
            ui.Offset(cx - 0.09, y + 0.05),
            ui.Offset(cx - 0.09 + dot, y + 0.05)
          ],
          [
            ui.Offset(cx + 0.07, y + 0.05),
            ui.Offset(cx + 0.07 + dot, y + 0.05)
          ],
        ];
      case _Mark.ring:
        return [
          [
            for (var i = 0; i <= 10; i++)
              ui.Offset(
                cx + 0.06 * _cosDeg(i * 36),
                y + 0.06 + 0.06 * _sinDeg(i * 36),
              )
          ]
        ];
      case _Mark.caron:
        return [
          [
            ui.Offset(cx - 0.11, y + h),
            ui.Offset(cx, y),
            ui.Offset(cx + 0.11, y + h)
          ]
        ];
      case _Mark.doubleAcute:
        return [
          [ui.Offset(cx - 0.10, y), ui.Offset(cx - 0.01, y + h)],
          [ui.Offset(cx + 0.01, y), ui.Offset(cx + 0.10, y + h)],
        ];
      case _Mark.cedilla:
        return [
          [
            ui.Offset(cx - 0.05, -0.06),
            ui.Offset(cx + 0.03, -0.10),
            ui.Offset(cx + 0.08, -0.05),
            ui.Offset(cx + 0.09, -0.13)
          ]
        ];
      case _Mark.ogonek:
        return [
          [
            ui.Offset(cx + 0.12, -0.03),
            ui.Offset(cx + 0.06, -0.11),
            ui.Offset(cx + 0.01, -0.15)
          ]
        ];
    }
  }

  static double _cosDeg(double deg) {
    const d = 3.141592653589793 / 180;
    final r = deg * d;
    // 只用于 36° 整数倍的圆环；用 cos/sin 展开到 4 阶足够。
    final x = r.abs() % (2 * 3.141592653589793);
    const table = [
      1.0,
      0.809016994,
      0.309016994,
      -0.309016994,
      -0.809016994,
      -1.0,
      -0.809016994,
      -0.309016994,
      0.309016994,
      0.809016994,
      1.0
    ];
    final idx = (x / (36 * d)).round().clamp(0, 10);
    return table[idx];
  }

  static double _sinDeg(double deg) => _cosDeg(deg - 90);

  // ---------------- 特殊字母的叠加笔画（em 相对坐标） ----------------

  static List<List<ui.Offset>> _overlayO() {
    final cx = LatinStrokes.advanceEm(0x6F) / 2;
    return [
      [ui.Offset(cx - 0.10, -0.06), ui.Offset(cx + 0.12, 0.60)]
    ];
  }

  static List<List<ui.Offset>> _overlayL() {
    final cx = LatinStrokes.advanceEm(0x6C) / 2;
    return [
      [ui.Offset(cx - 0.08, 0.10), ui.Offset(cx + 0.10, 0.42)]
    ];
  }

  static List<List<ui.Offset>> _overlayD() {
    final cx = LatinStrokes.advanceEm(0x64) / 2;
    return [
      [ui.Offset(cx - 0.06, 0.55), ui.Offset(cx + 0.14, 0.30)]
    ];
  }

  static List<List<ui.Offset>> _thornTail() {
    final cx = LatinStrokes.advanceEm(0x62) / 2;
    return [
      [ui.Offset(cx, 0), ui.Offset(cx - 0.06, -0.18)]
    ];
  }

  static List<List<ui.Offset>> _engTail() {
    final cx = LatinStrokes.advanceEm(0x6E) / 2;
    return [
      [ui.Offset(cx + 0.12, 0), ui.Offset(cx + 0.18, -0.18)]
    ];
  }

  static List<List<ui.Offset>> _dotlessI() => [
        [const ui.Offset(0.08, 0), const ui.Offset(0.08, 0.48)]
      ];

  static List<List<ui.Offset>> _eszett() => [
        // 长 s：上宽下收，不闭合。
        [
          const ui.Offset(0.22, 0.70),
          const ui.Offset(0.12, 0.60),
          const ui.Offset(0.11, 0.44),
          const ui.Offset(0.17, 0.34),
          const ui.Offset(0.25, 0.29),
          const ui.Offset(0.25, 0.17),
          const ui.Offset(0.17, 0.07),
          const ui.Offset(0.10, 0.02),
        ],
        // 右侧 3 形，不与左侧闭合。
        [
          const ui.Offset(0.24, 0.68),
          const ui.Offset(0.36, 0.62),
          const ui.Offset(0.34, 0.52),
          const ui.Offset(0.24, 0.46),
          const ui.Offset(0.34, 0.40),
          const ui.Offset(0.38, 0.28),
          const ui.Offset(0.32, 0.14),
          const ui.Offset(0.22, 0.04),
        ],
      ];

  static List<List<ui.Offset>> _enDash() => [
        [const ui.Offset(0.05, 0.35), const ui.Offset(0.55, 0.35)]
      ];

  static double _specialAdvance(_Special s) {
    switch (s) {
      case _Special.ae:
      case _Special.oe:
        return 0.9;
      case _Special.enDash:
        return 0.6;
      case _Special.eszett:
        return 0.5;
      case _Special.dotlessI:
        return 0.28;
      case _Special.overlayO:
        return LatinStrokes.advanceEm(0x6F);
      case _Special.overlayL:
        return LatinStrokes.advanceEm(0x6C);
      case _Special.overlayD:
        return LatinStrokes.advanceEm(0x64);
      case _Special.thorn:
        return LatinStrokes.advanceEm(0x62);
      case _Special.eng:
        return LatinStrokes.advanceEm(0x6E);
    }
  }
}

enum _Mark {
  acute,
  grave,
  circumflex,
  tilde,
  macron,
  breve,
  dotAbove,
  diaeresis,
  ring,
  doubleAcute,
  caron,
  cedilla,
  ogonek,
}

enum _Special {
  overlayO,
  overlayL,
  overlayD,
  thorn,
  eng,
  dotlessI,
  eszett,
  ae,
  oe,
  enDash,
}
