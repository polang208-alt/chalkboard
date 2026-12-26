// chrome 抽象层的 veneer 实现（只在有 dart:io 的平台编译；web 不能引用 veneer）。
//
// iOS / Android 用 veneer：iOS 26+ 是真 UIKit（Liquid Glass、UINavigationBar、
// UIMenu、UIAlertController），Android 与 iOS 15–25 是同布局的 Flutter 复刻。
// 桌面端也会编译到这份文件，但运行时退回 cupertino 实现。
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart'
    show Material, MaterialType, Theme, ThemeData;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/widgets.dart';
import 'package:veneer/veneer.dart';

import '../app_palette.dart';
import '../chalk_theme.dart';
import '../toast.dart';
import 'chrome_cupertino.dart' as cup;
import 'chrome_types.dart';

bool get chromeUsesVeneer {
  final override = ChromeDebug.backendOverride;
  if (override != null) return override == ChromeBackend.veneer;
  return Platform.isIOS || Platform.isAndroid;
}

ChromeBackend get chromeBackend =>
    chromeUsesVeneer ? ChromeBackend.veneer : ChromeBackend.cupertino;

/// 让原生 chrome 给 Flutter 的对话框与面板让位。
List<NavigatorObserver> chromeNavigatorObservers() =>
    chromeUsesVeneer ? [VeneerNavigatorObserver()] : const [];

/// 需要额外挂到 `CupertinoApp.localizationsDelegates` 上的委托。
///
/// veneer 复刻里的 `CupertinoAlertDialog` 等来自 SDK 的 `flutter/cupertino.dart`，
/// 要 SDK 那份 `CupertinoLocalizations`——和 cupertino_ui 的不是同一个类型，
/// 应用自己的委托里没有它。
List<LocalizationsDelegate<dynamic>> chromeExtraLocalizationsDelegates() =>
    const [GlobalCupertinoLocalizations.delegate];

/// 复刻（Android / iOS 15–25）用的配色，跟随统一色板；原生层用系统材质，不读这个。
VeneerFallbackStyle _fallbackStyle(AppPalette p) =>
    (p.brightness == Brightness.dark
            ? VeneerFallbackStyle.iosDark
            : VeneerFallbackStyle.iosLight)
        .copyWith(
      surface: p.card,
      innerSurface: p.cardPressed,
      selection: p.accentWash,
      border: p.separator,
      label: p.label,
      secondaryLabel: p.secondaryLabel,
      accent: p.accent,
      badge: p.danger,
    );

