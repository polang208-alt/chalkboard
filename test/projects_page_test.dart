import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalMaterialLocalizations, GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:veneer/veneer.dart';
import 'package:chalkboard_mvp/storage/project_record.dart';
import 'package:chalkboard_mvp/ui/chrome/chrome.dart';
import 'package:chalkboard_mvp/ui/pages/projects_page.dart';

ProjectMeta _meta(String id, String name,
    {DateTime? updatedAt, int boards = 3, int strokes = 28}) {
  final t = updatedAt ?? DateTime.now();
  return ProjectMeta(
      id: id,
      name: name,
      createdAt: t,
      updatedAt: t,
      boardCount: boards,
      strokeCount: strokes);
}

TrashedProject _trashed(String id, String name, {int daysAgo = 2}) =>
    TrashedProject(
        _meta(id, name, updatedAt: DateTime.now().subtract(Duration(days: 1))),
        DateTime.now().subtract(Duration(days: daysAgo)));

/// 把页面推到根路由之上（页面内部 pop 回根，避免测试里 pop 唯一路由）。
Future<void> _pumpPage(WidgetTester tester, ProjectsPage page,
    {Size size = const Size(390, 844)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(CupertinoApp(
    home: Builder(
      builder: (ctx) => CupertinoButton(
        onPressed: () =>
            Navigator.push(ctx, CupertinoPageRoute(builder: (_) => page)),
        child: const Text('go'),
      ),
    ),
  ));
  await tester.tap(find.text('go'));
  await tester.pumpAndSettle();
}

/// veneer 后端（复刻）：同样的推入方式，外加 ChromeRoot 与两套本地化委托。
Future<void> _pumpVeneer(WidgetTester tester, Widget page) async {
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
          onPressed: () =>
              Navigator.push(ctx, CupertinoPageRoute(builder: (_) => page)),
          child: const Text('go'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('go'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('渲染：大标题/名称/当前标记/计数；点非当前项目回调 onOpen 并返回', (tester) async {
    final opened = <String>[];
    await _pumpPage(
        tester,
        ProjectsPage(
          multiProject: true,
          currentId: 'a',
          loadList: () async => [_meta('a', '项目 A'), _meta('b', '项目 B')],
          loadTrash: () async => const [],
          readThumb: (_) async => null,
          onOpen: (id) async {
            opened.add(id);
            return true;
          },
          onCreate: (_, __) async => null,
          onRename: (_, __) async => null,
          onDuplicate: (_) async => null,
          onTrash: (_) async => false,
          onRestore: (_) async => false,
          onDestroy: (_) async => false,
        ));

    // 大导航标题在 CupertinoSliverNavigationBar 的内部过渡中会渲染两份。
    expect(find.text('我的黑板'), findsWidgets);
    expect(find.text('2 块黑板 · 此设备'), findsOneWidget);
    expect(find.text('项目 A'), findsOneWidget);
    expect(find.text('项目 B'), findsOneWidget);
    expect(find.text('3 块板 · 刚刚'), findsNWidgets(2));
    expect(find.text('最近删除'), findsOneWidget);
    expect(find.text('新建黑板'), findsOneWidget);

    await tester.tap(find.text('项目 B'));
    await tester.pumpAndSettle();
    expect(opened, ['b']);
    expect(find.text('go'), findsOneWidget); // 已 pop 回根
  });

  testWidgets('空状态：小黑板插画 + 底部新建入口', (tester) async {
    await _pumpPage(
        tester,
        ProjectsPage(
          multiProject: true,
          currentId: null,
          loadList: () async => const [],
          loadTrash: () async => const [],
          readThumb: (_) async => null,
          onOpen: (_) async => false,
          onCreate: (_, __) async => null,
          onRename: (_, __) async => null,
          onDuplicate: (_) async => null,
          onTrash: (_) async => false,
          onRestore: (_) async => false,
          onDestroy: (_) async => false,
        ));
    expect(find.text('第一笔，从这里开始'), findsOneWidget);
    expect(find.textContaining('一块黑板，留给你的想法'), findsOneWidget);
    expect(find.text('最近删除'), findsNothing); // 空柜不显示回收站入口
    expect(find.byKey(const Key('new-board')), findsOneWidget);
  });

  testWidgets('底部新建：默认名可编辑，可选无限画布并返回画布', (tester) async {
    String? created;
    bool? createdInfinite;
    await _pumpPage(
        tester,
        ProjectsPage(
          multiProject: true,
          currentId: 'a',
          loadList: () async => [_meta('a', '项目 A')],
          loadTrash: () async => const [],
          readThumb: (_) async => null,
          onOpen: (_) async => true,
          onCreate: (name, infinite) async {
            created = name;
            createdInfinite = infinite;
            return _meta('new', name);
          },
          onRename: (_, __) async => null,
          onDuplicate: (_) async => null,
          onTrash: (_) async => false,
          onRestore: (_) async => false,
          onDestroy: (_) async => false,
        ));

    await tester.tap(find.byKey(const Key('new-board')));
    await tester.pumpAndSettle();
    expect(find.text('新建黑板'), findsNWidgets(2)); // 底部按钮 + 对话框标题

    await tester.enterText(find.byType(CupertinoTextField), '课堂笔记');
    await tester.tap(find.text('无限画布'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建'));
    await tester.pumpAndSettle();

    expect(created, '课堂笔记');
    expect(createdInfinite, isTrue);
    expect(find.text('go'), findsOneWidget); // pop 回根
  });

  testWidgets('重命名成功后有可见反馈', (tester) async {
    final renamed = <String>[];
    await _pumpPage(
        tester,
        ProjectsPage(
          multiProject: true,
          currentId: 'a',
          loadList: () async => [_meta('a', '项目 A')],
          loadTrash: () async => const [],
          readThumb: (_) async => null,
          onOpen: (_) async => true,
          onCreate: (_, __) async => null,
          onRename: (id, name) async {
            renamed.add(name);
            return _meta(id, name);
          },
          onDuplicate: (_) async => null,
          onTrash: (_) async => false,
          onRestore: (_) async => false,
          onDestroy: (_) async => false,
        ));

    await tester.longPress(find.text('项目 A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('重命名黑板'), findsOneWidget);

    await tester.enterText(find.byType(CupertinoTextField), '新名字');
    await tester.tap(find.text('存储'));
    await tester.pumpAndSettle();

    expect(renamed, ['新名字']);
    expect(find.byKey(const Key('project-notice')), findsOneWidget);
    expect(find.text('已重命名为「新名字」'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('横屏 + 大字号：重命名弹窗内容可滚动、空名称错误态不溢出', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pumpPage(
      tester,
      ProjectsPage(
        multiProject: true,
        currentId: 'a',
        loadList: () async => [_meta('a', '项目 A')],
        loadTrash: () async => const [],
        readThumb: (_) async => null,
        onOpen: (_) async => true,
        onCreate: (_, __) async => null,
        onRename: (_, __) async => null,
        onDuplicate: (_) async => null,
        onTrash: (_) async => false,
        onRestore: (_) async => false,
        onDestroy: (_) async => false,
      ),
      size: const Size(844, 420),
    );

    await tester.longPress(find.text('项目 A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('重命名黑板'), findsOneWidget);
    expect(find.byKey(const Key('rename-dialog-scroll')), findsOneWidget);

    final field = find.descendant(
        of: find.byType(CupertinoAlertDialog),
        matching: find.byType(CupertinoTextField));
    await tester.enterText(field, '');
    await tester.tap(find.text('存储'));
    await tester.pumpAndSettle();
    expect(find.text('名称不能为空'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('卡片菜单：移入最近删除 → onTrash', (tester) async {
    final trashed = <String>[];
    var list = [_meta('a', '项目 A'), _meta('b', '项目 B')];
    await _pumpPage(
        tester,
        ProjectsPage(
          multiProject: true,
          currentId: 'a',
          loadList: () async => list,
          loadTrash: () async => const [],
          readThumb: (_) async => null,
          onOpen: (_) async => true,
          onCreate: (_, __) async => null,
          onRename: (_, __) async => null,
          onDuplicate: (_) async => null,
          onTrash: (id) async {
            trashed.add(id);
            list = [list.first]; // 模拟删除后
            return true;
          },
          onRestore: (_) async => false,
          onDestroy: (_) async => false,
        ));

    // 长按卡片本身，或点卡片的 44pt 更多按钮，都到同一个动作表。
    await tester.longPress(find.text('项目 B'));
    await tester.pumpAndSettle();
    expect(find.text('重命名'), findsOneWidget); // 动作表出现

    await tester.tap(find.text('移入最近删除'));
    await tester.pumpAndSettle();
    expect(trashed, ['b']);
    expect(find.text('项目 B'), findsNothing); // 列表已刷新
  });

  testWidgets('导航栏没有菜单：「设置」只在画布的「更多」里', (tester) async {
    await _pumpPage(
        tester,
        ProjectsPage(
          multiProject: true,
          currentId: 'a',
          loadList: () async => [_meta('a', '项目 A')],
          loadTrash: () async => const [],
          readThumb: (_) async => null,
          onOpen: (_) async => true,
          onCreate: (_, __) async => null,
          onRename: (_, __) async => null,
          onDuplicate: (_) async => null,
          onTrash: (_) async => false,
          onRestore: (_) async => false,
          onDestroy: (_) async => false,
        ));

    expect(find.byKey(const Key('cabinet-menu')), findsNothing);
    // 「最近删除」只在列表里出现一次。
    expect(find.text('最近删除'), findsOneWidget);
  });

  testWidgets('web 单项目模式：无新建/回收站，有本机提示', (tester) async {
    await _pumpPage(
        tester,
        ProjectsPage(
          multiProject: false,
          currentId: 'web0',
          loadList: () async => [_meta('web0', '我的黑板')],
          loadTrash: () async => const [],
          readThumb: (_) async => null,
          onOpen: (_) async => true,
          onCreate: (_, __) async => null,
          onRename: (_, __) async => null,
          onDuplicate: (_) async => null,
          onTrash: (_) async => false,
          onRestore: (_) async => false,
          onDestroy: (_) async => false,
        ));
    expect(find.byKey(const Key('new-board')), findsNothing);
    expect(find.byKey(const Key('trash-row')), findsNothing);
    expect(find.text('web 预览为单项目模式：内容自动保存在本浏览器。'), findsOneWidget);
    expect(find.text('我的黑板'), findsWidgets); // 大标题（过渡期两份）+ 项目名
  });

  testWidgets('回收站页：条目渲染 + 恢复/彻底删除确认', (tester) async {
    final restored = <String>[];
    final destroyed = <String>[];
    await tester.pumpWidget(CupertinoApp(
      home: TrashPage(
        loadTrash: () async => [_trashed('a', '被删项目'), _trashed('b', '另一个')],
        onRestore: (id) async {
          restored.add(id);
          return true;
        },
        onDestroy: (id) async {
          destroyed.add(id);
          return true;
        },
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('被删项目'), findsOneWidget);
    expect(find.text('28 天后自动移除'), findsNWidgets(2));

    await tester.tap(find.text('恢复').first);
    await tester.pumpAndSettle();
    expect(restored, ['a']);

    await tester.tap(find.text('彻底删除').first);
    await tester.pumpAndSettle();
    expect(find.text('彻底删除？'), findsOneWidget); // 确认对话框
    await tester.tap(find
        .descendant(
            of: find.byType(CupertinoAlertDialog), matching: find.text('删除'))
        .last);
    await tester.pumpAndSettle();
    expect(destroyed, ['a']);
  });

  group('veneer 后端（复刻）', () {
    testWidgets('导航栏是原生导航栏，返回可用', (tester) async {
      await _pumpVeneer(
          tester,
          ProjectsPage(
            multiProject: true,
            currentId: 'a',
            loadList: () async => [_meta('a', '项目 A'), _meta('b', '项目 B')],
            loadTrash: () async => const [],
            readThumb: (_) async => null,
            onOpen: (_) async => true,
            onCreate: (_, __) async => null,
            onRename: (_, __) async => null,
            onDuplicate: (_) async => null,
            onTrash: (_) async => false,
            onRestore: (_) async => false,
            onDestroy: (_) async => false,
          ));

      expect(find.byType(NativeNavigationBar), findsOneWidget);
      expect(find.byType(CupertinoNavigationBar), findsNothing);
      expect(find.text('项目 A'), findsOneWidget);

      await tester.tap(find.byIcon(CupertinoIcons.chevron_back));
      await tester.pumpAndSettle();
      expect(find.text('go'), findsOneWidget);
    });

    testWidgets('卡片菜单：长按与「更多」都走抽象层菜单', (tester) async {
      final trashed = <String>[];
      var list = [_meta('a', '项目 A'), _meta('b', '项目 B')];
      await _pumpVeneer(
          tester,
          ProjectsPage(
            multiProject: true,
            currentId: 'a',
            loadList: () async => list,
            loadTrash: () async => const [],
            readThumb: (_) async => null,
            onOpen: (_) async => true,
            onCreate: (_, __) async => null,
            onRename: (_, __) async => null,
            onDuplicate: (_) async => null,
            onTrash: (id) async {
              trashed.add(id);
              list = list.where((m) => m.id != id).toList();
              return true;
            },
            onRestore: (_) async => false,
            onDestroy: (_) async => false,
          ));

      // 长按卡片：上下文菜单的复刻。
      await tester.longPress(find.text('项目 B'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移入最近删除'));
      await tester.pumpAndSettle();
      expect(trashed, ['b']);
      expect(find.text('项目 B'), findsNothing);

      // 点卡片右侧的「更多」：菜单锚点的复刻（锚点在子组件上盖了一层透明命中区）。
      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('project-a')),
          matching: find.byType(GlassShape)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移入最近删除'));
      await tester.pumpAndSettle();
      expect(trashed, ['b', 'a']);
      expect(find.text('项目 A'), findsNothing);
    });

    testWidgets('回收站页：彻底删除走抽象层警告框', (tester) async {
      final destroyed = <String>[];
      await _pumpVeneer(
          tester,
          TrashPage(
            loadTrash: () async => [_trashed('a', '被删项目')],
            onRestore: (_) async => true,
            onDestroy: (id) async {
              destroyed.add(id);
              return true;
            },
          ));

      expect(find.byType(NativeNavigationBar), findsOneWidget);
      await tester.tap(find.text('彻底删除'));
      await tester.pumpAndSettle();
      expect(find.text('彻底删除？'), findsOneWidget);
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(destroyed, ['a']);
    });
  });

  testWidgets('缩略图读取缓存：页面重建不重复读盘', (tester) async {
    var reads = 0;
    await _pumpPage(
        tester,
        ProjectsPage(
          multiProject: true,
          currentId: 'a',
          loadList: () async => [_meta('a', '项目 A'), _meta('b', '项目 B')],
          loadTrash: () async => const [],
          readThumb: (id) async {
            reads++;
            return null;
          },
          onOpen: (_) async => false,
          onCreate: (_, __) async => null,
          onRename: (_, __) async => null,
          onDuplicate: (_) async => null,
          onTrash: (_) async => false,
          onRestore: (_) async => false,
          onDestroy: (_) async => false,
        ));
    final initial = reads;
    expect(initial, greaterThan(0));
    // 强制重建：每个项目只应读一次盘（Future 已按 id 缓存，不再每次 build 重读+闪占位）
    tester.element(find.byType(ProjectsPage)).markNeedsBuild();
    await tester.pump();
    expect(reads, initial, reason: '重建不应重新读缩略图');
  });
}
