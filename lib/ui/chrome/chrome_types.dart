// chrome 抽象层的公共类型：两套实现（cupertino_ui / veneer）共用，不依赖任何一方。
//
// 页面只 import `chrome.dart`（按平台条件导出），不直接碰 Cupertino* 或 Native* 组件。
import 'package:flutter/widgets.dart'
    show Brightness, BuildContext, Color, IconData, InheritedWidget, Key, VoidCallback;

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

/// `showChromeSheet` 在 veneer 路径上给面板内容套的标记。
///
/// veneer 的面板自带表面（圆角、抓手、材质）并把内容铺满当前档位的高度；
/// 面板据此不画自己的圆角容器与抓手。cupertino 路径不套这个标记，
/// 面板保持原来的容器（底色 + 圆角顶 + 抓手）。
class ChromeSheetScope extends InheritedWidget {
  const ChromeSheetScope({super.key, required super.child});

  /// [context] 是否在 veneer 的面板里。
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChromeSheetScope>() != null;

  @override
  bool updateShouldNotify(ChromeSheetScope oldWidget) => false;
}

/// 浮层表面的实际明暗：玻璃/卡片是什么底色，子组件据此选前景色。
///
/// 不能只看 app 外观：画布上的工具坞 / 粉笔盒固定为深色工具面
/// （[ChromeGlass] 用 `surfaceTone: Brightness.dark` 显式指定），
/// 普通页面的玻璃面板才跟随 app 深浅。默认深色。
class ChromeSurfaceTone extends InheritedWidget {
  const ChromeSurfaceTone({
    super.key,
    required this.brightness,
    required super.child,
  });

  final Brightness brightness;

  static Brightness of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChromeSurfaceTone>()?.brightness ??
      Brightness.dark;

  @override
  bool updateShouldNotify(ChromeSurfaceTone oldWidget) =>
      brightness != oldWidget.brightness;
}

enum ChromeAlertActionStyle { normal, cancel, destructive }

/// 原生面板发回主 app 的请求处理：按 [name] 分发，返回值回到面板。
typedef ChromeSheetRequestHandler = Future<Object?> Function(
    String name, Object? arguments);

class ChromeAlertAction {
  const ChromeAlertAction({
    required this.title,
    this.style = ChromeAlertActionStyle.normal,
  });

  final String title;
  final ChromeAlertActionStyle style;
}
