// chrome 抽象层的公共类型：两套实现（cupertino_ui / veneer）共用，不依赖任何一方。
//
// 页面只 import `chrome.dart`（按平台条件导出），不直接碰 Cupertino* 或 Native* 组件。
import 'package:flutter/widgets.dart' show Color, IconData, Key, VoidCallback;

/// 运行时用哪套 chrome 实现。
enum ChromeBackend { cupertino, veneer }

/// 测试 / 调试用的开关。
abstract final class ChromeDebug {
  /// 强制后端；null = 按平台自动选（iOS / Android → veneer，其余 → cupertino）。
  static ChromeBackend? backendOverride;
}

/// 导航栏上的一个动作（图标按钮）。
///
/// [key] 只在 cupertino 后端生效（veneer 的导航栏按钮由 UIKit 绘制，没有 Flutter key）；
/// [menu] 非空时点击打开菜单而不是调用 [onPressed]。
class ChromeBarAction {
  const ChromeBarAction({
    required this.icon,
    required this.label,
    this.onPressed,
    this.menu,
    this.menuTitle,
    this.key,
    this.tint,
  });

  final IconData icon;

  /// 读屏标签；有文字按钮时也是标题。
  final String label;
  final VoidCallback? onPressed;
  final List<ChromeMenuItem>? menu;

  /// 菜单标题：只在 cupertino 后端生效（veneer 的导航栏菜单没有标题位）。
  final String? menuTitle;
  final Key? key;

  /// 强调色：veneer 上是 tinted glass，cupertino 上是图标颜色。
  final Color? tint;
}

/// 菜单项。`ChromeMenuItem.divider()` 是分组线。
class ChromeMenuItem {
  const ChromeMenuItem({
    required this.title,
    this.icon,
    this.onSelected,
    this.destructive = false,
  }) : isDivider = false;

  const ChromeMenuItem.divider()
      : title = '',
        icon = null,
        onSelected = null,
        destructive = false,
        isDivider = true;

  final String title;
  final IconData? icon;
  final VoidCallback? onSelected;
  final bool destructive;
  final bool isDivider;
}

enum ChromeAlertActionStyle { normal, cancel, destructive }

class ChromeAlertAction {
  const ChromeAlertAction({
    required this.title,
    this.style = ChromeAlertActionStyle.normal,
  });

  final String title;
  final ChromeAlertActionStyle style;
}