/// 应用根包装：veneer 后端提供复刻的主题与 Material 祖先
/// （复刻的搜索框等是 Material 组件，CupertinoApp 里没有）。
class ChromeRoot extends StatelessWidget {
  const ChromeRoot({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!chromeUsesVeneer) return child;
    final p = AppPaletteScope.of(context);
    return Theme(
      data: ThemeData(brightness: p.brightness)
          .copyWith(extensions: [_fallbackStyle(p)]),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

List<NativeMenuItem>? _nativeMenu(List<ChromeMenuItem>? items) => items == null
    ? null
    : [
        for (final i in items)
          if (i.isDivider)
            const NativeMenuItem.divider()
          else
            NativeMenuItem(
              title: i.title,
              icon: i.icon == null ? null : NativeIcon.icon(i.icon!),
              onSelected: i.onSelected,
              destructive: i.destructive,
            ),
      ];

/// 带导航栏的页面。veneer 后端是真 `UINavigationBar`（玻璃圆钮 + 标题），
/// 内容从半透明导航栏下方穿过。
class ChromePage extends StatelessWidget {
  const ChromePage({
    super.key,
    required this.title,
    this.subtitle,
    this.onTitleTap,
    this.titleKey,
    this.backLabel,
    this.onBack,
    this.backKey,
    this.leading,
    this.actions = const [],
    this.backgroundColor,
    this.barPalette,
    this.barBackgroundColor,
    this.resizeToAvoidBottomInset = true,
    required this.child,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onTitleTap;
  final Key? titleKey;
  final String? backLabel;
  final VoidCallback? onBack;
  final Key? backKey;

  /// 导航栏左侧的动作（与返回按钮互斥：给了它就不画返回按钮）。
  final ChromeBarAction? leading;
  final List<ChromeBarAction> actions;
  final Color? backgroundColor;

  /// 顶栏单独使用的色板（画布页固定深色或独立设置时传入）；null = 跟随页面色板。
  final AppPalette? barPalette;

  /// 顶栏底色；null = 跟随 [barPalette] 的页面底色。
  final Color? barBackgroundColor;
  final bool resizeToAvoidBottomInset;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!chromeUsesVeneer) {
      return cup.ChromePage(
        title: title,
        subtitle: subtitle,
        onTitleTap: onTitleTap,
        titleKey: titleKey,
        backLabel: backLabel,
        onBack: onBack,
        backKey: backKey,
        leading: leading,
        actions: actions,
        backgroundColor: backgroundColor,
        barPalette: barPalette,
        barBackgroundColor: barBackgroundColor,
        resizeToAvoidBottomInset: resizeToAvoidBottomInset,
        child: child,
      );
    }
    final pagePalette = AppPaletteScope.of(context);
    final bar = barPalette;
    final barBg = barBackgroundColor ?? bar?.page;
    final insideTheme = Theme.of(context);
    if (bar != null) {
      // 顶层 Theme 只给导航栏（系统玻璃/复刻 AppBar）用，内容恢复原来的主题，
      // 避免画布里的玻璃坞台跟着顶栏配色走。
      final barTheme =
          ThemeData(brightness: bar.brightness, scaffoldBackgroundColor: barBg)
              .copyWith(extensions: [_fallbackStyle(bar)]);
      return ColoredBox(
        color: backgroundColor ?? pagePalette.page,
        child: Theme(
          data: barTheme,
          child: _bar(
            bar: bar,
            barForeground: bar.label,
            barSubtitle: bar.secondaryLabel,
            child: Theme(data: insideTheme, child: child),
          ),
        ),
      );
    }
    return ColoredBox(
      color: backgroundColor ?? pagePalette.page,
      child: _bar(
        bar: null,
        barForeground: null,
        barSubtitle: null,
        child: child,
      ),
    );
  }

  Widget _bar({
    required AppPalette? bar,
    required Color? barForeground,
    required Color? barSubtitle,
    required Widget child,
  }) {
    return NativeNavigationBar(
      tintColor: bar?.label,
      leading: leading != null
          ? NativeBarButton(
              icon: NativeIcon.icon(leading!.icon),
              title: leading!.label,
              onPressed: leading!.onPressed,
            )
          : backLabel == null
              ? null
              : NativeBarButton(
                  icon: const NativeIcon.symbol('chevron.left',
                      fallback: CupertinoIcons.chevron_back),
                  title: backLabel,
                  onPressed: onBack,
                ),
      // 可点的标题必须是 capsule：复刻里的普通标题不接收触摸。
      title: NativeBarTitle(
        title: title,
        subtitle: subtitle,
        capsule: onTitleTap != null,
        accessory: onTitleTap == null
            ? null
            : const NativeIcon.symbol('chevron.down',
                fallback: CupertinoIcons.chevron_down),
        onPressed: onTitleTap,
        style: bar == null
            ? null
            : TextStyle(
                color: barForeground,
                fontSize: onTitleTap != null ? 16 : 17,
                fontWeight:
                    onTitleTap != null ? FontWeight.w700 : FontWeight.w600,
              ),
        subtitleStyle: bar == null
            ? null
            : TextStyle(
                color: barSubtitle,
                fontSize: 12,
                fontWeight: FontWeight.w400,
              ),
      ),
      trailing: [
        for (final a in actions)
          NativeBarButton(
            icon: NativeIcon.icon(a.icon),
            title: a.label,
            onPressed: a.menu == null ? a.onPressed : null,
            menu: _nativeMenu(a.menu),
            prominent: a.tint != null,
            tint: a.tint,
          ),
      ],
      child: child,
    );
  }
}

/// 底部面板。veneer 后端不给 entrypoint：同一引擎里的 Flutter 面板
/// （iOS 26 的观感与档位），状态与主 app 共享。真 UIKit 面板另起引擎，留给以后。
Future<T?> showChromeSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  List<double> detents = const [1.0],
  bool dismissible = true,
}) {
  if (!chromeUsesVeneer) {
    return cup.showChromeSheet<T>(context,
        builder: builder, detents: detents, dismissible: dismissible);
  }
  return showNativeSheet<T>(
    context: context,
    builder: (ctx) => ChromeSheetScope(child: Builder(builder: builder)),
    detents: [for (final d in detents) NativeSheetDetent.fraction(d)],
    isDismissible: dismissible,
    // 面板的表面交给 veneer：半透明底色 + 背后的模糊，面板自己不再铺不透明底色。
    // 不传的话 veneer 用系统深灰，而且升到最高档位会变成不透明。
    backgroundColor: AppPaletteScope.of(context).sheet,
  );
}

/// 当前打开的原生面板的请求处理。原生面板同一时刻只开一个。
ChromeSheetRequestHandler? _nativeSheetOnRequest;

/// 启动原生面板自己的 Flutter app（面板入口函数里调用）。
void runChromeSheetApp(Widget app) => runNativeSheet(app);

/// 原生面板里取主 app 打开面板时传进来的数据。
Future<Object?> chromeSheetPayload() => NativeSheet.payload();

/// 原生面板是否已经上屏。
///
/// 面板引擎会预热（主 app 启动时、每次关闭面板后），面板 app 的 initState
/// 可能比 present 早很多；等待 payload 的超时要从真正上屏开始算。
ValueListenable<bool> get chromeSheetShown => NativeSheet.shown;

/// 原生面板里向主 app 发请求并等结果。
Future<Object?> chromeSheetRequest(String name, [Object? arguments]) =>
    NativeSheet.request(name, arguments);

/// 原生面板里关闭自己。
Future<void> chromeSheetClose(BuildContext context) =>
    NativeSheet.close(context);

/// 预热 [entrypoint] 的面板引擎，让下一次打开不用等引擎启动。
Future<void> chromePrewarmSheet(String entrypoint) =>
    NativeSheet.prewarm(entrypoint);

/// 原生面板：veneer 的 UIKit sheet（液态玻璃，UIKit 的档位、抓手与拖拽）。
/// 面板跑在自己的引擎里，不共享主 app 的状态：数据走 [payload]，面板发回的动作走
/// [onRequest]。[builder] 是拿不到原生面板时（Android、iOS 15–25）画的 Flutter 面板。
///
/// [sizeToContent]：原生面板多一个「内容高度」档位并停在它上面（面板里的内容要用
/// [chromeSheetContent] 包起来），滚动内容也不再把它推到全高——全高时 iOS 26 的
/// 液态玻璃会变成不透明。
Future<T?> showChromeNativeSheet<T>(
  BuildContext context, {
  required String entrypoint,
  required Object? payload,
  required ChromeSheetRequestHandler onRequest,
  required WidgetBuilder builder,
  List<double> detents = const [1.0],
  bool sizeToContent = false,
  bool dismissible = true,
}) async {
  if (!chromeUsesVeneer) {
    return cup.showChromeNativeSheet<T>(context,
        entrypoint: entrypoint,
        payload: payload,
        onRequest: onRequest,
        builder: builder,
        detents: detents,
        dismissible: dismissible);
  }
  final fit = sizeToContent && useNativeLayer(context);
  // 内容高度已经覆盖更小的档位，其余档位只留最大的那个。
  final fractions = fit ? [detents.reduce((a, b) => a > b ? a : b)] : detents;
  _nativeSheetOnRequest = onRequest;
  NativeSheet.setRequestHandler(_handleNativeSheetRequest);
  try {
    return await showNativeSheet<T>(
      context: context,
      // 原生面板里用不到 builder（内容在面板自己的引擎里）；拿不到原生面板时
      // （Android、iOS 15–25、宿主 VM）它就是面板的内容。
      builder: (ctx) => ChromeSheetScope(child: Builder(builder: builder)),
      entrypoint: entrypoint,
      payload: payload,
      detents: [
        if (fit) const NativeSheetDetent.content(),
        for (final d in fractions) NativeSheetDetent.fraction(d),
      ],
      initialDetent: fit ? const NativeSheetDetent.content() : null,
      expandsOnScroll: !sizeToContent,
      isDismissible: dismissible,
      // 只影响 Flutter 回落面板的表面；原生面板的材质是 UIKit 自己的。
      backgroundColor: AppPaletteScope.of(context).sheet,
    );
  } finally {
    if (identical(_nativeSheetOnRequest, onRequest)) {
      _nativeSheetOnRequest = null;
    }
  }
}

/// 原生面板的内容：让面板高度跟着内容走（[showChromeNativeSheet] 的
/// `sizeToContent`）。面板外的上下文里原样返回。
Widget chromeSheetContent(Widget child) => NativeSheetContent(child: child);

Future<Object?> _handleNativeSheetRequest(String name, Object? arguments) =>
    _nativeSheetOnRequest?.call(name, arguments) ?? Future.value();

/// 面板的表面。veneer 的面板自带表面（圆角、抓手、模糊材质）并把内容铺满当前档位：
/// 这里只避开面板给的顶部留白（抓手位），不铺底色，让面板自己的材质露出来。
class ChromeSheetSurface extends StatelessWidget {
  const ChromeSheetSurface({
    super.key,
    required this.child,
    required this.color,
    required this.padding,
  });

