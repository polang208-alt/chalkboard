import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/painting.dart' show Color, HSLColor;

import '../ai/ai_storage.dart' as kv;
import '../engine/stroke.dart';
import 'chalk_theme.dart';

/// 粉笔盒预设的数量与粗细边界。
const int kChalkPresetMin = 1;
const int kChalkPresetMax = 12;
const double kChalkSizeMin = 2.0;
const double kChalkSizeMax = 24.0;
const int kChalkNameMax = 12;

/// 持久化键（原生 shared_preferences / web localStorage，见 ai_storage）。
const String kChalkPresetsKey = 'chalk.presets.v1';

/// 按字符（而非 code unit）截断，避免把 emoji / 组合字符劈成两半。
String _take(String s, int n) =>
    s.runes.take(n).map(String.fromCharCode).join();

/// 一支粉笔预设：颜色 × 粗细（× 可选名称）。
///
/// [name] 为 null 时按颜色自动生成（`#A7C6E9`），不猜色名——猜错比不猜更糟。
/// 预置 7 支带中文名（白 · 细 / 黄 …），外观与迁移前完全一致。
@immutable
class ChalkPreset {
  final Color color;

  /// 画布单位下的笔宽。
  final double size;

  /// 显示名；null = 自动生成。
  final String? name;

  const ChalkPreset({required this.color, required this.size, this.name});

  /// 落笔风格（与画布上的 StrokeRenderer 同一口径）。
  StrokeStyle get style => StrokeStyle(color: color, size: size);

  /// 工具坞 / 无障碍里的全名。
  String get displayName => name ?? '#${hex6(color)}';

  /// 粉笔盒里粉笔下方的短标签（'白 · 中' → '中'）。
  String get shortLabel {
    final n = name;
    if (n == null) return hex6(color);
    final i = n.indexOf(' · ');
    return i >= 0 ? n.substring(i + 3) : n;
  }

  static String hex6(Color c) => (c.toARGB32() & 0xFFFFFF)
      .toRadixString(16)
      .toUpperCase()
      .padLeft(6, '0');

  ChalkPreset copyWith({
    Color? color,
    double? size,
    String? name,
    bool clearName = false,
  }) =>
      ChalkPreset(
        color: color ?? this.color,
        size: size ?? this.size,
        name: clearName ? null : (name ?? this.name),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'color': color.toARGB32(),
        'size': size,
        if (name != null) 'name': name,
      };

  /// 容错解析：字段缺失/类型不对 → null（调用方跳过这一条，不整体报错）。
  static ChalkPreset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final c = raw['color'];
    final s = raw['size'];
    if (c is! int || s is! num) return null;
    final n = raw['name'];
    return ChalkPreset(
      color: Color(0xFF000000 | (c & 0xFFFFFF)), // 粉笔不透明：丢掉 alpha
      size: s.toDouble().clamp(kChalkSizeMin, kChalkSizeMax),
      name: normalizeChalkName(n is String ? n : null),
    );
  }
}

/// 预置 7 支（与迁移前 `_chalkPresets` + `chalkMeta` 一一对应）。
const List<ChalkPreset> kDefaultChalkPresets = <ChalkPreset>[
  ChalkPreset(color: ChalkColors.cream, size: 4.5, name: '白 · 细'),
  ChalkPreset(color: ChalkColors.cream, size: 7.0, name: '白 · 中'),
  ChalkPreset(color: ChalkColors.cream, size: 11.0, name: '白 · 粗'),
  ChalkPreset(color: ChalkColors.yellow, size: 5.0, name: '黄'),
  ChalkPreset(color: ChalkColors.pink, size: 5.0, name: '粉'),
  ChalkPreset(color: ChalkColors.blue, size: 5.0, name: '蓝'),
  ChalkPreset(color: ChalkColors.green, size: 5.0, name: '绿'),
];

/// 编辑器里的精选粉笔色（12 个）：不求全，够用且都像粉笔。
const List<Color> kChalkSwatches = <Color>[
  ChalkColors.cream,
  ChalkColors.yellow,
  ChalkColors.pink,
  ChalkColors.blue,
  ChalkColors.green,
  Color(0xFFF2B880), // 橙
  Color(0xFFF08A84), // 红
  Color(0xFFC9B6E8), // 紫
  Color(0xFF9ED8D6), // 青
  Color(0xFFB9C2B8), // 灰
  Color(0xFF7FA8D8), // 深蓝
  Color(0xFF6FA97A), // 深绿
];

// ---------------- 持久化 ----------------

/// 读预设：没有/损坏/为空 → 回退默认 7 支（宁可回到能用的状态，也不给用户空粉笔盒）。
List<ChalkPreset> loadChalkPresets() {
  final raw = kv.read(kChalkPresetsKey);
  if (raw == null || raw.isEmpty) {
    return List<ChalkPreset>.of(kDefaultChalkPresets);
  }
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return List<ChalkPreset>.of(kDefaultChalkPresets);
    final out = <ChalkPreset>[];
    for (final item in decoded) {
      final p = ChalkPreset.fromJson(item);
      if (p != null) out.add(p);
      if (out.length >= kChalkPresetMax) break;
    }
    if (out.length < kChalkPresetMin) {
      return List<ChalkPreset>.of(kDefaultChalkPresets);
    }
    return out;
  } catch (_) {
    return List<ChalkPreset>.of(kDefaultChalkPresets);
  }
}

