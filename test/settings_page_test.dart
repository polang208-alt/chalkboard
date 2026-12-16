import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalMaterialLocalizations, GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:veneer/veneer.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/ui/appearance.dart';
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

    // 这一节在长列表下方：先滚到可见，再点。
    await tester.scrollUntilVisible(find.text('AI 与描摹的笔刷'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('AI 与描摹的笔刷'), findsOneWidget);

    final dry = find.byKey(const ValueKey('machine-brush-chalk_dry'));
    await tester.ensureVisible(dry);
    await tester.pumpAndSettle();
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

    await tester.tap(find.byKey(const Key('settings-guide')));
    await tester.pumpAndSettle();
    expect(find.text('使用说明'), findsOneWidget);
    expect(find.textContaining('整图骨架化描摹'), findsOneWidget);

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
    await tester.scrollUntilVisible(dry, 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(dry);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.byType(StrokePreview), -300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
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
    await tester.scrollUntilVisible(dry, 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(dry);
    await tester.pumpAndSettle();
    expect(loadMachineBrush(), BrushKind.chalkDry);
    expect(kv.read(kMachineBrushKey), 'chalk_dry');

    // 导航栏按钮在 veneer 上由原生层绘制，没有 key：按图标找。
    await tester.tap(find.descendant(
        of: find.byType(SettingsPage),
        matching: find.byIcon(CupertinoIcons.question_circle)));
    await tester.pumpAndSettle();
    expect(find.textContaining('整图骨架化描摹'), findsOneWidget);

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

    final title = find.text('输出上限');
    final lastOption = find.text('32K');
    await tester.scrollUntilVisible(lastOption, 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();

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
}
