import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show immutable, debugPrint;
import 'package:flutter/painting.dart' show Color, HSLColor;

import '../ai/ai_storage.dart' as kv;
import '../engine/stroke.dart';
import 'chalk_theme.dart';

/// 粉笔盒预设的数量边界。
const int kChalkPresetMin = 1;
const int kChalkPresetMax = 12;

/// 粗细档位：1-100，步长 5（20 档），几何映射到 2~24 画布单位。
///
/// 步长 5 是必须的：连续 1-100 相邻两号只差 ~2.5%，肉眼看不出，
/// 名字就退化成「同名不同粗」。吸附到 5 之后每档差 ~14%，看得出、也叫得出。
const int kChalkGradeMin = 5;
const int kChalkGradeMax = 100;
const int kChalkGradeStep = 5;

/// 备注名长度上限（字符）。
const int kChalkNoteMax = 12;

/// 持久化键（原生 shared_preferences / web localStorage，见 ai_storage）。
const String kChalkPresetsKey = 'chalk.presets.v2';

/// 旧版键：读不到 v2 时从这里迁移一次（v1 存的是 size + 写死的名字）。
const String kChalkPresetsKeyV1 = 'chalk.presets.v1';

/// 档位 → 画布单位：几何映射（等比），1 号≈2.0，100 号=24.0。
double chalkSizeForGrade(int grade) {
  final g = grade.clamp(1, 100);
  return 2.0 * math.pow(12.0, (g - 1) / 99.0);
}

/// 画布单位 → 档位（吸附到 5 的倍数，夹在 5~100）。
int chalkGradeForSize(double size) {
  final s = size.clamp(2.0, 24.0);
  final raw = 1 + 99 * (math.log(s / 2.0) / math.log(12.0));
  final snapped = (raw / kChalkGradeStep).round() * kChalkGradeStep;
  return snapped.clamp(kChalkGradeMin, kChalkGradeMax);
}

/// 把任意输入规整成合法档位（非有限值夹到边界，避免 `.round()` 抛异常）。
int normalizeChalkGrade(num raw) {
  final v = raw.toDouble();
  if (v.isNaN) return kChalkGradeMin;
  if (v.isInfinite) return v.isNegative ? kChalkGradeMin : kChalkGradeMax;
  final snapped = (v / kChalkGradeStep).round() * kChalkGradeStep;
  return snapped.clamp(kChalkGradeMin, kChalkGradeMax);
}

/// 按字符（而非 code unit）截断，避免把 emoji / 组合字符劈成两半。
String _take(String s, int n) =>
    s.runes.take(n).map(String.fromCharCode).join();

/// 备注名规整：空 → null（用推导名），超长按字符截断。
String? normalizeChalkNote(String? raw) {
  if (raw == null) return null;
  final t = raw.trim();
  if (t.isEmpty) return null;
  return t.length > kChalkNoteMax ? _take(t, kChalkNoteMax) : t;
}

// ---------------- 颜色词（色系 + 深浅） ----------------

/// 把颜色规整成不透明粉笔色。
Color opaqueChalk(Color c) => Color(0xFF000000 | (c.toARGB32() & 0xFFFFFF));

/// HSV：色相 0~360、饱和度 0~1、明度 0~1。
({double hue, double saturation, double value}) _hsv(Color c) {
  final argb = opaqueChalk(c).toARGB32();
  final r = (argb >> 16 & 0xFF) / 255.0;
  final g = (argb >> 8 & 0xFF) / 255.0;
  final b = (argb & 0xFF) / 255.0;
  final max = math.max(r, math.max(g, b));
  final min = math.min(r, math.min(g, b));
  final delta = max - min;
  var hue = 0.0;
  if (delta != 0) {
    if (max == r) {
      hue = 60 * (((g - b) / delta) % 6);
    } else if (max == g) {
      hue = 60 * ((b - r) / delta + 2);
    } else {
      hue = 60 * ((r - g) / delta + 4);
    }
    if (hue < 0) hue += 360;
  }
  return (
    hue: hue,
    saturation: max == 0 ? 0.0 : delta / max,
    value: max,
  );
}

