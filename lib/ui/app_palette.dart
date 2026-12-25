import 'dart:ui' show Brightness, Color;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoThemeData;
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/widgets.dart' show BuildContext, InheritedWidget;

/// 强调色候选：设置页里切换，页面与面板的交互色（按钮、开关、滑条、选中态）跟着变。
enum AccentChoice { yellow, blue, green, orange }

extension AccentChoiceLabel on AccentChoice {
  String get label => switch (this) {
        AccentChoice.yellow => '粉笔黄',
        AccentChoice.blue => '系统蓝',
        AccentChoice.green => '墨绿',
        AccentChoice.orange => '橙',
      };
}

/// 浅色 / 深色下各强调色的取值：
/// - [light]/[dark]：作文字、图标、光标、导航栏 tint（在页面/卡片底上 ≥4.5:1）
/// - [fillLight]/[fillDark]：作填充底（与 [onLight]/[onDark] 的对比 ≥4.5:1）
/// - [onLight]/[onDark]：压在填充底上的文字 / 图标
({Color light, Color dark, Color fillLight, Color fillDark, Color onLight, Color onDark})
    accentColors(AccentChoice choice) => switch (choice) {
          AccentChoice.yellow => (
              light: const Color(0xFF8A5A00),
              dark: const Color(0xFFEBD65A),
              fillLight: const Color(0xFFB07A00),
              fillDark: const Color(0xFFEBD65A),
              onLight: const Color(0xFF1C1C1E),
              onDark: const Color(0xFF1C1C1E),
            ),
          AccentChoice.blue => (
              light: const Color(0xFF0062CC),
              dark: const Color(0xFF0A84FF),
              fillLight: const Color(0xFF0062CC),
              fillDark: const Color(0xFF0071E3),
              onLight: const Color(0xFFFFFFFF),
              onDark: const Color(0xFFFFFFFF),
            ),
          AccentChoice.green => (
              light: const Color(0xFF167331),
              dark: const Color(0xFF30D158),
              fillLight: const Color(0xFF167331),
              fillDark: const Color(0xFF30D158),
              onLight: const Color(0xFFFFFFFF),
              onDark: const Color(0xFF1C1C1E),
            ),
          AccentChoice.orange => (
              light: const Color(0xFFA64B00),
              dark: const Color(0xFFFF9F0A),
              fillLight: const Color(0xFFA64B00),
              fillDark: const Color(0xFFFF9F0A),
              onLight: const Color(0xFFFFFFFF),
              onDark: const Color(0xFF1C1C1E),
            ),
        };

/// 页面与面板统一使用的语义色板。
///
/// 画布页（板面、粉笔槽、工具坞）不读它，继续用 `ChalkColors` 的黑板色；
/// 这里的角色只描述「界面」：分组列表、卡片、文字层级、控件、输入框。
/// 取值跟随 iOS 系统色（中性灰阶），与黑板色无关。
@immutable
class AppPalette {
  const AppPalette({
    required this.brightness,
    required this.page,
    required this.card,
    required this.cardPressed,
    required this.separator,
    required this.label,
    required this.secondaryLabel,
    required this.tertiaryLabel,
    required this.accent,
    required this.accentFill,
    required this.onAccent,
    required this.danger,
    required this.ai,
    required this.field,
    required this.fieldBorder,
    required this.track,
    required this.thumb,
    required this.chip,
    required this.chipBorder,
    required this.iconButton,
    required this.icon,
    required this.overlay,
  });

  final Brightness brightness;

  /// 分组列表的页面底色。
  final Color page;

  /// 卡片 / 列表行。
  final Color card;

  /// 列表行按下。
  final Color cardPressed;
  final Color separator;

  /// 主文字。
  final Color label;

  /// 次级文字（副标题、说明）。
  final Color secondaryLabel;

  /// 三级文字（分组小标题、脚注）。
  final Color tertiaryLabel;

  /// 强调色文字 / 图标 / 光标 / tint（在页面与卡片上 ≥4.5:1）。
  final Color accent;

  /// 强调色填充（带字的按钮、选中块、开关与滑条）。
  final Color accentFill;

  /// 压在 [accentFill] 上的文字 / 图标（≥4.5:1）。
  final Color onAccent;
  final Color danger;

