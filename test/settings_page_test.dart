import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalMaterialLocalizations, GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:veneer/veneer.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;
import 'package:chalkboard_mvp/ai/jev_router.dart';
import 'package:chalkboard_mvp/app_version.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/trace/trace_mode.dart';
import 'package:chalkboard_mvp/ui/appearance.dart';
import 'package:chalkboard_mvp/ui/board_tone.dart';
import 'package:chalkboard_mvp/ui/brush_settings.dart';
import 'package:chalkboard_mvp/ui/chrome/chrome.dart';
import 'package:chalkboard_mvp/ui/pages/guide_page.dart';
import 'package:chalkboard_mvp/ui/pages/settings_page.dart';
import 'package:chalkboard_mvp/ui/pages/stroke_preview.dart';

Future<void> _openSettings(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(CupertinoApp(
    home: Builder(
      builder: (ctx) => CupertinoButton(
        onPressed: () => Navigator.push(
            ctx, CupertinoPageRoute(builder: (_) => const SettingsPage())),
        child: const Text('go'),
      ),
    ),
  ));
  await tester.tap(find.text('go'));
  await tester.pumpAndSettle();
}

/// veneer 后端（复刻）：与 [_openSettings] 同样的推入方式，外加 ChromeRoot 与两套本地化委托。
Future<void> _openSettingsVeneer(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  ChromeDebug.backendOverride = ChromeBackend.veneer;
  addTearDown(() => ChromeDebug.backendOverride = null);

  await tester.pumpWidget(ChromeRoot(
    child: CupertinoApp(
      localizationsDelegates: [
        GlobalCupertinoLocalizations.delegate,
        ...chromeExtraLocalizationsDelegates(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: Builder(
        builder: (ctx) => CupertinoButton(
          onPressed: () => Navigator.push(
              ctx, CupertinoPageRoute(builder: (_) => const SettingsPage())),
          child: const Text('go'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('go'));
  await tester.pumpAndSettle();
}

/// 滚到目标完整落在可视区中间（避开半透明导航栏与底边），再点才点得中。
///
/// 用 jumpTo 而不是拖拽：位置可控、不带惯性；贴顶的一行会被半透明导航栏盖住
/// （点上去其实是导航栏按钮）。
Future<void> _scrollTo(WidgetTester tester, Finder target, {bool up = false}) async {
  final scrollable = find.byType(Scrollable).first;
  final position = tester.state<ScrollableState>(scrollable).position;
  for (var i = 0; i < 200; i++) {
    if (target.evaluate().isNotEmpty) {
      final rect = tester.getRect(target);
      if (rect.top >= 110 && rect.bottom <= 800) return;
      // 贴顶 → 往回滚一点；贴底 → 再往下滚一点。
      final delta = rect.top < 110 ? -160.0 : 160.0;
      position.jumpTo((position.pixels + delta)
          .clamp(position.minScrollExtent, position.maxScrollExtent));
    } else {
      position.jumpTo((position.pixels + (up ? -300.0 : 300.0))
          .clamp(position.minScrollExtent, position.maxScrollExtent));
    }
    await tester.pumpAndSettle();
  }
  fail('滚不到目标：$target');
}

void main() {
  setUp(() => kv.write(kMachineBrushKey, ''));

  testWidgets('设置页：与项目柜同款标题，并有可用的返回按钮', (tester) async {
    await _openSettings(tester);

    expect(find.text('设置'), findsOneWidget);
    expect(find.byKey(const Key('settings-back')), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings-back')));
    await tester.pumpAndSettle();
    expect(find.text('go'), findsOneWidget);
  });

  testWidgets('设置页：AI 与描摹的笔刷默认经典粉笔，可切到粉笔感并落盘',
      (tester) async {
    await _openSettings(tester);

    expect(loadMachineBrush(), BrushKind.chalk, reason: '没配过 → 经典粉笔');

    // 这一节在长列表下方：先滚到可视区中间，再点。
    final dry = find.byKey(const ValueKey('machine-brush-chalk_dry'));
    await _scrollTo(tester, dry);
    expect(dry, findsOneWidget);
    await tester.tap(dry);
    await tester.pumpAndSettle();

    expect(loadMachineBrush(), BrushKind.chalkDry);
    expect(kv.read(kMachineBrushKey), 'chalk_dry');
  });

  test('机器笔刷设置：未知值 → 经典粉笔', () {
    kv.write(kMachineBrushKey, 'pencil');
    expect(loadMachineBrush(), BrushKind.chalk);
    saveMachineBrush(BrushKind.chalkDry);
    expect(loadMachineBrush(), BrushKind.chalkDry);
  });

  testWidgets('设置页：返回按钮与标题同一行；说明文字搬到了「使用说明」',
      (tester) async {
    await _openSettings(tester);

    final back = tester.getCenter(find.byKey(const Key('settings-back')));
    final title = tester.getCenter(find.text('设置'));
    expect((back.dy - title.dy).abs(), lessThan(1.0),
        reason: 'iOS 导航栏：返回按钮与标题同一行');
    expect(find.textContaining('整图骨架化描摹'), findsNothing,
        reason: '描述性文字不再堆在设置页');

    // 主设置页不再堆描述性文字；使用说明改为任务导向并收进「关于」。
    await _scrollTo(tester, find.byKey(const Key('settings-guide')));
    await tester.tap(find.byKey(const Key('settings-guide')));
    await tester.pumpAndSettle();
    expect(find.text('使用说明'), findsOneWidget);
    expect(find.textContaining('按想做的事找步骤即可'), findsOneWidget);
    expect(find.textContaining('整图骨架化描摹'), findsNothing);

    await tester.tap(find.byKey(const Key('guide-back')));
    await tester.pumpAndSettle();
    expect(find.text('设置'), findsOneWidget);
  });

  testWidgets('设置页：切换笔刷后，笔触预览跟着换笔刷', (tester) async {
    await _openSettings(tester);

    // 预览在页面上方：先读初始笔刷，再滚到笔刷切换处点一下，滚回来读。
    final preview = tester.widget<StrokePreview>(find.byType(StrokePreview));
    expect(preview.brush, BrushKind.chalk);

    final dry = find.byKey(const ValueKey('machine-brush-chalk_dry'));
    await _scrollTo(tester, dry);
    await tester.tap(dry);
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.byType(StrokePreview), up: true);
    final updated = tester.widget<StrokePreview>(find.byType(StrokePreview));
    expect(updated.brush, BrushKind.chalkDry);
  });

  testWidgets('veneer 后端（复刻）：原生导航栏、分段控件与使用说明',
      (tester) async {
    await _openSettingsVeneer(tester);

    expect(find.byType(NativeNavigationBar), findsOneWidget);
    expect(find.byType(CupertinoNavigationBar), findsNothing);

    // 笔刷分段在 veneer 上没有 key，按标签文字点。
    final dry = find.text(BrushKind.chalkDry.label);
    await _scrollTo(tester, dry);
    await tester.tap(dry);
    await tester.pumpAndSettle();
    expect(loadMachineBrush(), BrushKind.chalkDry);
    expect(kv.read(kMachineBrushKey), 'chalk_dry');

    // 使用说明在「关于」分组：滚到该行再点。
    final guide = find.byKey(const Key('settings-guide'));
    await _scrollTo(tester, guide);
    await tester.tap(guide);
    await tester.pumpAndSettle();
    expect(find.textContaining('按想做的事找步骤即可'), findsOneWidget);

    await tester.tap(find.descendant(
        of: find.byType(GuidePage),
        matching: find.byIcon(CupertinoIcons.chevron_back)));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
  });

  testWidgets('veneer 后端：窄屏下输出上限分段换行，末档可选并落盘',
      (tester) async {
    AiConfig.save(
        const AiConfig(endpoint: 'https://x/v1', apiKey: '', model: 'm'));
    await _openSettingsVeneer(tester);
    final entry = find.byKey(const Key('settings-ai'));
    await _scrollTo(tester, entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();

    final title = find.text('输出上限');
    final lastOption = find.text('32K');
    await _scrollTo(tester, lastOption);

    expect(tester.takeException(), isNull);
    expect(tester.getTopLeft(lastOption).dy,
        greaterThan(tester.getBottomLeft(title).dy));
    await tester.tap(lastOption);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(AiConfig.load()?.maxOutputTokens, 32768);
  });

  testWidgets('设置页：外观默认跟随系统，可切到深色并落盘', (tester) async {
    kv.write(kAppearanceKey, '');
    loadAppearance();
    await _openSettings(tester);

    expect(find.text('外观'), findsOneWidget);
    expect(appearanceMode.value, AppearanceMode.system);

    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();

    expect(appearanceMode.value, AppearanceMode.dark);
    expect(kv.read(kAppearanceKey), 'dark');
  });

  testWidgets('设置页：黑板颜色可选传统四色并落盘', (tester) async {
    addTearDown(() {
      kv.write(kBoardToneKey, '');
      boardTone.value = BoardTone.inkGreen;
    });
    boardTone.value = BoardTone.inkGreen;
    await _openSettings(tester);

    expect(find.text('黑板'), findsOneWidget);
    for (final t in BoardTone.values) {
      expect(find.byKey(ValueKey('board-tone-${t.id}')), findsOneWidget);
    }

    await tester.tap(find.byKey(const ValueKey('board-tone-deep_green')));
    await tester.pumpAndSettle();
    expect(boardTone.value, BoardTone.deepGreen);
    expect(kv.read(kBoardToneKey), 'deep_green');

    await tester.tap(find.byKey(const ValueKey('board-tone-medium_gray')));
    await tester.pumpAndSettle();
    expect(boardTone.value, BoardTone.mediumGray);
    expect(kv.read(kBoardToneKey), 'medium_gray');
  });

  testWidgets('设置页：画布顶栏可独立选适配黑板 / 跟随外观并落盘', (tester) async {
    addTearDown(() {
      kv.write(kCanvasTopBarKey, '');
      canvasTopBarMode.value = CanvasTopBarMode.canvas;
    });
    saveCanvasTopBarMode(CanvasTopBarMode.canvas);
    await _openSettings(tester);

    expect(find.text('画布顶栏'), findsOneWidget);
    expect(find.byKey(const Key('topbar-canvas')), findsOneWidget);
    expect(find.byKey(const Key('topbar-appearance')), findsOneWidget);

    await tester.tap(find.byKey(const Key('topbar-appearance')));
    await tester.pumpAndSettle();
    expect(canvasTopBarMode.value, CanvasTopBarMode.appearance);
    expect(kv.read(kCanvasTopBarKey), 'appearance');

    await tester.tap(find.byKey(const Key('topbar-canvas')));
    await tester.pumpAndSettle();
    expect(canvasTopBarMode.value, CanvasTopBarMode.canvas);
    expect(kv.read(kCanvasTopBarKey), 'canvas');
  });

  testWidgets('设置页：JEV 路由端点可填可落盘；没 Token 就是未启用', (tester) async {
    addTearDown(() => JevConfig.save(
        const JevConfig(endpoint: '', token: '', model: '')));
    await _openSettings(tester);
    await _scrollTo(tester, find.byKey(const Key('settings-ai')));
    await tester.tap(find.byKey(const Key('settings-ai')));
    await tester.pumpAndSettle();
    expect(find.text('高级 · AI 配置'), findsOneWidget);

    final header = find.text('意图路由 · JEV（可选）');
    await _scrollTo(tester, header);
    await _scrollTo(tester, find.textContaining('未启用'));
    expect(JevConfig.load()?.isUsable, isNot(true));

    // 没填 Token 就点「测试连接」：直接说明原因，不发任何请求。
    final testButton = find.byKey(const Key('jev-test'));
    await _scrollTo(tester, testButton);
    await tester.tap(testButton);
    await tester.pumpAndSettle();
    expect(find.textContaining('请先填写 Token'), findsOneWidget);

    final token = find.widgetWithText(CupertinoFormRow, 'Token');
    await _scrollTo(tester, token);
    await tester.enterText(token, 'test-token');
    await tester.pump(const Duration(milliseconds: 600)); // 防抖落盘
    await tester.pumpAndSettle();

    // 密钥默认遮住；输入框右侧的小眼睛切换显示 / 隐藏（不单独占一行）。
    final semantics = tester.ensureSemantics();
    final eye = find.byKey(const Key('jev-token-eye'));
    expect(find.bySemanticsLabel('显示Token'), findsOneWidget);
    await tester.tap(eye);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('隐藏Token'), findsOneWidget);
    semantics.dispose();

    await _scrollTo(tester, find.textContaining('已启用'));
    final saved = JevConfig.load();
    expect(saved?.token, 'test-token');
    expect(saved?.isUsable, isTrue);
    // 端点 / 模型留空时用默认值。
    expect(saved?.endpoint, JevConfig.defaultEndpoint);
    expect(saved?.model, JevConfig.defaultModel);
  });

  testWidgets('设置页：描摹方式可选「自动」（默认）或显式档位，并落盘', (tester) async {
    kv.write('trace.mode', '');
    await _openSettings(tester);

    final auto = find.byKey(const Key('trace-pref-auto'));
    await _scrollTo(tester, auto);
    // 没存过 = 自动。
    expect(isAutoTraceMode(), isTrue);

    await tester.tap(find.byKey(const Key('trace-pref-sketch')));
    await tester.pumpAndSettle();
    expect(kv.read('trace.mode'), 'sketch');
    expect(isAutoTraceMode(), isFalse);

    await tester.tap(find.byKey(const Key('trace-pref-transcribe')));
    await tester.pumpAndSettle();
    expect(kv.read('trace.mode'), 'transcribe');

    await tester.tap(auto);
    await tester.pumpAndSettle();
    expect(kv.read('trace.mode'), 'auto');
    expect(isAutoTraceMode(), isTrue);
  });

  testWidgets('设置页：AI 配置不重复显示，密钥用小眼睛切换', (tester) async {
    AiConfig.save(const AiConfig(
        endpoint: 'https://example.test/v1', apiKey: 'k', model: 'm'));
    await _openSettings(tester);

    // 主设置只露一行入口；点进子页才是 AI 表单。
    final entry = find.byKey(const Key('settings-ai'));
    await _scrollTo(tester, entry);
    final entryTile = tester.widget<CupertinoListTile>(entry);
    expect(entryTile.subtitle, isNull, reason: '入口只保留单行标题，不再重复状态');
    expect(find.textContaining('已配置'), findsNothing);
    expect(find.text('未配置'), findsNothing);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text('高级 · AI 配置'), findsOneWidget);

    // 「显示密钥」不再独占一行；输入框右侧是眼睛按钮。
    expect(find.text('显示密钥'), findsNothing);
    final eye = find.byKey(const Key('ai-key-eye'));
    await _scrollTo(tester, eye);
    expect(eye, findsOneWidget);

    // 页脚不再复述端点与模型（它们就在上方输入框里）。
    expect(find.textContaining('已保存：'), findsNothing);
  });

  testWidgets('设置页：主设置收敛为日常四组，AI 与技术信息不在主列表', (tester) async {
    final prevAi = AiConfig.load();
    addTearDown(() => prevAi == null
        ? AiConfig.save(const AiConfig(endpoint: '', apiKey: '', model: ''))
        : AiConfig.save(prevAi));
    AiConfig.save(const AiConfig(endpoint: '', apiKey: '', model: ''));
    await _openSettings(tester);

    expect(find.text('外观'), findsOneWidget);
    expect(find.text('描摹与笔触'), findsOneWidget);
    expect(find.text('高级'), findsOneWidget);
    expect(find.text('关于'), findsOneWidget);
    expect(find.text('图片描摹模式'), findsNothing);
    expect(find.text('AI 配置 · 真实模型'), findsNothing);
    expect(find.text('意图路由 · JEV（可选）'), findsNothing);
    expect(find.text('端点'), findsNothing);
    expect(find.text('API Key'), findsNothing);
    expect(find.textContaining('perfect-freehand'), findsNothing);
    expect(find.textContaining('github.com'), findsNothing);
    // 描述性说明收进使用说明，主设置页不再重复。
    expect(find.textContaining('外观、描摹与笔触偏好'), findsNothing);
    expect(find.textContaining('设置只保存在本机'), findsNothing);
    expect(find.textContaining('画布始终是深色黑板'), findsNothing);
    expect(find.textContaining('说明见「使用说明」'), findsNothing);
    expect(find.textContaining('配置 AI 端点、模型、密钥'), findsNothing);

    // 版本与高级 AI 配置都是单行行，不显示副标题。
    final versionTile = tester.widget<CupertinoListTile>(find.ancestor(
      of: find.text('版本'),
      matching: find.byType(CupertinoListTile),
    ));
    expect(versionTile.subtitle, isNull);
    expect(find.text('粉笔黑板 v$appVersion'), findsNothing);
    expect(find.text('v$appVersion'), findsOneWidget);

    await _scrollTo(tester, find.byKey(const Key('settings-ai')));
    final aiTile = tester
        .widget<CupertinoListTile>(find.byKey(const Key('settings-ai')));
    expect(aiTile.subtitle, isNull);
    expect(find.text('未配置'), findsNothing);
  });

  testWidgets('设置页：AI 入口进入高级子页；技术信息进入开源许可子页',
      (tester) async {
    final prevAi = AiConfig.load();
    final prevJev = JevConfig.load();
    addTearDown(() {
      if (prevAi == null) {
        AiConfig.save(const AiConfig(endpoint: '', apiKey: '', model: ''));
      } else {
        AiConfig.save(prevAi);
      }
      if (prevJev == null) {
        JevConfig.save(
            const JevConfig(endpoint: '', token: '', model: ''));
      } else {
        JevConfig.save(prevJev);
      }
    });
    AiConfig.save(const AiConfig(
        endpoint: 'https://api.example.com/v1', apiKey: '', model: 'm'));
    await _openSettings(tester);

    final aiEntry = find.byKey(const Key('settings-ai'));
    await _scrollTo(tester, aiEntry);
    await tester.tap(aiEntry);
    await tester.pumpAndSettle();
    expect(find.text('高级 · AI 配置'), findsOneWidget);
    expect(find.text('AI 模型'), findsOneWidget);
    await _scrollTo(tester, find.text('输出上限'));
    expect(find.text('输出上限'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ai-settings-back')));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);

    final techEntry = find.byKey(const Key('settings-tech'));
    await tester.ensureVisible(techEntry);
    await tester.pumpAndSettle();
    await tester.tap(techEntry);
    await tester.pumpAndSettle();
    expect(find.text('开源许可与技术说明'), findsOneWidget);
    expect(find.textContaining('Make Me a Hanzi'), findsOneWidget);
    expect(find.textContaining('perfect-freehand'), findsOneWidget);
    expect(find.textContaining('github.com/polang208-alt/chalkboard'),
        findsOneWidget);
    expect(find.byKey(const Key('about-tech-source')), findsOneWidget);
    await tester.tap(find.byKey(const Key('about-tech-back')));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
  });

  testWidgets('大号字体（2.0×）：设置页整页滚动无溢出', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _openSettings(tester);
    expect(tester.takeException(), isNull);

    final position =
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    for (var i = 0; i < 30; i++) {
      if (position.pixels >= position.maxScrollExtent) break;
      position.jumpTo((position.pixels + 360)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble());
      await tester.pump();
      final error = tester.takeException();
      if (error != null) {
        fail('滚动到 ${position.pixels} 溢出：\n'
            '${error is FlutterError ? error.toStringDeep() : error}');
      }
    }
    expect(find.text('关于'), findsOneWidget);
  });

  testWidgets('大号字体（2.0×）：高级 AI 配置子页整页滚动无溢出', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _openSettings(tester);
    final entry = find.byKey(const Key('settings-ai'));
    await _scrollTo(tester, entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text('高级 · AI 配置'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final position =
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    for (var i = 0; i < 30; i++) {
      if (position.pixels >= position.maxScrollExtent) break;
      position.jumpTo((position.pixels + 320)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble());
      await tester.pump();
      final error = tester.takeException();
      if (error != null) {
        fail('滚动到 ${position.pixels} 溢出：\n'
            '${error is FlutterError ? error.toStringDeep() : error}');
      }
    }
    expect(find.text('意图路由 · JEV（可选）'), findsOneWidget);
  });

  testWidgets('大号字体（2.0×）：开源许可与技术说明子页滚动无溢出', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _openSettings(tester);
    final tech = find.byKey(const Key('settings-tech'));
    await tester.ensureVisible(tech);
    await tester.pumpAndSettle();
    await tester.tap(tech);
    await tester.pumpAndSettle();
    expect(find.text('开源许可与技术说明'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final position =
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    for (var i = 0; i < 10; i++) {
      if (position.pixels >= position.maxScrollExtent) break;
      position.jumpTo((position.pixels + 260)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble());
      await tester.pump();
      final error = tester.takeException();
      if (error != null) {
        fail('滚动到 ${position.pixels} 溢出：\n'
            '${error is FlutterError ? error.toStringDeep() : error}');
      }
    }
    expect(find.text('数据与隐私'), findsOneWidget);
  });
}
