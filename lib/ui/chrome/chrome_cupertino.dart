// chrome 抽象层的 cupertino_ui 实现。
//
// web 与桌面端用它；iOS / Android 上由 `chrome_veneer.dart` 决定是否改用 veneer。
// 行为与页面里原来的写法一致（导航栏 + inset grouped 列表 + 动作表 + 对话框）。
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;

import '../app_palette.dart';
import '../toast.dart';
import 'chrome_types.dart';

const _card = Color(0xFF2C3E33);

bool get chromeUsesVeneer => false;

ChromeBackend get chromeBackend => ChromeBackend.cupertino;

/// 原生 chrome 给 Flutter 的对话框与面板让位（cupertino 后端没有原生层）。
List<NavigatorObserver> chromeNavigatorObservers() => const [];

/// 需要额外挂到 `CupertinoApp.localizationsDelegates` 上的委托（cupertino 后端没有）。
List<LocalizationsDelegate<dynamic>> chromeExtraLocalizationsDelegates() =>
    const [];

/// 应用根包装。cupertino 后端什么都不加。
class ChromeRoot extends StatelessWidget {
  const ChromeRoot({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// 带导航栏的页面：返回按钮 + 标题 + 右侧动作。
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

  /// 点按标题（打开文档层）；null = 标题不可点。
  final VoidCallback? onTitleTap;

  /// 标题命中区的 key（测试用；[onTitleTap] 为 null 时不挂）。
  final Key? titleKey;

  /// 上一级页面名；null = 没有返回按钮。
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

  /// 键盘弹出时内容是否避开底部 inset。画布页传 false：画布不该被键盘顶缩。
  final bool resizeToAvoidBottomInset;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = AppPaletteScope.of(context);
    final barP = barPalette ?? p;
    final barBg = (barBackgroundColor ?? barP.page).withValues(alpha: 0.94);
    return CupertinoPageScaffold(
      backgroundColor: backgroundColor ?? p.page,
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: barBg,
        brightness: barP.brightness,
        middle: _middle(barP),
        leading: leading != null
            ? _action(context, leading!, barP)
            : backLabel == null
                ? null
                : CupertinoNavigationBarBackButton(
                    key: backKey,
                    previousPageTitle: backLabel,
                    onPressed: onBack,
                    color: barPalette == null ? null : barP.label,
                  ),
        trailing: actions.isEmpty
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [for (final a in actions) _action(context, a, barP)],
              ),
      ),
      child: child,
    );
  }

  /// 标题（可带副标题）。可点时整块都是命中区，并带一个下拉箭头示意。
  Widget _middle(AppPalette p) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.label)),
            ),
            if (onTitleTap != null) ...[
              const SizedBox(width: 6),
              Icon(CupertinoIcons.chevron_down,
                  size: 12, color: p.tertiaryLabel),
            ],
          ],
        ),
        if (subtitle != null)
          Text(
            subtitle!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: p.secondaryLabel,
              fontSize: 12,
              fontWeight: FontWeight.w400,
              letterSpacing: 0.1,
            ),
          ),
      ],
    );
    if (onTitleTap == null) return content;
    return GestureDetector(
      key: titleKey,
      behavior: HitTestBehavior.opaque,
      onTap: onTitleTap,
      child: content,
    );
  }

  Widget _action(BuildContext context, ChromeBarAction a, AppPalette p) =>
      CupertinoButton(
        key: a.key,
        padding: EdgeInsets.zero,
        minimumSize: const Size(44, 44),
        onPressed: a.menu != null
            ? () => showChromeMenu(context, title: a.menuTitle, items: a.menu!)
            : a.onPressed,
        child: Icon(a.icon,
            size: 22, color: a.tint ?? p.label, semanticLabel: a.label),
      );
}

/// 底部面板。cupertino 后端就是原来的 modal popup（[detents] 不适用）。
Future<T?> showChromeSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  List<double> detents = const [1.0],
  bool dismissible = true,
}) =>
    showCupertinoModalPopup<T>(context: context, builder: builder);

/// 启动原生面板自己的 Flutter app（面板入口函数里调用）。
/// cupertino 后端没有独立引擎，这个函数不会被调用。
void runChromeSheetApp(Widget app) {}

/// 原生面板里取主 app 打开面板时传进来的数据。
Future<Object?> chromeSheetPayload() async => null;

/// cupertino 后端的面板与主 app 同引擎，没有独立面板引擎的「上屏」状态。
ValueListenable<bool> get chromeSheetShown => _sheetShownNever;

final ValueNotifier<bool> _sheetShownNever = ValueNotifier(false);

/// 原生面板里向主 app 发请求并等结果。
Future<Object?> chromeSheetRequest(String name, [Object? arguments]) async =>
    null;

/// 原生面板里关闭自己。
Future<void> chromeSheetClose(BuildContext context) =>
    Navigator.of(context).maybePop();

/// 预热 [entrypoint] 的面板引擎。cupertino 后端没有独立引擎，什么都不做。
Future<void> chromePrewarmSheet(String entrypoint) async {}

/// 原生面板。cupertino 后端没有独立引擎，直接用 [builder] 画 Flutter 面板。
/// [sizeToContent] 不适用：modal popup 本来就只和内容一样高。
Future<T?> showChromeNativeSheet<T>(
  BuildContext context, {
  required String entrypoint,
  required Object? payload,
  required ChromeSheetRequestHandler onRequest,
  required WidgetBuilder builder,
  List<double> detents = const [1.0],
  bool sizeToContent = false,
  bool dismissible = true,
}) =>
    showChromeSheet<T>(context,
        builder: builder, detents: detents, dismissible: dismissible);

