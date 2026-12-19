import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/material.dart' show PageView;
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/infinite/infinite_view.dart';
import 'package:chalkboard_mvp/ui/board_page.dart';
import 'package:chalkboard_mvp/ui/compact_dock.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';

Future<void> _pumpHome(WidgetTester tester) {
  return _pumpIn(tester, StudioMode.paged);
}

Future<void> _pumpIn(WidgetTester tester, StudioMode mode) async {
  // 模式会持久化；每个用例显式指定，避免被上一个用例影响。
  saveStudioMode(mode);
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
  await tester.pump();
  // 启动后有一个 600ms 的 web 自动化延时；先让它跑完，避免测试收尾时报 pending timer。
  await tester.pump(const Duration(milliseconds: 700));
}

void main() {
  group('A · 紧凑工具坞', () {
    testWidgets('首帧只有一条工具坞；粉笔盒按需展开；板号在顶栏', (tester) async {
      await _pumpHome(tester);

      expect(find.byKey(const Key('dock-chalk')), findsOneWidget);
      expect(find.text('白50'), findsOneWidget);
      expect(find.textContaining('第 1 块'), findsOneWidget);
      expect(find.byKey(const Key('ai-fab')), findsOneWidget);
      // 七支粉笔默认收起，画布保持干净。
      expect(find.byKey(const Key('chalk-1')), findsNothing);

      await tester.tap(find.byKey(const Key('dock-chalk')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chalk-1')), findsOneWidget);
      final size = tester.getSize(find.byKey(const Key('chalk-1')));
      expect(size.width, greaterThanOrEqualTo(44));
      expect(size.height, greaterThanOrEqualTo(44));

      // 点画布空白收起粉笔盒。
      await tester.tapAt(const Offset(195, 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chalk-1')), findsNothing);
    });

    testWidgets('横屏：工具坞按内容收缩，不拉成整条', (tester) async {
      saveStudioMode(StudioMode.paged);
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));

      final dock = tester.getSize(find.byType(CompactDock));
      expect(dock.width, greaterThan(250)); // 内容仍在
      expect(dock.width, lessThan(420)); // 不再占满 844pt 的横屏
    });

    testWidgets('选粉笔：自动收起，工具坞标签更新', (tester) async {
      await _pumpHome(tester);

      await tester.tap(find.byKey(const Key('dock-chalk')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chalk-2')));
      await tester.pumpAndSettle();

      expect(find.text('白70'), findsOneWidget);
      expect(find.byKey(const Key('chalk-2')), findsNothing); // 选完即收起
    });

    testWidgets('板擦是独立工具，再点回到原粉笔', (tester) async {
      await _pumpHome(tester);

      await tester.tap(find.byKey(const Key('eraser')));
      await tester.pump();
      expect(find.text('板擦'), findsOneWidget);

      await tester.tap(find.byKey(const Key('eraser')));
      await tester.pump();
      expect(find.text('白50'), findsOneWidget);
    });
  });

  group('A · 显式专注', () {
    testWidgets('进入专注隐藏顶栏与工具坞，只留恢复把手；不会自动退出', (tester) async {
      await _pumpHome(tester);

      // 先展开粉笔盒，确认进入专注会把它一起收起。
      await tester.tap(find.byKey(const Key('dock-chalk')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chalk-1')), findsOneWidget);

      await tester.tap(find.byKey(const Key('focus-enter')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('top-title')), findsNothing);
      expect(find.byKey(const Key('dock-chalk')), findsNothing);
      expect(find.byKey(const Key('chalk-1')), findsNothing);
      expect(find.byKey(const Key('focus-exit')), findsOneWidget);

      // 无计时器：放 10 秒也不会自动恢复界面。
      await tester.pump(const Duration(seconds: 10));
      expect(find.byKey(const Key('focus-exit')), findsOneWidget);
      expect(find.byKey(const Key('top-title')), findsNothing);

      await tester.tap(find.byKey(const Key('focus-exit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('top-title')), findsOneWidget);
      expect(find.byKey(const Key('dock-chalk')), findsOneWidget);
      expect(find.byKey(const Key('focus-exit')), findsNothing);
    });

    testWidgets('专注中仍可书写和翻板', (tester) async {
      await _pumpHome(tester);
      await tester.tap(find.byKey(const Key('focus-enter')));
      await tester.pumpAndSettle();

      final g = await tester.startGesture(const Offset(195, 300));
      await g.moveBy(const Offset(60, 24));
      await g.up();
      await tester.pump();
      expect(tester.takeException(), isNull);

      final g1 = await tester.startGesture(const Offset(140, 300));
      final g2 = await tester.startGesture(const Offset(220, 340));
      await tester.pump(const Duration(milliseconds: 40));
      await g1.moveBy(const Offset(-90, 0));
      await g2.moveBy(const Offset(-90, 0));
      await tester.pump(const Duration(milliseconds: 40));
      await g1.up();
      await g2.up();
      await tester.pumpAndSettle();

      // 翻板成功（顶栏虽隐藏，仍在后台跟踪页码）。
      await tester.tap(find.byKey(const Key('focus-exit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('第 2 块'), findsOneWidget);
    });
  });

  group('A · 专注不跳板', () {
    int? currentPage(WidgetTester tester) =>
        tester.widget<PageView>(find.byType(PageView)).controller?.page?.round();

    testWidgets('进入/退出专注不跳回第一块', (tester) async {
      await _pumpHome(tester);

      // 双指翻到第 2 块。
      final g1 = await tester.startGesture(const Offset(140, 300));
      final g2 = await tester.startGesture(const Offset(220, 340));
      await tester.pump(const Duration(milliseconds: 40));
      await g1.moveBy(const Offset(-90, 0));
      await g2.moveBy(const Offset(-90, 0));
      await tester.pump(const Duration(milliseconds: 40));
      await g1.up();
      await g2.up();
      await tester.pumpAndSettle();
      expect(find.textContaining('第 2 块'), findsOneWidget);
      expect(currentPage(tester), 1);

      await tester.tap(find.byKey(const Key('focus-enter')));
      await tester.pumpAndSettle();
      expect(currentPage(tester), 1, reason: '进入专注不该跳回第一块');

      await tester.tap(find.byKey(const Key('focus-exit')));
      await tester.pumpAndSettle();
      expect(currentPage(tester), 1, reason: '退出专注不该跳回第一块');
      expect(find.textContaining('第 2 块'), findsOneWidget);
    });
  });

  group('A · 双指接管', () {
    testWidgets('无限画布：第一指先走了一段，第二指落下后两指一起走 → 弃笔转平移',
        (tester) async {
      await _pumpIn(tester, StudioMode.infinite);
      final engine = tester.widget<InfiniteView>(find.byType(InfiniteView)).engine;
      final pan0 = engine.camera.pan;
      final strokes0 = engine.doc.strokes.length;

      final g1 = await tester.startGesture(const Offset(140, 300));
      await g1.moveBy(const Offset(40, 0)); // 第一指先走一段：首笔已经 >16px
      await tester.pump();
      final g2 = await tester.startGesture(const Offset(220, 340));
      await tester.pump(const Duration(milliseconds: 40));
      await g1.moveBy(const Offset(-60, 0));
      await g2.moveBy(const Offset(-60, 0)); // 两指都动起来 → 接管（这次位移作基线）
      await tester.pump(const Duration(milliseconds: 40));
      await g1.moveBy(const Offset(-40, 0));
      await g2.moveBy(const Offset(-40, 0)); // 接管之后的位移才是平移
      await tester.pump(const Duration(milliseconds: 40));
      await g1.up();
      await g2.up();
      await tester.pumpAndSettle();

      expect(engine.doc.strokes.length, strokes0, reason: '不该留下笔画');
      expect(engine.camera.pan, isNot(pan0), reason: '应该平移');
    });

    testWidgets('板组：第一指先走了一段，第二指落下后两指一起走 → 弃笔转翻板',
        (tester) async {
      await _pumpHome(tester);

      final g1 = await tester.startGesture(const Offset(140, 300));
      await g1.moveBy(const Offset(40, 0)); // 第一指先走一段：首笔已经 >16px
      await tester.pump();
      final g2 = await tester.startGesture(const Offset(220, 340));
      await tester.pump(const Duration(milliseconds: 40));
      await g1.moveBy(const Offset(-60, 0));
      await g2.moveBy(const Offset(-60, 0)); // 两指都动起来 → 接管
      await tester.pump(const Duration(milliseconds: 40));
      await g1.moveBy(const Offset(-90, 0));
      await g2.moveBy(const Offset(-90, 0));
      await tester.pump(const Duration(milliseconds: 40));
      await g1.up();
      await g2.up();
      await tester.pumpAndSettle();

      expect(find.textContaining('第 2 块'), findsOneWidget);
      // 被接管的那一笔不该留下。
      final page = tester.widget<BoardPage>(find.byType(BoardPage).first);
      expect(page.engine.doc.strokes, isEmpty);
    });
  });

  group('A · 板与模式', () {
    testWidgets('顶栏标题打开 sheet，可切到无限画布', (tester) async {
      await _pumpHome(tester);

      await tester.tap(find.byKey(const Key('top-title')));
      await tester.pumpAndSettle();
      expect(find.text('黑板与模式'), findsOneWidget);
      expect(find.text('板组'), findsOneWidget);

      await tester.tap(find.text('无限画布').first);
      await tester.pumpAndSettle();

      expect(find.textContaining('%'), findsWidgets);
      expect(find.byKey(const Key('dock-chalk')), findsOneWidget);
    });

    testWidgets('双指横拖仍然翻板（没有破坏原有导航）', (tester) async {
      await _pumpHome(tester);

      final g1 = await tester.startGesture(const Offset(140, 300));
      final g2 = await tester.startGesture(const Offset(220, 340));
      await tester.pump(const Duration(milliseconds: 40));
      await g1.moveBy(const Offset(-90, 0));
      await g2.moveBy(const Offset(-90, 0));
      await tester.pump(const Duration(milliseconds: 40));
      await g1.up();
      await g2.up();
      await tester.pumpAndSettle();

      expect(find.textContaining('第 2 块'), findsOneWidget);
    });
  });

  group('A · 更多菜单', () {
    testWidgets('板书讲解实验从更多打开，返回不会改变当前板', (tester) async {
      await _pumpHome(tester);
      final board = tester.widget<BoardPage>(find.byType(BoardPage).first);
      final g = await tester.startGesture(const Offset(195, 300));
      await g.moveBy(const Offset(40, 10));
      await g.up();
      await tester.pump();
      final before = List.of(board.engine.doc.strokes);
      expect(before, isNotEmpty);

      await tester.tap(find.byKey(const Key('top-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('板书讲解实验'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('三角形面积为什么要除以 2？'), findsOneWidget);

      await tester.tap(find.byKey(const Key('lesson-result')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('lesson-back')));
      await tester.pumpAndSettle();
      expect(board.engine.doc.strokes, before);
      expect(find.textContaining('第 1 块'), findsOneWidget);
    });

    testWidgets('文档动作收进更多；清空先弹确认', (tester) async {
      await _pumpHome(tester);

      // 先画一笔，清空才会出现。
      final g = await tester.startGesture(const Offset(195, 300));
      await g.moveBy(const Offset(40, 10));
      await g.up();
      await tester.pump();

      await tester.tap(find.byKey(const Key('top-more')));
      await tester.pumpAndSettle();
      expect(find.text('分享当前板'), findsOneWidget);
      expect(find.text('照片描摹'), findsOneWidget);
      expect(find.text('设置'), findsOneWidget);
      expect(find.text('清空当前板'), findsOneWidget);

      await tester.tap(find.text('清空当前板'));
      // 动作表退场后才弹确认（两层 modal 叠在一起时后一层不可点）。
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('清空第 1 块黑板？'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);

      await tester.tap(find.text('清空当前板'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.text('清空第 1 块黑板？'), findsNothing);
    });

    testWidgets('标题打开同一个板与模式 sheet', (tester) async {
      await _pumpHome(tester);
      await tester.tap(find.byKey(const Key('top-title')));
      await tester.pumpAndSettle();
      expect(find.text('黑板与模式'), findsOneWidget);
    });
  });

  group('A · 手势助手（按住专注把手 + 画布触点）', () {
    testWidgets('板组：按住把手单指横拖 = 翻板；这次按压不退出专注', (tester) async {
      await _pumpHome(tester);
      await tester.tap(find.byKey(const Key('focus-enter')));
      await tester.pumpAndSettle();

      final handle = await tester
          .startGesture(tester.getCenter(find.byKey(const Key('focus-exit'))));
      await tester.pump();
      final drag = await tester.startGesture(const Offset(260, 300));
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await drag.moveBy(const Offset(-40, 0)); // 累计 -160 ≥ 96 → 翻一块
        await tester.pump();
      }
      await drag.up();
      await handle.up();
      await tester.pumpAndSettle();

      // 仍在专注：这次按压被画布消费，不算点击。
      expect(find.byKey(const Key('focus-exit')), findsOneWidget);
      expect(find.byKey(const Key('dock-chalk')), findsNothing);

      // 退出后看页码：已经翻到第 2 块。
      await tester.tap(find.byKey(const Key('focus-exit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('第 2 块'), findsOneWidget);
    });

    testWidgets('无限画布：按住把手单指拖 = 平移，不落笔、不退出专注', (tester) async {
      await _pumpHome(tester);
      await tester.tap(find.byKey(const Key('top-title')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('无限画布').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('focus-enter')));
      await tester.pumpAndSettle();

      final view = tester.widget<InfiniteView>(find.byType(InfiniteView));
      final before = view.engine.camera.toWorld(const Offset(195, 400));

      final handle = await tester
          .startGesture(tester.getCenter(find.byKey(const Key('focus-exit'))));
      await tester.pump();
      final drag = await tester.startGesture(const Offset(195, 300));
      await tester.pump();
      await drag.moveBy(const Offset(60, 40));
      await tester.pump();
      await drag.up();
      await handle.up();
      await tester.pumpAndSettle();

      expect(view.engine.camera.toWorld(const Offset(195, 400)), isNot(before),
          reason: '画布应该被平移');
      expect(view.engine.doc.strokes, isEmpty, reason: '助手导航不落笔');
      expect(find.byKey(const Key('focus-exit')), findsOneWidget);
    });

    testWidgets('AI 钮不再武装助手：按住它拖画布 = 正常书写', (tester) async {
      await _pumpHome(tester);

      final ai = await tester
          .startGesture(tester.getCenter(find.byKey(const Key('ai-fab'))));
      final drag = await tester.startGesture(const Offset(195, 300));
      await drag.moveBy(const Offset(40, 10));
      await tester.pump();
      await drag.up();
      await ai.up();
      await tester.pump();

      final doc = tester.widget<BoardPage>(find.byType(BoardPage).first).engine.doc;
      expect(doc.strokes, hasLength(1), reason: '画布上留下的是一笔粉笔');
      await tester.pumpAndSettle();
    });
  });
}
