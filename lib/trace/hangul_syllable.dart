import 'dart:ui' as ui;

import 'hangul_data.dart';

/// Hangul 音节 → 中心线笔画（1024 em 盒，y 向上）。
///
/// 移植自 hangul-writer（MIT）的 Jamo medians + 音节布局：
/// 初声、中声、终声按元音形状放进不同区域，笔画顺序为初声→中声→终声。
/// 支持全部 11172 个预组合音节（가–힣）。
class HangulSyllable {
  HangulSyllable._();

  static const int _start = 0xAC00;
  static const int _count = 11172;
  static const int _vowelCount = 21;
  static const int _finalCount = 28;

  static const List<String> _initials = [
    'ㄱ', 'ㄲ', 'ㄴ', 'ㄷ', 'ㄸ', 'ㄹ', 'ㅁ', 'ㅂ', 'ㅃ', 'ㅅ', 'ㅆ', 'ㅇ',
    'ㅈ', 'ㅉ', 'ㅊ', 'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ',
  ];

  static const List<String> _vowels = [
    'ㅏ', 'ㅐ', 'ㅑ', 'ㅒ', 'ㅓ', 'ㅔ', 'ㅕ', 'ㅖ', 'ㅗ', 'ㅘ', 'ㅙ', 'ㅚ',
    'ㅛ', 'ㅜ', 'ㅝ', 'ㅞ', 'ㅟ', 'ㅠ', 'ㅡ', 'ㅢ', 'ㅣ',
  ];

  static const List<String> _finals = [
    '', 'ㄱ', 'ㄲ', 'ㄳ', 'ㄴ', 'ㄵ', 'ㄶ', 'ㄷ', 'ㄹ', 'ㄺ', 'ㄻ', 'ㄼ',
    'ㄽ', 'ㄾ', 'ㄿ', 'ㅀ', 'ㅁ', 'ㅂ', 'ㅄ', 'ㅅ', 'ㅆ', 'ㅇ', 'ㅈ', 'ㅊ',
    'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ',
  ];

  static const Map<String, String> _vowelShapes = {
    'ㅏ': 'vertical', 'ㅑ': 'vertical', 'ㅓ': 'vertical', 'ㅕ': 'vertical',
    'ㅣ': 'vertical',
    'ㅐ': 'verticalWide', 'ㅒ': 'verticalWide', 'ㅔ': 'verticalWide',
    'ㅖ': 'verticalWide',
    'ㅗ': 'horizontal', 'ㅛ': 'horizontal', 'ㅜ': 'horizontal',
    'ㅠ': 'horizontal', 'ㅡ': 'horizontal',
    'ㅘ': 'mixed', 'ㅚ': 'mixed', 'ㅝ': 'mixed', 'ㅟ': 'mixed', 'ㅢ': 'mixed',
    'ㅙ': 'mixedWide', 'ㅞ': 'mixedWide',
  };

  static const Map<String, List<String>> _mixedParts = {
    'ㅘ': ['ㅗ', 'ㅏ'],
    'ㅙ': ['ㅗ', 'ㅐ'],
    'ㅚ': ['ㅗ', 'ㅣ'],
    'ㅝ': ['ㅜ', 'ㅓ'],
    'ㅞ': ['ㅜ', 'ㅔ'],
    'ㅟ': ['ㅜ', 'ㅣ'],
    'ㅢ': ['ㅡ', 'ㅣ'],
  };

  static const String _wideFinals = 'ㄲㄳㄵㄶㄺㄻㄼㄽㄾㄿㅀㅄㅆ';
  static const String _roundJamo = 'ㅇㅎ';

  static const double _maxDistortion = 1.5;
  static const double _finalMaxDistortion = 2.5;

  static const _Rect _finalArea = _Rect(170, 854, -70, 170);
  static const _Rect _wideFinalArea = _Rect(110, 914, -70, 170);

