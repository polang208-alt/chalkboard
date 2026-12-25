import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ui/pages/guide_page.dart';

Future<void> _pumpGuide(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const CupertinoApp(home: GuidePage()));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('使用说明：任务导向分组，技术说明默认折叠', (tester) async {
    await _pumpGuide(tester);

    expect(find.text('打开就能写画'), findsOneWidget);
    expect(find.text('想画一张图 / 做黑板报'), findsOneWidget);
    expect(find.text('想描摹照片或画作'), findsOneWidget);
    expect(find.text('换外观、笔触和粉笔'), findsOneWidget);
    expect(find.text('连不上 AI 或结果不理想'), findsOneWidget);
    expect(find.textContaining('按想做的事找步骤即可'), findsOneWidget);

    // 技术术语不再堆在正文里；默认折叠。
    expect(find.textContaining('reasoning.enabled=false'), findsNothing);
    expect(find.textContaining('System One'), findsNothing);

    final toggle = find.byKey(const Key('guide-tech-toggle'));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    expect(find.textContaining('reasoning.enabled=false'), findsOneWidget);
    expect(find.textContaining('System One'), findsOneWidget);
    expect(find.textContaining('Make Me a Hanzi'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('使用说明：2.0× 字号整页滚动与展开技术说明无溢出', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pumpGuide(tester);
    expect(tester.takeException(), isNull);

    final position =
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    for (var i = 0; i < 30; i++) {
      if (position.pixels >= position.maxScrollExtent) break;
      position.jumpTo((position.pixels + 300)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble());
      await tester.pump();
      final error = tester.takeException();
      if (error != null) {
        fail('滚动到 ${position.pixels} 溢出：\n'
            '${error is FlutterError ? error.toStringDeep() : error}');
      }
    }

    final toggle = find.byKey(const Key('guide-tech-toggle'));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.textContaining('reasoning.enabled=false'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