  final Widget child;
  final Color color;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    if (NativeSheet.isNativeSheet) {
      // 原生面板：UIKit 自带圆角、抓手和液态玻璃，内容不铺底色，只避开抓手位。
      final top = math.max(MediaQuery.paddingOf(context).top, 14.0);
      return Padding(
        padding: EdgeInsets.fromLTRB(padding.left, math.max(padding.top, top),
            padding.right, padding.bottom),
        child: child,
      );
    }
    if (!ChromeSheetScope.of(context)) {
      return cup.ChromeSheetSurface(
          color: color, padding: padding, child: child);
    }
    final top = MediaQuery.paddingOf(context).top;
    return Padding(
      padding: EdgeInsets.fromLTRB(padding.left, math.max(padding.top, top),
          padding.right, padding.bottom),
      child: child,
    );
  }
}

/// 面板顶部的抓手：veneer 的面板自己画，面板里不重复画。
class ChromeSheetGrabber extends StatelessWidget {
  const ChromeSheetGrabber({super.key});

  @override
  Widget build(BuildContext context) =>
      ChromeSheetScope.of(context) || NativeSheet.isNativeSheet
          ? const SizedBox.shrink()
          : const cup.ChromeSheetGrabber();
}

/// 没有锚点的动作表：veneer 后端暂时也用动作表。
/// 导航栏按钮的菜单走 [ChromeBarAction.menu]（原生 UIMenu），
/// 列表里的触发点用 [ChromeMenuAnchor] / [ChromeContextMenu]。
Future<void> showChromeMenu(
  BuildContext context, {
  String? title,
  required List<ChromeMenuItem> items,
  String cancelLabel = '取消',
}) =>
    cup.showChromeMenu(context,
        title: title, items: items, cancelLabel: cancelLabel);

