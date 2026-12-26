import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_test/flutter_test.dart';
import 'package:veneer/veneer.dart';
import 'package:chalkboard_mvp/ui/app_palette.dart';
import 'package:chalkboard_mvp/ui/appearance.dart';
import 'package:chalkboard_mvp/ui/board_tone.dart';
import 'package:chalkboard_mvp/ui/chalk_theme.dart';
import 'package:chalkboard_mvp/ui/chalk_tray.dart';
import 'package:chalkboard_mvp/ui/chrome/chrome.dart';
import 'package:chalkboard_mvp/ui/compact_dock.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';

Future<void> _pumpHome(
  WidgetTester tester, {
  required Brightness appearance,
}) async {
  saveStudioMode(StudioMode.paged);
  canvasTopBarMode.value = CanvasTopBarMode.canvas;
  accentChoice.value = AccentChoice.yellow;
  boardTone.value = BoardTone.inkGreen;
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(AppPaletteScope(
    palette: AppPalette.of(appearance, AccentChoice.yellow),
    child: const CupertinoApp(home: ChalkboardHome()),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
}

void main() {
  final dark = AppPalette.of(Brightness.dark, AccentChoice.yellow);
  final light = AppPalette.of(Brightness.light, AccentChoice.yellow);

  tearDown(() {
    canvasTopBarMode.value = CanvasTopBarMode.canvas;
    accentChoice.value = AccentChoice.yellow;
    boardTone.value = BoardTone.inkGreen;
    ChromeDebug.backendOverride = null;
  });

  testWidgets('浅色外观：画布顶栏默认适配黑板（深色条 + 浅色标题/图标）',
      (tester) async {
    await _pumpHome(tester, appearance: Brightness.light);

    final bar = tester
        .widget<CupertinoNavigationBar>(find.byType(CupertinoNavigationBar));
    expect(bar.brightness, Brightness.dark);
    expect(bar.backgroundColor, ChalkColors.board.withValues(alpha: 0.94));

    final title = tester.widget<Text>(find
        .descendant(
          of: find.byKey(const Key('top-title')),
          matching: find.byType(Text),
        )
        .first);
    expect(title.style?.color, dark.label);

    for (final key in const ['top-settings', 'top-share', 'top-more']) {
      final icon = tester.widget<Icon>(find.descendant(
        of: find.byKey(Key(key)),
        matching: find.byType(Icon),
      ));
      expect(icon.color, dark.label, reason: '$key 在深色顶栏上应清晰');
    }

    expect(
      find.byWidgetPredicate((w) =>
          w is AnnotatedRegion<SystemUiOverlayStyle> &&
          w.value == SystemUiOverlayStyle.light),
      findsOneWidget,
      reason: '浅色外观下黑板上方的状态栏仍应使用浅色图标',
    );
  });

  testWidgets('画布顶栏选「跟随外观」：浅色外观下实时变浅色条 + 深色字',
      (tester) async {
    await _pumpHome(tester, appearance: Brightness.light);

    canvasTopBarMode.value = CanvasTopBarMode.appearance;
    await tester.pump();

    final bar = tester
        .widget<CupertinoNavigationBar>(find.byType(CupertinoNavigationBar));
    expect(bar.brightness, Brightness.light);
    expect(bar.backgroundColor, light.page.withValues(alpha: 0.94));

    final title = tester.widget<Text>(find
        .descendant(
          of: find.byKey(const Key('top-title')),
          matching: find.byType(Text),
        )
        .first);
    expect(title.style?.color, light.label);

    final more = tester.widget<Icon>(find.descendant(
      of: find.byKey(const Key('top-more')),
      matching: find.byType(Icon),
    ));
    expect(more.color, light.label);

    expect(
      find.byWidgetPredicate((w) =>
          w is AnnotatedRegion<SystemUiOverlayStyle> &&
          w.value == SystemUiOverlayStyle.dark),
      findsOneWidget,
    );
  });

  testWidgets('切换黑板色：画布顶栏与页面底色即时跟着换', (tester) async {
    await _pumpHome(tester, appearance: Brightness.light);
    boardTone.value = BoardTone.mediumGray;
    await tester.pump();

    final bar = tester
        .widget<CupertinoNavigationBar>(find.byType(CupertinoNavigationBar));
    expect(bar.backgroundColor,
        BoardTone.mediumGray.base.withValues(alpha: 0.94));
    expect(bar.brightness, Brightness.dark, reason: '默认顶栏仍适配黑板');
    final scaffold = tester.widget<CupertinoPageScaffold>(
        find.byType(CupertinoPageScaffold).first);
    expect(scaffold.backgroundColor, BoardTone.mediumGray.base);
  });

  testWidgets('深色外观：跟随外观仍是深色顶栏浅色字', (tester) async {
    await _pumpHome(tester, appearance: Brightness.dark);
    canvasTopBarMode.value = CanvasTopBarMode.appearance;
    await tester.pump();

    final bar = tester
        .widget<CupertinoNavigationBar>(find.byType(CupertinoNavigationBar));
    expect(bar.brightness, Brightness.dark);
    final title = tester.widget<Text>(find
        .descendant(
          of: find.byKey(const Key('top-title')),
          matching: find.byType(Text),
        )
        .first);
    expect(title.style?.color, dark.label);
  });

  testWidgets('veneer 顶栏：自定义深色 barPalette 只作用于顶栏，不污染内容主题',
      (tester) async {
    ChromeDebug.backendOverride = ChromeBackend.veneer;
    late BuildContext childCtx;
    await tester.pumpWidget(AppPaletteScope(
      palette: light,
      child: ChromeRoot(
        child: CupertinoApp(
          localizationsDelegates: [
            GlobalCupertinoLocalizations.delegate,
            ...chromeExtraLocalizationsDelegates(),
          ],
          home: ChromePage(
            title: '画布',
            subtitle: '第 1 块',
            barPalette: dark,
            barBackgroundColor: ChalkColors.board,
            leading: ChromeBarAction(
              icon: CupertinoIcons.square_grid_2x2,
              label: '打开我的黑板',
              onPressed: () {},
            ),
            actions: [
              ChromeBarAction(
                icon: CupertinoIcons.ellipsis,
                label: '更多',
                onPressed: () {},
              ),
            ],
            child: Builder(builder: (ctx) {
              childCtx = ctx;
              return const SizedBox();
            }),
          ),
        ),
      ),
    ));
    await tester.pump();

    final native = tester
        .widget<NativeNavigationBar>(find.byType(NativeNavigationBar));
    expect(native.tintColor, dark.label);
    expect(native.title?.style?.color, dark.label);
    expect(native.title?.subtitleStyle?.color, dark.secondaryLabel);

    final barContext = tester.element(find.byType(NativeNavigationBar));
    // 复刻顶栏的主题应是深色 + 黑板底色（AppBar 取这个底色）。
    expect(VeneerFallbackStyle.of(barContext).label, dark.label);
    expect(VeneerFallbackStyle.of(barContext).accent, dark.accent);

    // 内容区域仍用原来的浅色主题（画布里的玻璃坞台不能跟着顶栏变深）。
    expect(VeneerFallbackStyle.of(childCtx).label, light.label);
    expect(AppPaletteScope.of(childCtx).brightness, Brightness.light);
    expect(tester.takeException(), isNull);
  });
  testWidgets('专注模式退出把手表面随黑板色变化', (tester) async {
    await _pumpHome(tester, appearance: Brightness.light);
    await tester.tap(find.byKey(const Key('focus-enter')));
    await tester.pumpAndSettle();

    LinearGradient gradientOf() {
      final pill = tester
          .widget<Container>(find.byKey(const Key('focus-exit-pill')));
      final deco = pill.decoration as BoxDecoration;
      return deco.gradient as LinearGradient;
    }

    expect(gradientOf().colors[1], BoardTone.inkGreen.panel);

    boardTone.value = BoardTone.mediumGray;
    await tester.pump();
    final gray = gradientOf();
    expect(gray.colors[1], BoardTone.mediumGray.panel);
    expect(gray.colors[1], isNot(BoardTone.inkGreen.panel));
  });

  testWidgets('切换黑板色：工具坞与粉笔盒表面跟着变色', (tester) async {
    await _pumpHome(tester, appearance: Brightness.light);

    ChromeGlass glassOf(Type child) => tester.widget<ChromeGlass>(
          find.ancestor(
            of: find.byType(child),
            matching: find.byType(ChromeGlass),
          ),
        );

    final dock = glassOf(CompactDock);
    expect(dock.color, BoardTone.inkGreen.panel);
    expect(dock.surfaceTone, Brightness.dark,
        reason: '画布上的工具面始终是深色玻璃，浅色外观下也不切成浅字');

    boardTone.value = BoardTone.deepGreen;
    await tester.pump();
    final deepDock = glassOf(CompactDock);
    expect(deepDock.color, BoardTone.deepGreen.panel);
    expect(deepDock.color, isNot(BoardTone.inkGreen.panel));

    await tester.tap(find.byKey(const Key('dock-chalk')));
    await tester.pumpAndSettle();
    final tray = glassOf(ChalkTray);
    expect(tray.color, BoardTone.deepGreen.panel);
    expect(tray.surfaceTone, Brightness.dark);

    boardTone.value = BoardTone.mediumGray;
    await tester.pump();
    final grayTray = glassOf(ChalkTray);
    expect(grayTray.color, BoardTone.mediumGray.panel);
    expect(grayTray.color, isNot(BoardTone.deepGreen.panel));
  });

}