/// 色系词（不带深浅）：红 橙 黄 黄绿 绿 青 蓝 紫 品红 + 白/灰/黑 + 粉。
String chalkColorBase(Color c) {
  final hsv = _hsv(c);
  // 彩度 = S×V：粉笔的米白/浅灰彩度很低，按彩度而不是按 S 判无彩色
  if (hsv.saturation * hsv.value < 0.12) {
    return hsv.value >= 0.88 ? '白' : (hsv.value <= 0.28 ? '黑' : '灰');
  }
  final hue = hsv.hue;
  final base = hue >= 345 || hue < 15
      ? '红'
      : hue < 45
          ? '橙'
          : hue < 70
              ? '黄'
              : hue < 95
                  ? '黄绿'
                  : hue < 160
                      ? '绿'
                      : hue < 200
                          ? '青'
                          : hue < 255
                              ? '蓝'
                              : hue < 290
                                  ? '紫'
                                  : '品红';
  // 粉：红/品红族里高明度低饱和的那一档（预置粉色就落在这）
  if (base == '红' || base == '品红') {
    if (hsv.value >= 0.85 && hsv.saturation <= 0.35) return '粉';
  }
  return base;
}

/// 带深浅的色名：浅红 / 红 / 深红 / 暗红；无彩色与粉不再加修饰。
String chalkColorWord(Color c) {
  final base = chalkColorBase(c);
  if (base == '白' || base == '灰' || base == '黑' || base == '粉') return base;
  final v = _hsv(c).value;
  if (v >= 0.75) return '浅$base';
  if (v >= 0.50) return base;
  if (v >= 0.30) return '深$base';
  return '暗$base';
}

/// 推导名：色系 + 深浅 + 档位（例：浅紫65、深红100）。
String chalkName(Color color, int grade) => '${chalkColorWord(color)}$grade';

/// 粉笔盒短标签，两层消歧：
/// 1. 默认「色系单字 + 档位」；与另一支重名时补上深浅（「浅蓝40」/「深蓝40」）；
/// 2. 补了深浅仍相同（两支颜色不同但都叫「浅蓝40」）→ 追加序号（`浅蓝40·2`）。
List<String> chalkShortLabels(List<ChalkPreset> presets) {
  final base = <String>[
    for (final p in presets) p.note ?? '${chalkColorBase(p.color)}${p.grade}',
  ];
  final count = <String, int>{};
  for (final b in base) {
    count[b] = (count[b] ?? 0) + 1;
  }
  final first = <String>[
    for (var i = 0; i < presets.length; i++)
      if (presets[i].note == null && (count[base[i]] ?? 0) > 1)
        '${chalkColorWord(presets[i].color)}${presets[i].grade}'
      else
        base[i],
  ];
  final seen = <String, int>{};
  final out = <String>[];
  for (final l in first) {
    final n = (seen[l] ?? 0) + 1;
    seen[l] = n;
    out.add(n == 1 ? l : '$l·$n');
  }
  return out;
}

// ---------------- 预设模型 ----------------

/// 一支粉笔预设：颜色 × 粗细档位 × 笔刷（× 可选备注名）。
///
/// 名字**不存储**：默认按规则推导（见 [chalkName]），所以改颜色/改粗细后
/// 名字必然跟着变，不会出现「白 · 中」配着别的颜色这种事。
/// 用户自己起的名字存在 [note] 里，填了就优先显示。
@immutable
class ChalkPreset {
  final Color color;

  /// 粗细档位（5~100，步长 5）。
  final int grade;

  /// 用户备注名；null = 用推导名。
  final String? note;

  /// 这一支用的笔刷渲染器（旧数据缺省 = 经典粉笔）。
  final BrushKind brush;

  const ChalkPreset({
    required this.color,
    required this.grade,
    this.note,
    this.brush = BrushKind.chalk,
  });

  /// 画布单位下的笔宽（由档位推导）。
  double get size => chalkSizeForGrade(grade);

  /// 落笔风格（与画布上的 StrokeRenderer 同一口径）。
  StrokeStyle get style =>
      StrokeStyle(color: color, size: size, brush: brush);