/// 原生面板的内容：让面板高度跟着内容走。cupertino 后端的面板自己量内容，原样返回。
Widget chromeSheetContent(Widget child) => child;

/// 面板的表面：cupertino 后端就是面板原来的容器（底色 + 圆角顶 + 投影）。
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
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: color,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          boxShadow: const [
            BoxShadow(
                color: Color(0x30101E17),
                blurRadius: 32,
                offset: Offset(0, -8)),
          ],
        ),
        padding: padding,
        child: child,
      );
}

/// 面板顶部的抓手：cupertino 后端由面板自己画。
class ChromeSheetGrabber extends StatelessWidget {
  const ChromeSheetGrabber({super.key});

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          width: 32,
          height: 4,
          decoration: BoxDecoration(
            color: const Color(0x9980917A),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      );
}

/// 动作表菜单（带「取消」）。
Future<void> showChromeMenu(
  BuildContext context, {
  String? title,
  required List<ChromeMenuItem> items,
  String cancelLabel = '取消',
}) =>
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoTheme(
        // 动作表的文字用强调色（原生层的 UIMenu 也是窗口的强调色）。
        data: CupertinoTheme.of(ctx)
            .copyWith(primaryColor: AppPaletteScope.of(ctx).accent),
        child: CupertinoActionSheet(
          title: title == null ? null : Text(title),
          actions: [
            for (final i in items.where((i) => !i.isDivider))
              CupertinoActionSheetAction(
                isDestructiveAction: i.destructive,
                onPressed: () async {
                  final route = ModalRoute.of(ctx);
                  Navigator.pop(ctx);
                  await route?.popped; // 等动作表退场结束再回调
                  i.onSelected?.call();
                },
                child: Text(i.title),
              ),
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(ctx),
            child: Text(cancelLabel),
          ),
        ),
      ),
    );

/// 点按子组件打开菜单。整块子组件都是点按区域（空白处也算）；
/// 子组件自己有 onTap 时以子组件为准。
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
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: items.isEmpty
            ? null
            : () => showChromeMenu(context, title: title, items: items),
        child: child,
      );
}

/// 长按子组件打开菜单。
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
  Widget build(BuildContext context) => GestureDetector(
        onLongPress: items.isEmpty
            ? null
            : () => showChromeMenu(context, title: title, items: items),
        child: child,
      );
}

/// 警告框：返回被点的动作下标；点其它地方关闭返回 null。
Future<int?> showChromeAlert(
  BuildContext context, {
  required String title,
  String? message,
  required List<ChromeAlertAction> actions,
}) =>
    showCupertinoDialog<int>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(title),
        content: message == null ? null : Text(message),
        actions: [
          for (final (i, a) in actions.indexed)
            CupertinoDialogAction(
              isDestructiveAction:
                  a.style == ChromeAlertActionStyle.destructive,
              isDefaultAction: a.style == ChromeAlertActionStyle.cancel,
              onPressed: () => Navigator.pop(ctx, i),
              child: Text(a.title),
            ),
        ],
      ),
    );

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
  Widget build(BuildContext context) => CupertinoSwitch(
        value: value,
        onChanged: onChanged,
        activeTrackColor: activeColor ?? AppPaletteScope.of(context).accentFill,
      );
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
  Widget build(BuildContext context) => CupertinoSlider(
        value: value,
        min: min,
        max: max,
        divisions: divisions,
        onChanged: onChanged,
        activeColor: activeColor ?? AppPaletteScope.of(context).accentFill,
      );
}

/// 滑动分段控件。[itemKeys] 给各段挂 key（测试与滚动定位用）。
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
    final p = AppPaletteScope.of(context);
    return CupertinoSlidingSegmentedControl<T>(
        groupValue: value,
        thumbColor: p.thumb,
        backgroundColor: p.track,
        onValueChanged: (v) {
          if (v == null) return;
          onChanged(v);
        },
        children: {
          for (final e in items.entries)
            e.key: Text(e.value, key: itemKeys?[e.key]),
        },
      );
  }
}

/// 浮在内容上的容器（工具坞、粉笔盒）：深色玻璃卡片。
///
/// 画布上的浮层由调用方传入随黑板色变化的 [color]（见 BoardTone.panel），
/// 这里画上柔和的顶部高光、细边和外投影；[surfaceTone] 控制内部前景深浅，
/// 默认深色表面（浅色粉笔字/图标）。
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
    final base = color ?? _card;
    final top = Color.lerp(base, const Color(0xFFFFFFFF), 0.06)!;
    final shade = Color.lerp(base, const Color(0xFF000000), 0.16)!;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, base, shade],
          stops: const [0.0, 0.46, 1.0],
        ),
        border: Border.all(color: const Color(0x20FFFFFF), width: 0.8),
        boxShadow: const [
          BoxShadow(
              color: Color(0x66000000), blurRadius: 20, offset: Offset(0, 8)),
          BoxShadow(
              color: Color(0x38000000), blurRadius: 4, offset: Offset(0, 2)),
        ],
      ),
      child: ChromeSurfaceTone(
        brightness: surfaceTone ?? Brightness.dark,
        child: child,
      ),
    );
  }
}

Future<void> showChromeToast(
  BuildContext context,
  String message, {
  bool error = false,
}) async {
  showChalkToast(context, message, error: error);
}