/// 点按子组件打开菜单。veneer 上是原生 UIMenu：子组件只负责绘制触发点，
/// 触摸由原生按钮接管（子组件自己的 onTap 不会触发）。
class ChromeMenuAnchor extends StatelessWidget {
  const ChromeMenuAnchor({
    super.key,
    required this.child,
    required this.items,
    this.title,
  });

  final Widget child;
  final List<ChromeMenuItem> items;
  final String? title;

  @override
  Widget build(BuildContext context) {
    if (!chromeUsesVeneer) {
      return cup.ChromeMenuAnchor(items: items, title: title, child: child);
    }
    return NativeMenuAnchor(
      items: _nativeMenu(items) ?? const [],
      title: title,
      child: child,
    );
  }
}

/// 长按子组件打开菜单。veneer 上是 UIKit 的上下文菜单。
class ChromeContextMenu extends StatelessWidget {
  const ChromeContextMenu({
    super.key,
    required this.child,
    required this.items,
    this.title,
  });

  final Widget child;
  final List<ChromeMenuItem> items;
  final String? title;

  @override
  Widget build(BuildContext context) {
    if (!chromeUsesVeneer) {
      return cup.ChromeContextMenu(items: items, title: title, child: child);
    }
    return NativeContextMenu(
      borderRadius: BorderRadius.circular(18),
      items: _nativeMenu(items) ?? const [],
      child: child,
    );
  }
}

/// 警告框：veneer 上是 `UIAlertController`。
Future<int?> showChromeAlert(
  BuildContext context, {
  required String title,
  String? message,
  required List<ChromeAlertAction> actions,
}) {
  if (!chromeUsesVeneer) {
    return cup.showChromeAlert(context,
        title: title, message: message, actions: actions);
  }
  return showNativeAlert(
    context: context,
    title: title,
    message: message,
    tint: AppPaletteScope.of(context).accent,
    actions: [
      for (final a in actions)
        NativeAlertAction(
          title: a.title,
          style: switch (a.style) {
            ChromeAlertActionStyle.normal => NativeAlertActionStyle.normal,
            ChromeAlertActionStyle.cancel => NativeAlertActionStyle.cancel,
            ChromeAlertActionStyle.destructive =>
              NativeAlertActionStyle.destructive,
          },
        ),
    ],
  );
}

class ChromeSwitch extends StatelessWidget {
  const ChromeSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeColor;

