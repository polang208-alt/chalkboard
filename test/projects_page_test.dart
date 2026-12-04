import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/storage/project_record.dart';
import 'package:chalkboard_mvp/ui/pages/projects_page.dart';

ProjectMeta _meta(String id, String name,
    {DateTime? updatedAt, int boards = 3, int strokes = 28}) {
  final t = updatedAt ?? DateTime.now();
  return ProjectMeta(
      id: id, name: name, createdAt: t, updatedAt: t,
      boardCount: boards, strokeCount: strokes);
}

TrashedProject _trashed(String id, String name, {int daysAgo = 2}) =>
    TrashedProject(
        _meta(id, name, updatedAt: DateTime.now().subtract(Duration(days: 1))),
        DateTime.now().subtract(Duration(days: daysAgo)));

/// 把页面推到根路由之上（页面内部 pop 回根，避免测试里 pop 唯一路由）。
Future<void> _pumpPage(WidgetTester tester, ProjectsPage page) async {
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

void main() {
  testWidgets('渲染：名称/当前标记/计数；点非当前项目回调 onOpen 并返回',
      (tester) async {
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
          onCreate: (_) async => null,
          onRename: (_, __) async => null,
          onDuplicate: (_) async => null,
          onTrash: (_) async => false,
          onRestore: (_) async => false,
          onDestroy: (_) async => false,
        ));

    expect(find.text('项目 A'), findsOneWidget);
    expect(find.text('项目 B'), findsOneWidget);
    expect(find.text('当前'), findsOneWidget); // 项目 A 的标记
    expect(find.text('3 块板 · 28 笔 · 刚刚'), findsNWidgets(2));
    expect(find.text('最近删除'), findsOneWidget);

    await tester.tap(find.text('项目 B'));
    await tester.pumpAndSettle();
    expect(opened, ['b']);
    expect(find.text('go'), findsOneWidget); // 已 pop 回根
  });

  testWidgets('空状态', (tester) async {
    await _pumpPage(
        tester,
        ProjectsPage(
          multiProject: true,
          currentId: null,
          loadList: () async => const [],
          loadTrash: () async => const [],
          readThumb: (_) async => null,
          onOpen: (_) async => false,
          onCreate: (_) async => null,
          onRename: (_, __) async => null,
          onDuplicate: (_) async => null,
          onTrash: (_) async => false,
          onRestore: (_) async => false,
          onDestroy: (_) async => false,
        ));
    expect(find.text('还没有项目'), findsOneWidget);
    expect(find.text('轻点右上角 + 新建一块黑板'), findsOneWidget);
  });

  testWidgets('新建对话框：默认名可编辑，新建回调后返回画布', (tester) async {
    String? created;
    await _pumpPage(
        tester,
        ProjectsPage(
          multiProject: true,
          currentId: 'a',
          loadList: () async => [_meta('a', '项目 A')],
          loadTrash: () async => const [],
          readThumb: (_) async => null,
          onOpen: (_) async => true,
          onCreate: (name) async {
            created = name;
            return _meta('new', name);
          },
          onRename: (_, __) async => null,
          onDuplicate: (_) async => null,
          onTrash: (_) async => false,
          onRestore: (_) async => false,
          onDestroy: (_) async => false,
        ));

    await tester.tap(find.byIcon(CupertinoIcons.add));
    await tester.pumpAndSettle();
    expect(find.text('新建项目'), findsOneWidget);

    await tester.enterText(find.byType(CupertinoTextField), '课堂笔记');
    await tester.tap(find.text('新建'));
    await tester.pumpAndSettle();

    expect(created, '课堂笔记');
    expect(find.text('go'), findsOneWidget); // pop 回根
  });

  testWidgets('长按动作表：移入最近删除 → onTrash', (tester) async {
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
          onCreate: (_) async => null,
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

    await tester.longPress(find.text('项目 B'));
    await tester.pumpAndSettle();
    expect(find.text('重命名'), findsOneWidget); // 动作表出现

    await tester.tap(find.text('移入最近删除'));
    await tester.pumpAndSettle();
    expect(trashed, ['b']);
    expect(find.text('项目 B'), findsNothing); // 列表已刷新
  });

  testWidgets('web 单项目模式：无新建按钮、有提示、无回收站入口',
      (tester) async {
    await _pumpPage(
        tester,
        ProjectsPage(
          multiProject: false,
          currentId: 'web0',
          loadList: () async => [_meta('web0', '我的黑板')],
          loadTrash: () async => const [],
          readThumb: (_) async => null,
          onOpen: (_) async => true,
          onCreate: (_) async => null,
          onRename: (_, __) async => null,
          onDuplicate: (_) async => null,
          onTrash: (_) async => false,
          onRestore: (_) async => false,
          onDestroy: (_) async => false,
        ));
    expect(find.byIcon(CupertinoIcons.add), findsNothing);
    expect(find.text('最近删除'), findsNothing);
    expect(find.text('web 预览为单项目模式：内容自动保存在本浏览器。'),
        findsOneWidget);
    expect(find.text('我的黑板'), findsOneWidget);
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
            of: find.byType(CupertinoAlertDialog),
            matching: find.text('删除'))
        .last);
    await tester.pumpAndSettle();
    expect(destroyed, ['a']);
  });
}
