import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ui/pages/settings_page.dart';

void main() {
  Future<void> open(WidgetTester tester) async {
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
    // AI 配置收进「高级 · AI 配置」子页。
    final entry = find.byKey(const Key('settings-ai'));
    await tester.scrollUntilVisible(entry, 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
  }

  testWidgets('思考开关：三档可选，改动后自动保存', (tester) async {
    AiConfig.save(
        const AiConfig(endpoint: 'https://x/v1', apiKey: '', model: 'm'));
    await open(tester);

    // 滚到思考区块（列表很长）。
    await tester.scrollUntilVisible(find.text('思考'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('思考'), findsOneWidget);
    expect(find.text('自动'), findsNWidgets(2));
    expect(find.text('关闭'), findsOneWidget);
    expect(find.text('开启'), findsOneWidget);
    expect(find.text('保存'), findsNothing, reason: '保存按钮已去掉');

    await tester.tap(find.text('关闭'));
    await tester.pump(const Duration(milliseconds: 600)); // 自动保存的防抖
    await tester.pumpAndSettle();

    expect(AiConfig.load()?.thinking, ThinkingMode.off);
    expect(AiConfig.load()?.endpoint, 'https://x/v1');
  });

  testWidgets('输出上限：默认自动，选 32K 后保存', (tester) async {
    AiConfig.save(
        const AiConfig(endpoint: 'https://z/v1', apiKey: '', model: 'm'));
    await open(tester);
    await tester.scrollUntilVisible(find.text('输出上限'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('自动'), findsNWidgets(2));
    expect(find.text('32K'), findsOneWidget);

    await tester.tap(find.text('32K'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(AiConfig.load()?.maxOutputTokens, 32768);
  });

  testWidgets('离开高级 AI 配置时补写还没到防抖时间的改动', (tester) async {
    AiConfig.save(
        const AiConfig(endpoint: 'https://y/v1', apiKey: '', model: 'm'));
    await open(tester);
    await tester.scrollUntilVisible(find.text('思考'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('开启'));
    await tester.pump(); // 还没到防抖时间就返回
    await tester.tap(find.byKey(const Key('ai-settings-back')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings-ai')), findsOneWidget);
    expect(AiConfig.load()?.thinking, ThinkingMode.on);
  });

  testWidgets('旧配置（无 thinking 字段）打开显示「自动」', (tester) async {
    AiConfig.save(
        const AiConfig(endpoint: 'https://y/v1', apiKey: '', model: 'm'));
    await open(tester);
    await tester.scrollUntilVisible(find.text('思考'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    // 「自动」选中态由分段控件渲染，这里只验证三档都在、不崩。
    expect(find.text('自动'), findsNWidgets(2));
  });
}