  @override
  Widget build(BuildContext context) {
    if (!chromeUsesVeneer) {
      return cup.ChromeSwitch(
          value: value, onChanged: onChanged, activeColor: activeColor);
    }
    return NativeSwitch(
      value: value,
      onChanged: onChanged,
      activeColor: activeColor ?? AppPaletteScope.of(context).accentFill,
    );
  }
}

class ChromeSlider extends StatelessWidget {
  const ChromeSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.activeColor,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final double min;
  final double max;

  /// 档位数：只在 cupertino 后端生效。
  final int? divisions;
  final Color? activeColor;

  @override
  Widget build(BuildContext context) {
    if (!chromeUsesVeneer) {
      return cup.ChromeSlider(
        value: value,
        onChanged: onChanged,
        min: min,
        max: max,
        divisions: divisions,
        activeColor: activeColor,
      );
    }
    return NativeSlider(
      value: value,
      min: min,
      max: max,
      onChanged: onChanged,
      activeColor: activeColor ?? AppPaletteScope.of(context).accentFill,
    );
  }
}

class ChromeSegmented<T extends Object> extends StatelessWidget {
  const ChromeSegmented({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.itemKeys,
  });

  final T value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;
  final Map<T, Key>? itemKeys;

  @override
  Widget build(BuildContext context) {
    if (!chromeUsesVeneer) {
      return cup.ChromeSegmented<T>(
        value: value,
        items: items,
        onChanged: onChanged,
        itemKeys: itemKeys,
      );
    }
    final keys = items.keys.toList();
    final index = keys.indexOf(value);
    final labels = items.values.toList();
    final p = AppPaletteScope.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    return SizedBox(
      width: _segmentedWidth(labels, textScaler),
      child: NativeSegmentedControl(
        labels: labels,
        selectedIndex: index < 0 ? 0 : index,
        onValueChanged: (i) => onChanged(keys[i]),
        selectedColor: p.thumb,
        textColor: p.secondaryLabel,
        selectedTextColor: p.label,
      ),
    );
  }
}

/// 原生分段控件按给定的宽度铺满。平台视图在宽度无界的槽位里（列表行尾、Row 里的
/// 非弹性子组件）会被拉成无限宽，iOS 上直接崩，所以这里按标签量出一个有限宽度：
/// 每段用 13pt 系统字体量文字，再留出 UIKit 自己的左右内边距。
double _segmentedWidth(List<String> labels, TextScaler textScaler) {
  final painter = TextPainter(
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
  );
  var width = 0.0;
  for (final label in labels) {
    painter.text = TextSpan(text: label, style: const TextStyle(fontSize: 13));
    painter.layout();
    width += painter.width + 44;
  }
  return width;
}

/// 浮在内容上的容器：veneer 上是 Liquid Glass（平台视图，内容仍是 Flutter）。
class ChromeGlass extends StatelessWidget {
  const ChromeGlass({
    super.key,
    required this.child,
    this.borderRadius = 28,
    this.color,
    this.surfaceTone,
  });

  final Widget child;
  final double borderRadius;
  final Color? color;
  final Brightness? surfaceTone;

  @override
  Widget build(BuildContext context) {
    if (!chromeUsesVeneer) {
      return cup.ChromeGlass(
        borderRadius: borderRadius,
        color: color,
        surfaceTone: surfaceTone,
        child: child,
      );
    }
    return GlassBackground(
      cornerRadius: borderRadius,
      // 画布浮层传入随黑板色变化的 panel 色（原生玻璃 tint / 复刻填充都用它）；
      // 未指定时沿用系统玻璃材质。
      tint: color,
      child: ChromeSurfaceTone(
        // 画布浮层始终是深色工具面（surfaceTone=dark）；普通页面玻璃跟随 app 深浅。
        brightness: surfaceTone ?? AppPaletteScope.of(context).brightness,
        child: child,
      ),
    );
  }
}

/// 轻量提示：veneer 的原生横幅只在 iOS 26 有；其余情况退回气泡。
Future<void> showChromeToast(
  BuildContext context,
  String message, {
  bool error = false,
}) async {
  if (chromeUsesVeneer) {
    final shown = await showNativeBanner(
      title: message,
      style: NativeBannerStyle(
        dark: true,
        titleStyle: TextStyle(
            color: error ? const Color(0xFFFFB3AD) : ChalkColors.cream),
      ),
    );
    if (shown) return;
  }
  if (!context.mounted) return;
  showChalkToast(context, message, error: error);
}
