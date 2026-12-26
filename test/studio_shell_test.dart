import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/material.dart' show PageView;
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/infinite/infinite_view.dart';
import 'package:chalkboard_mvp/ui/board_page.dart';
import 'package:chalkboard_mvp/ui/compact_dock.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/pressable.dart';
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

    testWidgets('顶栏：我的黑板在左，设置、分享、更多并排在右', (tester) async {
      await _pumpHome(tester);

      final cabinet = tester.getCenter(find.byKey(const Key('top-cabinet')));
      final settings = tester.getCenter(find.byKey(const Key('top-settings')));
      final share = tester.getCenter(find.byKey(const Key('top-share')));
      final more = tester.getCenter(find.byKey(const Key('top-more')));
      expect(cabinet.dx, lessThan(195));
      expect(settings.dx, greaterThan(195));
      expect(share.dx, greaterThan(settings.dx));
      expect(more.dx, greaterThan(share.dx));
    });

    testWidgets('手绘一笔后撤销 / 重做立即可用', (tester) async {
      await _pumpHome(tester);

      bool enabled(String key) =>
          tester.widget<Pressable>(find.byKey(Key(key))).onTap != null;
      final doc =
          tester.widget<BoardPage>(find.byType(BoardPage).first).engine.doc;
      expect(enabled('undo'), isFalse);
      expect(enabled('redo'), isFalse);

      final g = await tester.startGesture(const Offset(195, 300));
      await g.moveBy(const Offset(40, 10));
      await g.up();
      await tester.pump();

      expect(doc.strokes, hasLength(1));
      expect(enabled('undo'), isTrue, reason: '手绘落笔后撤销就该亮起来');
      expect(enabled('redo'), isFalse);

      await tester.tap(find.byKey(const Key('undo')));
      await tester.pump();
      expect(doc.strokes, isEmpty);
      expect(enabled('undo'), isFalse);
      expect(enabled('redo'), isTrue);

      await tester.tap(find.byKey(const Key('redo')));
      await tester.pump();
      expect(doc.strokes, hasLength(1));
      expect(enabled('undo'), isTrue);
      expect(enabled('redo'), isFalse);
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

  group('A · 专注把手不挡落笔', () {
    BoardDocument docOf(WidgetTester tester) =>
        tester.widget<BoardPage>(find.byType(BoardPage).first).engine.doc;

    int? currentPage(WidgetTester tester) =>
        tester.widget<PageView>(find.byType(PageView)).controller?.page?.round();

    Future<void> enterFocus(WidgetTester tester) async {
      await _pumpHome(tester);
      await tester.tap(find.byKey(const Key('focus-enter')));
      await tester.pumpAndSettle();
    }

    testWidgets('把手在左下角；底部正中起笔正常落在画布上', (tester) async {
      await enterFocus(tester);

      final handle = tester.getRect(find.byKey(const Key('focus-exit')));
      expect(handle.right, lessThan(120), reason: '把手在左下角，不占底部正中');
      expect(handle.bottom, greaterThan(780));

      final doc = docOf(tester);
      final g = await tester.startGesture(const Offset(195, 800));
      await g.moveBy(const Offset(60, -30));
      await g.up();
      await tester.pump();

      expect(doc.strokes, hasLength(1));
      expect(find.byKey(const Key('focus-exit')), findsOneWidget,
          reason: '起笔不该误退出专注');
      expect(find.byKey(const Key('dock-chalk')), findsNothing);
    });

    testWidgets('从画布起笔、划过把手：一笔到底，不退出专注', (tester) async {
      await enterFocus(tester);

      final doc = docOf(tester);
      final handle = tester.getCenter(find.byKey(const Key('focus-exit')));
      final g = await tester.startGesture(const Offset(260, 500));
      await g.moveTo(handle);
      await g.moveBy(const Offset(20, -40));
      await g.up();
      await tester.pump();

      expect(doc.strokes, hasLength(1));
      expect(doc.strokes.single.points.length, greaterThan(2));
      expect(find.byKey(const Key('focus-exit')), findsOneWidget);
    });

    testWidgets('在把手上拖动：不落笔、不退出（只有轻点才退出）', (tester) async {
      await enterFocus(tester);

      final doc = docOf(tester);
      final g = await tester
          .startGesture(tester.getCenter(find.byKey(const Key('focus-exit'))));
      await g.moveBy(const Offset(40, -10));
      await g.up();
      await tester.pump();

      expect(doc.strokes, isEmpty);
      expect(find.byKey(const Key('focus-exit')), findsOneWidget);
    });

    testWidgets('书写中碰到把手：不退出、不武装助手，笔画照常完成', (tester) async {
      await enterFocus(tester);

      final doc = docOf(tester);
      final stroke = await tester.startGesture(const Offset(120, 400));
      await stroke.moveBy(const Offset(20, 0)); // 已经落笔
      await tester.pump();
      // 另一根手指（多半是手掌）按在把手上。
      final palm = await tester
          .startGesture(tester.getCenter(find.byKey(const Key('focus-exit'))));
      await tester.pump();
      await stroke.moveBy(const Offset(30, 10));
      await stroke.up();
      await palm.up();
      await tester.pump();

      expect(doc.strokes, hasLength(1));
      expect(find.byKey(const Key('focus-exit')), findsOneWidget,
          reason: '书写中碰到把手不该退出');
    });

    testWidgets('松开把手后，拖到一半的手指既不导航也不落笔', (tester) async {
      await enterFocus(tester);

      final doc = docOf(tester);
      final handle = await tester
          .startGesture(tester.getCenter(find.byKey(const Key('focus-exit'))));
      await tester.pump();
      final drag = await tester.startGesture(const Offset(260, 300));
      await tester.pump();
      await drag.moveBy(const Offset(-40, 0)); // 还没到 96 的翻板阈值
      await tester.pump();
      await handle.up(); // 先松把手：助手解除
      await tester.pump();
      await drag.moveBy(const Offset(-120, 0)); // 继续拖：不再翻板
      await drag.up();
      await tester.pumpAndSettle();

      expect(currentPage(tester), 0);
      expect(doc.strokes, isEmpty);
      expect(find.byKey(const Key('focus-exit')), findsOneWidget);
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
      expect(find.text('板与模式'), findsOneWidget);
      expect(find.text('板组'), findsOneWidget);

      await tester.tap(find.text('无限画布').first);
      await tester.pumpAndSettle();

      expect(find.textContaining('%'), findsWidgets);
      expect(find.byKey(const Key('dock-chalk')), findsOneWidget);
    });

    testWidgets('无限画布切回板组：当前板立即可写，笔迹不会落到别的板', (tester) async {
      await _pumpHome(tester);
      // 先翻到第 2 块（让 _page 与 PageView 的默认 initialPage 形成差异）。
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

      // 切到无限画布，再切回板组。
      await tester.tap(find.byKey(const Key('top-title')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('无限画布').first);
      await tester.pumpAndSettle();
      expect(find.byType(InfiniteView), findsOneWidget);

      await tester.tap(find.byKey(const Key('top-title')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('板组').first);
      await tester.pumpAndSettle();
      expect(find.byType(PageView), findsOneWidget);
      expect(find.textContaining('第 2 块'), findsOneWidget,
          reason: '切回板组应停在原来的第 2 块');

      // 在当前可见板上写一笔：必须落在可见板，而不是没人看的第 1 块。
      final boards = tester
          .widgetList<BoardPage>(find.byType(BoardPage))
          .map((b) => b.engine)
          .toList();
      final before = [for (final e in boards) e.doc.strokes.length];
      final g = await tester.startGesture(const Offset(195, 300));
      await g.moveBy(const Offset(60, 12));
      await g.moveBy(const Offset(30, -8));
      await g.up();
      await tester.pump();
      final after = [for (final e in boards) e.doc.strokes.length];
      final visible =
          tester.widget<BoardPage>(find.byType(BoardPage).first).engine;
      expect(visible.doc.strokes.length, before[boards.indexOf(visible)] + 1,
          reason: '切回板组后第一笔应落在当前可见板');
      expect(after.reduce((a, b) => a + b) - before.reduce((a, b) => a + b), 1,
          reason: '只应新增一笔，且落在正确板上');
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
    testWidgets('板书讲解实验默认不进产品入口，设置/分享不再重复收进更多', (tester) async {
      await _pumpHome(tester);

      await tester.tap(find.byKey(const Key('top-more')));
      await tester.pumpAndSettle();
      expect(find.text('板书讲解实验'), findsNothing);
      expect(find.text('使用说明'), findsOneWidget);
      expect(find.text('设置'), findsNothing);
      expect(find.text('分享当前板'), findsNothing);
    });

    testWidgets('使用说明可从画布「更多」直达并返回画布', (tester) async {
      await _pumpHome(tester);
      await tester.tap(find.byKey(const Key('top-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('使用说明'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('使用说明'), findsOneWidget);
      expect(find.textContaining('按想做的事找步骤即可'), findsOneWidget);
      await tester.tap(find.byKey(const Key('guide-back')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('top-more')), findsOneWidget);
    });

    testWidgets('顶栏右侧：设置按钮直达设置页', (tester) async {
      await _pumpHome(tester);
      await tester.tap(find.byKey(const Key('top-settings')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings-back')), findsOneWidget);
      expect(find.text('外观'), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings-back')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('top-settings')), findsOneWidget);
    });

    testWidgets('顶栏右侧：分享按钮直接弹出分享菜单', (tester) async {
      await _pumpHome(tester);
      await tester.tap(find.byKey(const Key('top-share')));
      await tester.pumpAndSettle();
      expect(find.text('分享这块板'), findsOneWidget);
      expect(find.text('分享透明背景 PNG（当前板）'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('分享这块板'), findsNothing);
    });

    testWidgets('Cupertino 兜底：画布导航图标动作带读屏标签', (tester) async {
      await _pumpHome(tester);
      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel('打开我的黑板'), findsOneWidget);
      expect(find.bySemanticsLabel('设置'), findsOneWidget);
      expect(find.bySemanticsLabel('分享当前板'), findsOneWidget);
      expect(find.bySemanticsLabel('更多黑板操作'), findsOneWidget);
      semantics.dispose();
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
      expect(find.text('分享当前板'), findsNothing);
      expect(find.text('照片描摹'), findsOneWidget);
      expect(find.text('设置'), findsNothing);
      expect(find.text('清空当前板'), findsOneWidget);

      await tester.tap(find.text('清空当前板'));
      // 动作表退场后才弹确认（两层 modal 叠在一起时后一层不可点）。
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('清空第 1 块板？'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);

      await tester.tap(find.text('清空当前板'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.text('清空第 1 块板？'), findsNothing);
    });

    testWidgets('标题打开同一个板与模式 sheet', (tester) async {
      await _pumpHome(tester);
      await tester.tap(find.byKey(const Key('top-title')));
      await tester.pumpAndSettle();
      expect(find.text('板与模式'), findsOneWidget);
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