/// 写预设：空列表不落盘（否则重启后连默认粉笔都回不来）。
void saveChalkPresets(List<ChalkPreset> presets) {
  final list = presets.take(kChalkPresetMax).toList();
  if (list.length < kChalkPresetMin) return;
  kv.write(kChalkPresetsKey, jsonEncode([for (final p in list) p.toJson()]));
}

// ---------------- 外形推导（粉笔盒 / 工具坞共用） ----------------

/// 历史手调外形：预置 7 支沿用，保证迁移后粉笔盒与工具坞外观零变化。
/// (colorARGB, size, 盒内宽, 盒内高, 倾角, 工具坞小粉笔宽)
const List<(int, double, double, double, double, double)> _kDefaultStick =
    <(int, double, double, double, double, double)>[
  (0xFFF6F1E4, 4.5, 5, 23, -4, 3.2),
  (0xFFF6F1E4, 7.0, 9, 31, 2, 5.2),
  (0xFFF6F1E4, 11.0, 14, 39, -2, 8.2),
  (0xFFEBD65A, 5.0, 10, 30, 4, 5.8),
  (0xFFF2AEC0, 5.0, 10, 33, -3, 5.8),
  (0xFFA7C6E9, 5.0, 10, 31, 2, 5.8),
  (0xFFA5D6A8, 5.0, 10, 34, -3, 5.8),
];

const List<double> _kAngles = <double>[-4, 2, -2, 4, -3, 2, -3];

(int, double, double, double, double, double)? _defaultStick(ChalkPreset p) {
  final argb = p.color.toARGB32();
  for (final d in _kDefaultStick) {
    if (d.$1 == argb && (d.$2 - p.size).abs() < 0.001) return d;
  }
  return null;
}

/// 粉笔在盒里的宽度（px）：预置沿用历史值，其余按粗细线性推导。
double chalkStickWidth(ChalkPreset p) {
  final d = _defaultStick(p);
  if (d != null) return d.$3;
  return (p.size * 1.385 - 1.23).clamp(4.0, 24.0);
}

/// 粉笔在盒里的高度（px）。
double chalkStickHeight(ChalkPreset p) {
  final d = _defaultStick(p);
  if (d != null) return d.$4;
  return (p.size * 2.46 + 11.9).clamp(20.0, 52.0);
}

/// 粉笔的摆放倾角（度）：预置沿用历史值，其余按下标轮换，避免排成一条直线。
double chalkStickAngle(ChalkPreset p, int index) {
  final d = _defaultStick(p);
  if (d != null) return d.$5;
  return _kAngles[index % _kAngles.length];
}

/// 工具坞小粉笔的宽度（px）。
double chalkMiniWidth(ChalkPreset p) {
  final d = _defaultStick(p);
  if (d != null) return d.$6;
  return (p.size * 0.769 - 0.26).clamp(2.6, 12.0);
}

/// 无障碍/编辑页里的粗细说明。
String chalkSizeText(ChalkPreset p) =>
    '${p.size.toStringAsFixed(p.size % 1 == 0 ? 0 : 1)} 画布单位';

/// 粗细档位（细/中/粗）：只在没有显式名称时用于提示。
String chalkWidthWord(double size) =>
    size <= 5.5 ? '细' : (size <= 9.0 ? '中' : '粗');

/// 把颜色规整成不透明粉笔色。
Color opaqueChalk(Color c) =>
    Color(0xFF000000 | (c.toARGB32() & 0xFFFFFF));

/// HSL 三滑条的当前值。
({double hue, double saturation, double lightness}) chalkHsl(Color c) {
  final hsl = HSLColor.fromColor(opaqueChalk(c));
  return (hue: hsl.hue, saturation: hsl.saturation, lightness: hsl.lightness);
}

/// 由 HSL 还原成不透明粉笔色。
Color chalkFromHsl(double hue, double saturation, double lightness) =>
    opaqueChalk(HSLColor.fromAHSL(
      1.0,
      hue.clamp(0.0, 360.0),
      saturation.clamp(0.0, 1.0),
      lightness.clamp(0.0, 1.0),
    ).toColor());

/// 名称输入规整：空 → null（自动生成），超长按字符截断。
String? normalizeChalkName(String? raw) {
  if (raw == null) return null;
  final t = raw.trim();
  if (t.isEmpty) return null;
  return t.length > kChalkNameMax ? _take(t, kChalkNameMax) : t;
}

/// 距离最近的精选粉笔色下标（编辑器高亮用；纯展示，不改值）。
int nearestSwatchIndex(Color c) {
  final hsl = HSLColor.fromColor(opaqueChalk(c));
  var best = 0;
  var bestD = double.infinity;
  for (var i = 0; i < kChalkSwatches.length; i++) {
    final s = HSLColor.fromColor(kChalkSwatches[i]);
    var dh = (s.hue - hsl.hue).abs();
    if (dh > 180) dh = 360 - dh;
    final d = dh / 180 +
        (s.saturation - hsl.saturation).abs() +
        (s.lightness - hsl.lightness).abs();
    if (d < bestD) {
      bestD = d;
      best = i;
    }
  }
  return best;
}

/// 把预设夹到合法范围（数量/粗细/名称/不透明）。
List<ChalkPreset> sanitizeChalkPresets(List<ChalkPreset> input) {
  final out = <ChalkPreset>[];
  for (final p in input) {
    if (out.length >= kChalkPresetMax) break;
    out.add(ChalkPreset(
      color: opaqueChalk(p.color),
      size: p.size.clamp(kChalkSizeMin, kChalkSizeMax),
      name: normalizeChalkName(p.name),
    ));
  }
  return out;
}