  /// 工具坞 / 无障碍里的全名。
  String get name => note ?? chalkName(color, grade);

  /// 粉笔盒里粉笔下方的短标签：色系单字 + 档位（明暗靠粉笔本身表达）。
  String get shortLabel => note ?? '${chalkColorBase(color)}$grade';

  static String hex6(Color c) => (c.toARGB32() & 0xFFFFFF)
      .toRadixString(16)
      .toUpperCase()
      .padLeft(6, '0');

  ChalkPreset copyWith(
          {Color? color, int? grade, String? note, BrushKind? brush}) =>
      ChalkPreset(
        color: color ?? this.color,
        grade: grade ?? this.grade,
        note: note ?? this.note,
        brush: brush ?? this.brush,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'color': color.toARGB32(),
        'grade': grade,
        if (note != null) 'note': note,
        if (brush != BrushKind.chalk) 'brush': brush.id,
      };

  /// v2 解析：字段缺失/类型不对/档位非有限值 → null（调用方跳过这一条）。
  static ChalkPreset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final c = raw['color'];
    final g = raw['grade'];
    if (c is! int || g is! num || !g.toDouble().isFinite) return null;
    final n = raw['note'];
    return ChalkPreset(
      color: Color(0xFF000000 | (c & 0xFFFFFF)), // 粉笔不透明：丢掉 alpha
      grade: normalizeChalkGrade(g),
      note: normalizeChalkNote(n is String ? n : null),
      // 旧 v2 数据没有 brush 字段 → 经典粉笔；未知值同样兜底。
      brush: BrushKind.fromId(raw['brush']),
    );
  }
}

/// 预置 7 支：白 35/50/70 + 浅黄/粉/浅蓝/浅绿 40
/// （对应旧版 4.5 / 7.0 / 11.0 / 5.0 吸附后的档位，迁移前后默认粗细一致）。
const List<ChalkPreset> kDefaultChalkPresets = <ChalkPreset>[
  ChalkPreset(color: ChalkColors.cream, grade: 35),
  ChalkPreset(color: ChalkColors.cream, grade: 50),
  ChalkPreset(color: ChalkColors.cream, grade: 70),
  ChalkPreset(color: ChalkColors.yellow, grade: 40),
  ChalkPreset(color: ChalkColors.pink, grade: 40),
  ChalkPreset(color: ChalkColors.blue, grade: 40),
  ChalkPreset(color: ChalkColors.green, grade: 40),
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

// ---------------- 持久化（含 v1 迁移） ----------------

/// v1 的预置 7 支（颜色 × 粗细 × 名字）：只有**三者全中**才算自动名。
///
/// 不能只按名字判：v1 从不落盘 `#RRGGBB`（那只是显示兜底），存储里出现的
/// 6 位十六进制名一定是用户自己填的；默认色名「黄/粉/蓝/绿」同理可能被用户占用。
const List<(int color, double size, String name)> _kV1Defaults =
    <(int, double, String)>[
  (0xFFF6F1E4, 4.5, '白 · 细'),
  (0xFFF6F1E4, 7.0, '白 · 中'),
  (0xFFF6F1E4, 11.0, '白 · 粗'),
  (0xFFEBD65A, 5.0, '黄'),
  (0xFFF2AEC0, 5.0, '粉'),
  (0xFFA7C6E9, 5.0, '蓝'),
  (0xFFA5D6A8, 5.0, '绿'),
];

bool _isV1Default(int argb, double size, String name) {
  final t = name.trim();
  for (final d in _kV1Defaults) {
    if (d.$1 == argb && (d.$2 - size).abs() < 0.001 && d.$3 == t) return true;
  }
  return false;
}

ChalkPreset? _fromV1(Object? raw) {
  if (raw is! Map) return null;
  final c = raw['color'];
  final s = raw['size'];
  if (c is! int || s is! num) return null;
  final size = s.toDouble();
  if (!size.isFinite) return null;
  final argb = 0xFF000000 | (c & 0xFFFFFF);
  final n = raw['name'];
  // 预置 7 支的自动名丢弃（改用推导名）；其余一律当用户备注名保留。
  final isAuto = n is String && _isV1Default(argb, size, n);
  return ChalkPreset(
    color: Color(argb),
    grade: chalkGradeForSize(size),
    note: isAuto ? null : normalizeChalkNote(n is String ? n : null),
  );
}

List<ChalkPreset> _parse(
  String raw,
  ChalkPreset? Function(Object?) parse,
) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const <ChalkPreset>[];
    final out = <ChalkPreset>[];
    for (final item in decoded) {
      // 逐条兜底：一条坏数据只丢它自己，不能把整份预设带走。
      try {
        final p = parse(item);
        if (p != null) out.add(p);
      } catch (e) {
        debugPrint('[chalk] 跳过损坏的预设条目: $e');
      }
      if (out.length >= kChalkPresetMax) break;
    }
    return out;
  } catch (_) {
    return const <ChalkPreset>[];
  }
}