  /// AI 相关文字（只用于 AI，不做装饰）。
  final Color ai;

  /// 输入框。
  final Color field;
  final Color fieldBorder;

  /// 分段控件的槽与选中块。
  final Color track;
  final Color thumb;

  /// 小标签。
  final Color chip;
  final Color chipBorder;

  /// 圆形图标按钮。
  final Color iconButton;
  final Color icon;

  /// 弹窗遮罩。
  final Color overlay;

  /// Flutter 回落面板的表面（半透明，让背后的模糊透出来）。
  Color get sheet => page.withValues(alpha: 0.74);

  /// 强调色的淡底（选中项的底色）。
  Color get accentWash => accentFill.withValues(alpha: 0.12);

  static AppPalette of(Brightness brightness, AccentChoice accent) =>
      brightness == Brightness.light ? _light(accent) : _dark(accent);

  static AppPalette _light(AccentChoice choice) {
    final a = accentColors(choice);
    return AppPalette(
      brightness: Brightness.light,
      page: const Color(0xFFF2F2F7),
      card: const Color(0xFFFFFFFF),
      cardPressed: const Color(0xFFE5E5EA),
      separator: const Color(0xFFC6C6C8),
      label: const Color(0xFF1C1C1E),
      secondaryLabel: const Color(0xFF6C6C70),
      tertiaryLabel: const Color(0xFF6E6E73),
      accent: a.light,
      accentFill: a.fillLight,
      onAccent: a.onLight,
      danger: const Color(0xFFC42B1B),
      ai: const Color(0xFF0E7490),
      field: const Color(0xFFF2F2F7),
      fieldBorder: const Color(0xFFD1D1D6),
      track: const Color(0xFFEFEFF0),
      thumb: const Color(0xFFFFFFFF),
      chip: const Color(0xFFEFEFF0),
      chipBorder: const Color(0xFFD1D1D6),
      iconButton: const Color(0xFFEFEFF0),
      icon: const Color(0xFF636366),
      overlay: const Color(0x66000000),
    );
  }

  static AppPalette _dark(AccentChoice choice) {
    final a = accentColors(choice);
    return AppPalette(
      brightness: Brightness.dark,
      page: const Color(0xFF000000),
      card: const Color(0xFF1C1C1E),
      cardPressed: const Color(0xFF2C2C2E),
      separator: const Color(0xFF38383A),
      label: const Color(0xFFF5F5F7),
      secondaryLabel: const Color(0xFFAEAEB2),
      tertiaryLabel: const Color(0xFF8E8E93),
      accent: a.dark,
      accentFill: a.fillDark,
      onAccent: a.onDark,
      danger: const Color(0xFFFF453A),
      ai: const Color(0xFF9FD8E8),
      field: const Color(0xFF2C2C2E),
      fieldBorder: const Color(0xFF3A3A3C),
      track: const Color(0xFF2C2C2E),
      thumb: const Color(0xFF636366),
      chip: const Color(0xFF2C2C2E),
      chipBorder: const Color(0xFF3A3A3C),
      iconButton: const Color(0xFF2C2C2E),
      icon: const Color(0xFFAEAEB2),
      overlay: const Color(0x99000000),
    );
  }
}

/// 把当前色板交给整棵页面树：外观或强调色变了，依赖它的页面跟着重建。
class AppPaletteScope extends InheritedWidget {
  const AppPaletteScope({
    super.key,
    required this.palette,
    required super.child,
  });

  final AppPalette palette;

  /// 当前色板。测试里没有挂 scope 时退回深色 + 粉笔黄。
  static AppPalette of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppPaletteScope>()?.palette ??
      AppPalette.of(Brightness.dark, AccentChoice.yellow);

  @override
  bool updateShouldNotify(AppPaletteScope oldWidget) =>
      palette != oldWidget.palette;
}

/// 页面与面板的 Cupertino 主题。
CupertinoThemeData appTheme(AppPalette p) => CupertinoThemeData(
      brightness: p.brightness,
      primaryColor: p.accent,
      scaffoldBackgroundColor: p.page,
      barBackgroundColor: p.page.withValues(alpha: 0.94),
    );
