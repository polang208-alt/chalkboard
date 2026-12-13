import 'dart:ui' show Brightness;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoThemeData;
import 'package:flutter/material.dart' show Color;

/// 「工作室器物感」的单一色板。
///
/// 只允许界面代码从这里取色：粉笔颜色同时承担笔迹与工具语义，
/// 散落的魔法色值会让同一支粉笔在槽里和画布上不是同一种颜色。
class ChalkColors {
  ChalkColors._();

  /// 黑板画布（绘画底）。
  static const board = Color(0xFF1B2620);

  /// 项目柜背景（比画布略亮，缩略图仍是黑板）。
  static const cabinet = Color(0xFF26382F);

  /// 粉笔槽的哑光暖炭表面。
  static const shelf = Color(0xFF344238);
  static const shelfTop = Color(0xFF3B4A3E);
  static const shelfEdge = Color(0x24F6F1E4);
  static const shelfGroove = Color(0x59101C13);

  /// 奶油白：主文字、白粉笔。
  static const cream = Color(0xFFF6F1E4);

  /// 次级文字（对画布 7.8:1，对柜面 6.3:1）。
  static const secondary = Color(0xFFADBCAF);
  static const muted = Color(0xFF8B9C8A);

  /// 粉笔色。
  static const yellow = Color(0xFFEBD65A);
  static const pink = Color(0xFFF2AEC0);
  static const blue = Color(0xFFA7C6E9);
  static const green = Color(0xFFA5D6A8);

  /// AI 身份色（只用于 AI，不做装饰光晕）。
  static const cyan = Color(0xFF9FD8E8);
  static const cyanInk = Color(0xFF263D3D);

  /// 破坏性动作（只出现在确认层/菜单，不占常驻工具位）。
  static const danger = Color(0xFFFF8D86);

  /// 抬升表面（sheet / 项目卡）。
  static const sheet = Color(0xFF304236);
  static const raised = Color(0xFF26362B);
}

/// 界面主题（粉笔调色板）。
///
/// 浅色色板还没做：两种亮度都返回现有的深色配色，亮度字段也固定深色——
/// 它决定状态栏与 Cupertino 默认文字色，浅色色板补上后再按 [brightness] 取。
CupertinoThemeData chalkTheme(Brightness brightness) => const CupertinoThemeData(
      brightness: Brightness.dark,
      // 粉笔黄：按钮 / 开关 / 滑条等交互强调色
      primaryColor: Color(0xFFEBD65A),
      // 黑板绿黑（与画布同色）
      scaffoldBackgroundColor: Color(0xFF1B2620),
      // 导航栏半透明深绿
      barBackgroundColor: Color(0xF01B2620),
    );