/// 读预设：v2 → v1 迁移 → 默认 7 支。
///
/// 坏 JSON / 非数组 / 空数组一律回退默认（宁可回到能用的状态，也不给空粉笔盒）。
List<ChalkPreset> loadChalkPresets() {
  final v2 = kv.read(kChalkPresetsKey);
  if (v2 != null && v2.isNotEmpty) {
    final parsed = _parse(v2, ChalkPreset.fromJson);
    if (parsed.length >= kChalkPresetMin) return parsed;
  }
  final v1 = kv.read(kChalkPresetsKeyV1);
  if (v1 != null && v1.isNotEmpty) {
    final migrated = _parse(v1, _fromV1);
    if (migrated.length >= kChalkPresetMin) {
      saveChalkPresets(migrated); // 迁移结果落盘，避免每次启动重算
      return migrated;
    }
  }
  return List<ChalkPreset>.of(kDefaultChalkPresets);
}

/// 写预设：空列表不落盘（否则重启后连默认粉笔都回不来）。
void saveChalkPresets(List<ChalkPreset> presets) {
  final list = presets.take(kChalkPresetMax).toList();
  if (list.length < kChalkPresetMin) return;
  kv.write(kChalkPresetsKey, jsonEncode([for (final p in list) p.toJson()]));
}

// ---------------- 外形推导（粉笔盒 / 工具坞共用） ----------------

const List<double> _kAngles = <double>[-4, 2, -2, 4, -3, 2, -3];

double _t(int grade) =>
    ((grade - kChalkGradeMin) / (kChalkGradeMax - kChalkGradeMin))
        .clamp(0.0, 1.0);

/// 粉笔在盒里的宽度（px）：按档位线性放大，5 号最细、100 号最粗。
double chalkStickWidth(ChalkPreset p) => 5 + 9 * _t(p.grade);

/// 粉笔在盒里的高度（px）：现实里粉笔长度大致一致，粗细档位只轻微影响长度。
double chalkStickHeight(ChalkPreset p) => 36 + 14 * _t(p.grade);

/// 粉笔的摆放倾角（度）：按下标轮换，避免排成一条直线。
double chalkStickAngle(int index) => _kAngles[index % _kAngles.length];

/// 工具坞小粉笔的宽度（px）。
double chalkMiniWidth(ChalkPreset p) => 2.8 + 5.4 * _t(p.grade);

/// 粗细说明（无障碍 / 编辑器用）。
String chalkSizeText(ChalkPreset p) =>
    '${p.grade} 档 · ${p.size.toStringAsFixed(1)} 画布单位';

// ---------------- 编辑器辅助 ----------------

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

/// 把预设夹到合法范围（数量 / 档位 / 备注 / 不透明）。
List<ChalkPreset> sanitizeChalkPresets(List<ChalkPreset> input) {
  final out = <ChalkPreset>[];
  for (final p in input) {
    if (out.length >= kChalkPresetMax) break;
    out.add(ChalkPreset(
      color: opaqueChalk(p.color),
      grade: normalizeChalkGrade(p.grade),
      note: normalizeChalkNote(p.note),
      brush: p.brush,
    ));
  }
  return out;
}
