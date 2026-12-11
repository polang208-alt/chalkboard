import 'dart:math' as math;
import 'dart:ui' as ui;

/// AI 落笔可选的粉笔色板：色名 → 颜色。
///
/// 实际请求里用 [ChalkPalette.fromChalks] 从用户粉笔盒构建——AI 只能从用户自己的
/// 粉笔里选色，并且与黑板底色对比度不够的粉笔会被挡掉（写了也看不见）。
/// [builtin] 是内置 12 色，用作兜底。
class ChalkPalette {
  final Map<String, ui.Color> byName;

  const ChalkPalette(this.byName);

  /// 缺省色：既有的 AI 身份色（淡青）。模型没给颜色或给了色板外的值时用它。
  static const ui.Color fallback = ui.Color(0xFF9FD8E8);

  /// 内置 12 色（数值与 `lib/ui/chalk_presets.dart` 的 `kChalkSwatches` 一致；
  /// AI 层不依赖 UI，所以独立定义）。
  static const Map<String, ui.Color> defaults = <String, ui.Color>{
    '白': ui.Color(0xFFF6F1E4),
    '黄': ui.Color(0xFFEBD65A),
    '粉': ui.Color(0xFFF2AEC0),
    '蓝': ui.Color(0xFFA7C6E9),
    '绿': ui.Color(0xFFA5D6A8),
    '橙': ui.Color(0xFFF2B880),
    '红': ui.Color(0xFFF08A84),
    '紫': ui.Color(0xFFC9B6E8),
    '青': ui.Color(0xFF9ED8D6),
    '灰': ui.Color(0xFFB9C2B8),
    '深蓝': ui.Color(0xFF7FA8D8),
    '深绿': ui.Color(0xFF6FA97A),
  };

  static const ChalkPalette builtin = ChalkPalette(defaults);

  /// 黑板底色（深绿石板），对比度闸门用。
  static const ui.Color board = ui.Color(0xFF1B2620);

  /// 与底色的最低对比度（WCAG 大字号门槛 3:1）。
  static const double minContrast = 3.0;

  /// 提示词里列给模型的颜色名（顺序固定）。
  List<String> get names => List<String>.unmodifiable(byName.keys);

  /// 解析模型给的颜色：只认色名（前后空白忽略）；色板外 → null。
  ui.Color? parse(Object? raw) {
    if (raw is! String) return null;
    return byName[raw.trim()];
  }

  /// 颜色 → 色名（状态条展示用）；不在色板里 → null。
  String? nameOf(ui.Color c) {
    for (final e in byName.entries) {
      if (e.value.toARGB32() == c.toARGB32()) return e.key;
    }
    return null;
  }

  /// WCAG 相对亮度对比度（1 = 完全相同，越大越分明）。
  static double contrast(ui.Color a, ui.Color b) {
    final la = _luminance(a);
    final lb = _luminance(b);
    final hi = la > lb ? la : lb;
    final lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  static double _luminance(ui.Color c) {
    double ch(int v) {
      final s = v / 255.0;
      return s <= 0.03928 ? s / 12.92 : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
    }

    final argb = c.toARGB32();
    return 0.2126 * ch((argb >> 16) & 0xFF) +
        0.7152 * ch((argb >> 8) & 0xFF) +
        0.0722 * ch(argb & 0xFF);
  }

  /// 从用户粉笔盒构建：色名重复取第一支；与 [board] 的对比度低于
  /// [minContrast] 的丢掉（写了也看不见）；一支都不剩 → 回退 [builtin]。
  factory ChalkPalette.fromChalks(
    List<(String name, ui.Color color)> chalks, {
    ui.Color board = ChalkPalette.board,
    double minContrast = ChalkPalette.minContrast,
  }) {
    final out = <String, ui.Color>{};
    for (final (name, color) in chalks) {
      final n = name.trim();
      if (n.isEmpty || out.containsKey(n)) continue;
      if (contrast(color, board) < minContrast) continue;
      out[n] = color;
    }
    return out.isEmpty ? builtin : ChalkPalette(out);
  }
}
