import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ui/board_page.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';

void main() {
  testWidgets('更多 → 画一张 → 逐笔写入当前板（不清空已有笔迹）',
      (tester) async {
    saveStudioMode(StudioMode.paged);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    BoardPage board() =>
        tester.widget<BoardPage>(find.byType(BoardPage).first);

    // 先由用户画一笔，验证涂鸦是追加而不是覆盖。
    final g = await tester.startGesture(const Offset(195, 300));
    await g.moveBy(const Offset(40, 10));
    await g.up();
    await tester.pump();
    final before = board().engine.doc.strokes.length;
    expect(before, greaterThan(0));

    await tester.tap(find.byKey(const Key('top-more')));
    await tester.pumpAndSettle();
    expect(find.text('画一张涂鸦'), findsOneWidget);

    await tester.tap(find.text('画一张涂鸦'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('画一张'), findsOneWidget);
    expect(find.byKey(const Key('doodle-draw')), findsOneWidget);

    await tester.tap(find.byKey(const Key('doodle-draw')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(board().engine.doc.strokes.length, greaterThan(before));
    expect(find.byKey(const Key('doodle-draw')), findsNothing);

    // 让状态提示定时器走完，避免测试收尾报 pending timer。
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('换一张：sheet 不关闭、替换刚画的那张，且仍是一次撤销',
      (tester) async {
    saveStudioMode(StudioMode.paged);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    BoardPage board() =>
        tester.widget<BoardPage>(find.byType(BoardPage).first);

    await tester.tap(find.byKey(const Key('top-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('画一张涂鸦'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    final before = board().engine.doc.strokes.length;
    await tester.tap(find.byKey(const Key('doodle-reroll')));
    // 写入管线每笔有一帧延时；sheet 不关闭时没有路由动画帮 pumpAndSettle 推进。
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doodle-draw')), findsOneWidget); // sheet 仍在
    final afterOne = board().engine.doc.strokes.length;
    expect(afterOne, greaterThan(before));

    // 再换一张：替换刚画的那组，笔画数不无限累加。
    await tester.tap(find.byKey(const Key('doodle-reroll')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    final afterTwo = board().engine.doc.strokes.length;
    expect(afterTwo, lessThan(afterOne * 2));

    // 整组作为一次撤销单元。
    board().engine.removeLastStroke();
    await tester.pump();
    expect(board().engine.doc.strokes.length, before);
    await tester.pump(const Duration(seconds: 31));

  });
}