  static const Map<String, _Layout> _layouts = {
    'vertical': _Layout(
      open: _LayoutSpec(
        initial: _Rect(90, 470, 120, 780),
        vowels: [_Rect(590, 900, -60, 840)],
      ),
      closed: _LayoutSpec(
        initial: _Rect(90, 470, 360, 800),
        vowels: [_Rect(590, 900, 290, 840)],
      ),
    ),
    'verticalWide': _Layout(
      open: _LayoutSpec(
        initial: _Rect(90, 420, 120, 780),
        vowels: [_Rect(540, 920, -60, 840)],
      ),
      closed: _LayoutSpec(
        initial: _Rect(90, 420, 360, 800),
        vowels: [_Rect(540, 920, 290, 840)],
      ),
    ),
    'horizontal': _Layout(
      open: _LayoutSpec(
        initial: _Rect(170, 854, 450, 830),
        vowels: [_Rect(90, 934, -50, 330)],
      ),
      closed: _LayoutSpec(
        initial: _Rect(190, 834, 580, 830),
        vowels: [_Rect(90, 934, 290, 460)],
      ),
    ),
    'mixed': _Layout(
      open: _LayoutSpec(
        initial: _Rect(110, 560, 480, 830),
        vowels: [_Rect(90, 620, -40, 360), _Rect(740, 900, -60, 840)],
      ),
      closed: _LayoutSpec(
        initial: _Rect(110, 560, 620, 830),
        vowels: [_Rect(90, 620, 290, 500), _Rect(740, 900, 290, 840)],
      ),
    ),
    'mixedWide': _Layout(
      open: _LayoutSpec(
        initial: _Rect(100, 470, 480, 830),
        vowels: [_Rect(80, 540, -40, 360), _Rect(640, 930, -60, 840)],
      ),
      closed: _LayoutSpec(
        initial: _Rect(100, 470, 620, 830),
        vowels: [_Rect(80, 540, 290, 500), _Rect(640, 930, 290, 840)],
      ),
    ),
  };

  static bool isSyllable(int cp) => cp >= _start && cp < _start + _count;

  /// 返回按初声→中声→终声排序的笔画（em 坐标，y 向上）。
  static List<List<ui.Offset>>? medians(int cp) {
    if (!isSyllable(cp)) return null;
    final idx = cp - _start;
    final initial = _initials[idx ~/ (_vowelCount * _finalCount)];
    final vowel = _vowels[(idx ~/ _finalCount) % _vowelCount];
    final finalJamo = _finals[idx % _finalCount];

    final shape = _vowelShapes[vowel] ?? 'vertical';
    final layout = _layouts[shape]!;
    final spec = finalJamo.isEmpty ? layout.open : layout.closed;

    final out = <List<ui.Offset>>[];
    void place(String jamo, _Rect area, [double distortion = _maxDistortion]) {
      final raw = hangulJamo[jamo];
      if (raw == null) return;
      final fitted = _fit(raw, area, distortion);
      out.addAll(fitted);
    }

    place(initial, spec.initial);
    final parts = _mixedParts[vowel] ?? [vowel];
    for (var i = 0; i < parts.length && i < spec.vowels.length; i++) {
      place(parts[i], spec.vowels[i]);
    }
    if (finalJamo.isNotEmpty) {
      final area = _wideFinals.contains(finalJamo) ? _wideFinalArea : _finalArea;
      final distortion = _roundJamo.contains(finalJamo)
          ? _maxDistortion
          : _finalMaxDistortion;
      place(finalJamo, area, distortion);
    }
    return out;
  }

  static List<List<ui.Offset>> _fit(
    List<List<List<double>>> medians,
    _Rect rect,
    double maxDistortion,
  ) {
    var minX = double.infinity, maxX = -double.infinity;
    var minY = double.infinity, maxY = -double.infinity;
    for (final stroke in medians) {
      for (final p in stroke) {
        if (p[0] < minX) minX = p[0];
        if (p[0] > maxX) maxX = p[0];
        if (p[1] < minY) minY = p[1];
        if (p[1] > maxY) maxY = p[1];
      }
    }
    final w = maxX - minX;
    final h = maxY - minY;
    final rw = rect.right - rect.left;
    final rh = rect.top - rect.bottom;
    var sx = w > 0 ? rw / w : double.nan;
    var sy = h > 0 ? rh / h : double.nan;
    if (sx.isNaN) sx = sy.isNaN ? 1.0 : sy;
    if (sy.isNaN) sy = sx;
    sx = sx < sy * maxDistortion ? sx : sy * maxDistortion;
    sy = sy < sx * maxDistortion ? sy : sx * maxDistortion;
    final ox = rect.left + (rw - w * sx) / 2;
    final oy = rect.bottom + (rh - h * sy) / 2;
    return [
      for (final stroke in medians)
        [
          for (final p in stroke)
            ui.Offset(ox + (p[0] - minX) * sx, oy + (p[1] - minY) * sy),
        ],
    ];
  }
}

class _Rect {
  final double left, right, bottom, top;
  const _Rect(this.left, this.right, this.bottom, this.top);
}

class _LayoutSpec {
  final _Rect initial;
  final List<_Rect> vowels;
  const _LayoutSpec({required this.initial, required this.vowels});
}

class _Layout {
  final _LayoutSpec open;
  final _LayoutSpec closed;
  const _Layout({required this.open, required this.closed});
}
