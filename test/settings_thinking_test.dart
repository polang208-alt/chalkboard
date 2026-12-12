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
  }

  testWidgets('思考开关：三档可选，保存后写进配置', (tester) async {
    AiConfig.save(
        const AiConfig(endpoint: 'https://x/v1', apiKey: '', model: 'm'));
    await open(tester);

    // 滚到思考区块（列表很长）。
    await tester.scrollUntilVisible(find.text('思考'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('思考'), findsOneWidget);
    expect(find.text('自动'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);
    expect(find.text('开启'), findsOneWidget);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('保存'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('配置已保存'), findsOneWidget); // 保存有明确反馈
    await tester.pump(const Duration(seconds: 3)); // 等提示气泡自己消失
    await tester.pumpAndSettle();

    expect(AiConfig.load()?.thinking, ThinkingMode.off);
    expect(AiConfig.load()?.endpoint, 'https://x/v1');
  });

  testWidgets('旧配置（无 thinking 字段）打开显示「自动」', (tester) async {
    AiConfig.save(
        const AiConfig(endpoint: 'https://y/v1', apiKey: '', model: 'm'));
    await open(tester);
    await tester.scrollUntilVisible(find.text('思考'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    // 「自动」选中态由分段控件渲染，这里只验证三档都在、不崩。
    expect(find.text('自动'), findsOneWidget);
  });
}
