// chrome 抽象层：同一套 API 在两套实现下都能渲染并交互。
// veneer 后端在宿主 VM 上走 Flutter 复刻（Android / iOS 15–25 的样子）；
// iOS 26 的原生层要靠真机验证。
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalMaterialLocalizations, GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:veneer/veneer.dart';
import 'package:chalkboard_mvp/ui/board_tone.dart';
import 'package:chalkboard_mvp/ui/chrome/chrome.dart';

void main() {
  tearDown(() => ChromeDebug.backendOverride = null);

  Future<void> pumpApp(WidgetTester tester, Widget home) async {
    await tester.pumpWidget(ChromeRoot(
      child: CupertinoApp(
        localizationsDelegates: [
          GlobalCupertinoLocalizations.delegate,
          ...chromeExtraLocalizationsDelegates(),
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        home: home,
      ),
    ));
    await tester.pump();
  }

  Widget controls(void Function(String) log) => Column(
        children: [
          ChromeSwitch(value: true, onChanged: (v) => log('switch:$v')),
          ChromeSlider(value: 0.5, onChanged: (v) => log('slider:$v')),
          ChromeSegmented<int>(
            value: 0,
            items: const {0: '临摹', 1: '誊写'},
            onChanged: (v) => log('seg:$v'),
          ),
          const ChromeGlass(
            child: SizedBox(width: 120, height: 40, child: Text('工具坞')),
          ),
        ],
      );

  const alertActions = [
    ChromeAlertAction(title: '取消', style: ChromeAlertActionStyle.cancel),
    ChromeAlertAction(title: '删除', style: ChromeAlertActionStyle.destructive),
  ];

  group('cupertino 后端', () {
    testWidgets('导航页：标题、返回、动作菜单', (tester) async {
      var back = 0;
      var picked = '';
      await pumpApp(
        tester,
        ChromePage(
          title: '设置',
          backLabel: '画布',
          backKey: const Key('back'),
          onBack: () => back++,
          actions: [
            ChromeBarAction(
              key: const Key('more'),
              icon: CupertinoIcons.ellipsis,
              label: '更多',
              menu: [
                ChromeMenuItem(title: '重命名', onSelected: () => picked = '重命名'),
                const ChromeMenuItem.divider(),
                ChromeMenuItem(
                    title: '移入最近删除',
                    destructive: true,
                    onSelected: () => picked = '删除'),
              ],
            ),
          ],
          child: const Center(child: Text('内容')),
        ),
      );
      expect(chromeBackend, ChromeBackend.cupertino);
      expect(find.byType(CupertinoNavigationBar), findsOneWidget);
      expect(find.text('设置'), findsOneWidget);

      await tester.tap(find.byKey(const Key('back')));
      await tester.pump();
      expect(back, 1);

      await tester.tap(find.byKey(const Key('more')));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoActionSheet), findsOneWidget);
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      expect(picked, '重命名');
    });

    testWidgets('控件、警告框、面板、提示', (tester) async {
      final log = <String>[];
      late BuildContext ctx;
      await pumpApp(
        tester,
        Builder(builder: (c) {
          ctx = c;
          return controls(log.add);
        }),
      );
      expect(find.byType(CupertinoSwitch), findsOneWidget);
      expect(find.byType(CupertinoSlider), findsOneWidget);
      expect(
          find.byType(CupertinoSlidingSegmentedControl<int>), findsOneWidget);
      expect(find.byType(GlassBackground), findsNothing);

      await tester.tap(find.text('誊写'));
      await tester.pumpAndSettle();
      expect(log, contains('seg:1'));

      var alert = -1;
      final alertDone = showChromeAlert(ctx,
              title: '彻底删除？', message: '无法恢复', actions: alertActions)
          .then((v) => alert = v ?? -1);
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoAlertDialog), findsOneWidget);
      await tester.tap(find.text('删除'));
      await alertDone;
      expect(alert, 1);

      final sheet = showChromeSheet<void>(ctx,
          builder: (_) => const Center(child: Text('面板内容')));
      await tester.pumpAndSettle();
      expect(find.text('面板内容'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10)); // 点遮罩关闭
      await tester.pumpAndSettle();
      await sheet;

      await showChromeToast(ctx, '已保存');
      await tester.pump();
      expect(find.text('已保存'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('长按菜单与点按菜单：锚点整块区域可点', (tester) async {
      final picked = <String>[];
      await pumpApp(
        tester,
        Column(
          children: [
            ChromeContextMenu(
              title: '项目 A',
              items: [
                ChromeMenuItem(
                    title: '重命名', onSelected: () => picked.add('长按')),
              ],
              child: const SizedBox(
                  width: 200, height: 44, child: Center(child: Text('卡片'))),
            ),
            ChromeMenuAnchor(
              items: [
                ChromeMenuItem(
                    title: '复制副本', onSelected: () => picked.add('点按')),
              ],
              child: const SizedBox(
                  width: 200, height: 44, child: Center(child: Text('更多'))),
            ),
          ],
        ),
      );

      await tester.longPress(find.text('卡片'));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoActionSheet), findsOneWidget);
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      expect(picked, ['长按']);

      // 点在文字之外的空白处：锚点整块区域都算点按区域。
      final label = tester.getRect(find.text('更多'));
      await tester.tapAt(Offset(label.left - 20, label.center.dy));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoActionSheet), findsOneWidget);
      await tester.tap(find.text('复制副本'));
      await tester.pumpAndSettle();
      expect(picked, ['长按', '点按']);
    });
  });


  testWidgets('cupertino 后端 ChromeGlass：底色与前景明暗按传入值，不写死墨绿', (tester) async {
    late BuildContext inside;
    await pumpApp(
      tester,
      ChromeGlass(
        color: BoardTone.deepGreen.panel,
        surfaceTone: Brightness.dark,
        child: Builder(builder: (ctx) {
          inside = ctx;
          return const SizedBox(width: 120, height: 40);
        }),
      ),
    );
    expect(ChromeSurfaceTone.of(inside), Brightness.dark);
    final container = tester.widget<Container>(find.descendant(
        of: find.byType(ChromeGlass), matching: find.byType(Container)));
    final deco = container.decoration as BoxDecoration;
    final colors = (deco.gradient as LinearGradient).colors;
    expect(colors[1], BoardTone.deepGreen.panel,
        reason: '中间主色应是当前黑板的面板色');
  });

  group('veneer 后端（复刻）', () {
    setUp(() => ChromeDebug.backendOverride = ChromeBackend.veneer);

    testWidgets('导航页：veneer 导航栏，返回与动作可点', (tester) async {
      var back = 0;
      var more = 0;
      await pumpApp(
        tester,
        ChromePage(
          title: '设置',
          backLabel: '画布',
          onBack: () => back++,
          actions: [
            ChromeBarAction(
                icon: CupertinoIcons.ellipsis,
                label: '更多',
                onPressed: () => more++),
          ],
          child: const Center(child: Text('内容')),
        ),
      );
      expect(chromeBackend, ChromeBackend.veneer);
      expect(find.byType(NativeNavigationBar), findsOneWidget);
      expect(find.byType(CupertinoNavigationBar), findsNothing);
      expect(find.text('设置'), findsOneWidget);

      await tester.tap(find.byIcon(CupertinoIcons.chevron_back));
      await tester.pump();
      expect(back, 1);
      await tester.tap(find.byIcon(CupertinoIcons.ellipsis));
      await tester.pump();
      expect(more, 1);
    });

    testWidgets('动作菜单：能选中菜单项', (tester) async {
      var picked = '';
      await pumpApp(
        tester,
        ChromePage(
          title: '我的黑板',
          actions: [
            ChromeBarAction(
              icon: CupertinoIcons.ellipsis,
              label: '更多',
              menu: [
                ChromeMenuItem(title: '设置', onSelected: () => picked = '设置'),
              ],
            ),
          ],
          child: const SizedBox(),
        ),
      );
      await tester.tap(find.byIcon(CupertinoIcons.ellipsis));
      await tester.pumpAndSettle();
      await tester.tap(find.text('设置').last);
      await tester.pumpAndSettle();
      expect(picked, '设置');
    });

    testWidgets('控件与玻璃容器是 veneer 组件', (tester) async {
      final log = <String>[];
      late BuildContext ctx;
      await pumpApp(
        tester,
        Builder(builder: (c) {
          ctx = c;
          return controls(log.add);
        }),
      );
      expect(find.byType(NativeSwitch), findsOneWidget);
      expect(find.byType(NativeSlider), findsOneWidget);
      expect(find.byType(NativeSegmentedControl), findsOneWidget);
      expect(find.byType(GlassBackground), findsOneWidget);
      expect(find.byType(CupertinoSwitch), findsNothing);

      await tester.tap(find.text('誊写'));
      await tester.pumpAndSettle();
      expect(log, contains('seg:1'));
      expect(ctx.mounted, isTrue);
    });

    testWidgets('警告框、面板、提示', (tester) async {
      late BuildContext ctx;
      await pumpApp(tester, Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }));

      var alert = -1;
      final alertDone = showChromeAlert(ctx,
              title: '彻底删除？', message: '无法恢复', actions: alertActions)
          .then((v) => alert = v ?? -1);
      await tester.pumpAndSettle();
      expect(find.text('彻底删除？'), findsOneWidget);
      await tester.tap(find.text('删除'));
      await alertDone;
      expect(alert, 1);

      final sheet = showChromeSheet<void>(
        ctx,
        builder: (_) => const Center(child: Text('面板内容')),
        detents: const [0.5, 1.0],
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('面板内容'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10)); // 点变暗的区域关闭
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await sheet;

      await showChromeToast(ctx, '已保存');
      await tester.pump();
      expect(find.text('已保存'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('长按菜单与点按菜单（复刻）', (tester) async {
      final picked = <String>[];
      await pumpApp(
        tester,
        Column(
          children: [
            ChromeContextMenu(
              items: [
                ChromeMenuItem(
                    title: '重命名', onSelected: () => picked.add('长按')),
              ],
              child: const SizedBox(
                  width: 200, height: 44, child: Center(child: Text('卡片'))),
            ),
            ChromeMenuAnchor(
              items: [
                ChromeMenuItem(
                    title: '复制副本', onSelected: () => picked.add('点按')),
              ],
              child: const SizedBox(
                  width: 200, height: 44, child: Center(child: Text('更多'))),
            ),
          ],
        ),
      );

      await tester.longPress(find.text('卡片'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      expect(picked, ['长按']);

      final label = tester.getRect(find.text('更多'));
      await tester.tapAt(Offset(label.left - 20, label.center.dy));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制副本'));
      await tester.pumpAndSettle();
      expect(picked, ['长按', '点按']);
    });

    testWidgets('分段控件在宽度无界的槽位里也是有限宽度（复刻）', (tester) async {
      await pumpApp(
        tester,
        Row(
          children: [
            ChromeSegmented<int>(
              value: 0,
              items: const {0: '临摹', 1: '誊写'},
              onChanged: (_) {},
            ),
          ],
        ),
      );

      // 平台视图在无界槽位里会被拉成无限宽（iOS 上会崩），这里必须给出有限宽度。
      final size = tester.getSize(find.byType(NativeSegmentedControl));
      expect(size.width.isFinite, isTrue);
      expect(size.width, greaterThan(0));
      expect(size.width, lessThan(400));
      expect(size.height, 32);
    });

    testWidgets('原生面板：拿不到原生面板时用 builder，请求转给 onRequest（复刻）',
        (tester) async {
      final requests = <String>[];
      await pumpApp(
        tester,
        Builder(
          builder: (ctx) => CupertinoButton(
            onPressed: () => showChromeNativeSheet<void>(
              ctx,
              entrypoint: 'demoSheet',
              payload: const {'a': 1},
              onRequest: (name, args) async {
                requests.add(name);
                return 'ok:$name';
              },
              builder: (_) => const Text('原生面板内容'),
              detents: const [0.5, 1.0],
            ),
            child: const Text('open'),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('原生面板内容'), findsOneWidget);

      // 面板发回的请求走主 app 的处理函数。
      expect(await chromeSheetRequest('ping'), 'ok:ping');
      expect(requests, ['ping']);
    });

    testWidgets('原生面板：贴内容高度时内容原样渲染（复刻）', (tester) async {
      await pumpApp(
        tester,
        Builder(
          builder: (ctx) => CupertinoButton(
            onPressed: () => showChromeNativeSheet<void>(
              ctx,
              entrypoint: 'demoSheet',
              payload: const {'a': 1},
              onRequest: (name, args) async => null,
              sizeToContent: true,
              builder: (_) => chromeSheetContent(const Text('贴内容高度')),
            ),
            child: const Text('open'),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('贴内容高度'), findsOneWidget);
    });
  });
    testWidgets('ChromeGlass：画布浮层的玻璃 tint 随黑板色传入，前景固定深色',
        (tester) async {
      ChromeDebug.backendOverride = ChromeBackend.veneer;
      late BuildContext inside;
      await pumpApp(
        tester,
        ChromeGlass(
          color: BoardTone.mediumGray.panel,
          surfaceTone: Brightness.dark,
          child: Builder(builder: (ctx) {
            inside = ctx;
            return const SizedBox(width: 120, height: 40);
          }),
        ),
      );
      final glass =
          tester.widget<GlassBackground>(find.byType(GlassBackground));
      expect(glass.tint, BoardTone.mediumGray.panel);
      expect(ChromeSurfaceTone.of(inside), Brightness.dark);
    });

}
