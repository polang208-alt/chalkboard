import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/storage/project_record.dart';
import 'package:chalkboard_mvp/ui/pages/guide_page.dart';
import 'package:chalkboard_mvp/ui/pages/intent_sheet.dart';
import 'package:chalkboard_mvp/ui/pages/projects_page.dart';
import 'package:chalkboard_mvp/ui/pages/settings_page.dart';

ProjectMeta _meta(String id, String name) {
  final t = DateTime.now();
  return ProjectMeta(
    id: id,
    name: name,
    createdAt: t,
    updatedAt: t,
    boardCount: 2,
    strokeCount: 8,
  );
}

void _useWideView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1024, 768);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('大屏（1024×768）：设置与使用说明内容居中、阅读宽度有上限', (tester) async {
    _useWideView(tester);

    await tester.pumpWidget(const CupertinoApp(home: SettingsPage()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.text('外观')).left, greaterThan(120));

    await tester.pumpWidget(const CupertinoApp(home: GuidePage()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.text('打开就能写画')).left, greaterThan(120));
  });

  testWidgets('大屏（1024×768）：我的黑板列表居中、阅读宽度有上限', (tester) async {
    _useWideView(tester);

    await tester.pumpWidget(CupertinoApp(
      home: ProjectsPage(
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
      ),
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final tile = tester.getRect(find.text('项目 A'));
    expect(tile.left, greaterThan(120));
    expect(tile.right, lessThan(1024 - 120));
  });

  testWidgets('大屏（1024×768）：AI 对话面板内容限宽，不拉成长行', (tester) async {
    _useWideView(tester);

    await tester.pumpWidget(CupertinoApp(
      home: IntentSheet(
        modelReady: true,
        modelHost: 'example.test',
        initialText: '画一只猫',
        onSubmit: (_, __, {required bool explicit, required bool needsBoard}) async {},
        onClose: () {},
      ),
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final input = tester.getRect(find.byKey(const Key('intent-input')));
    expect(input.left, greaterThan(120));
    expect(input.width, lessThanOrEqualTo(680));
    final header = tester.getRect(find.byKey(const Key('intent-close')));
    expect(header.right, lessThan(1024 - 120));
  });
}
