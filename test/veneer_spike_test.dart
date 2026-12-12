// 工作包 0 尖刺的冒烟测试：宿主 VM 上走 veneer 的 Flutter 复刻路径
// （也就是 Android / iOS 15–25 的样子），原生路径要靠 Mac 真机验证。
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalMaterialLocalizations, GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ui/veneer_spike/veneer_spike_page.dart';

void main() {
  testWidgets('尖刺页（复刻路径）渲染、点按/长按、Flutter 面板往返', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 与 main.dart 相同的本地化委托（复刻的搜索框需要 MaterialLocalizations）。
    await tester.pumpWidget(const CupertinoApp(
      localizationsDelegates: [
        GlobalCupertinoLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: VeneerSpikePage(),
    ));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    expect(find.text('veneer 尖刺'), findsOneWidget);
    expect(find.textContaining('Flutter 复刻'), findsOneWidget);

    // 工具坞里的 AI：点按与长按都留在 Flutter 手里。
    await tester.tap(find.byKey(const Key('spike-ai')));
    await tester.pump();
    expect(find.textContaining('AI 点按 1'), findsOneWidget);
    await tester.longPress(find.byKey(const Key('spike-ai')));
    await tester.pump();
    expect(find.textContaining('点按 1 · 长按 1'), findsOneWidget);

    // 面板按钮在工具坞下面：先把列表滚上去再点。
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pump();
    await tester.tap(find.byKey(const Key('spike-flutter-sheet')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('面板内容'), findsOneWidget);
    expect(find.text('同一引擎（Flutter 面板）'), findsOneWidget);

    // 面板向主 app 发 request：同一引擎里直接回调。
    await tester.tap(find.text('向主 app 请求 ping'));
    await tester.pump();
    expect(find.text('回复：pong from app'), findsOneWidget);

    await tester.tap(find.byKey(const Key('spike-sheet-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('Flutter 面板结果：ok'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
