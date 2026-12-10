import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/board_event.dart';
import 'package:chalkboard_mvp/storage/project_record.dart';
import 'package:chalkboard_mvp/storage/project_repo.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';

/// 内存仓库：只实现启动/自动保存路径，避免 widget test 里碰真实磁盘/isolate。
class _FakeRepo implements ProjectRepo {
  @override
  bool get supportsJournal => false;

  @override
  Future<void> appendJournal(String id, List<JournalEntry> entries, ProjectMeta meta) async {}

  @override
  Future<List<JournalEntry>> readJournal(String id) async => const [];

  @override
  Future<void> clearJournal(String id) async {}

  final Map<String, ProjectRecord> records = {};
  int _seq = 0;

  @override
  Future<List<ProjectMeta>> listAll() async =>
      [for (final r in records.values) r.meta];

  @override
  Future<List<TrashedProject>> listTrashed() async => const [];

  @override
  Future<ProjectMeta> create(String name) async {
    final id = 'p${++_seq}';
    final now = DateTime.now();
    final rec = ProjectRecord(
      meta: ProjectMeta(
          id: id,
          name: name,
          createdAt: now,
          updatedAt: now,
          boardCount: 1,
          strokeCount: 0),
      boards: [const BoardData([])],
      infinite: const InfiniteData([], ui.Offset.zero, 1.0),
    );
    records[id] = rec;
    return rec.meta;
  }

  @override
  Future<void> save(ProjectRecord rec) async {
    records[rec.meta.id] = rec;
  }

  @override
  Future<ProjectRecord> load(String id) async {
    final r = records[id];
    if (r == null) throw ProjectStoreException('missing $id');
    return r;
  }

  @override
  Future<ProjectMeta> rename(String id, String name) async {
    final r = records[id]!;
    records[id] = r.copyWith(name: name);
    return records[id]!.meta;
  }

  @override
  Future<void> writeThumb(String id, List<int> pngBytes) async {}

  @override
  Future<Uint8List?> readThumb(String id) async => null;

  @override
  Future<void> trash(String id) async {}

  @override
  Future<void> restore(String id) async {}

  @override
  Future<void> destroy(String id) async {}

  @override
  Future<void> purgeExpired(
      {Duration retention = const Duration(days: 30), DateTime? now}) async {}
}

void main() {
  testWidgets('启动恢复完成前落笔：笔迹合并进项目并立刻保存，不被覆盖', (tester) async {
    final repo = _FakeRepo();
    ChalkboardHome.debugRepoOpener = () async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return repo;
    };
    addTearDown(() => ChalkboardHome.debugRepoOpener = null);

    saveStudioMode(StudioMode.paged);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
    await tester.pump(const Duration(milliseconds: 120)); // 仓库还没打开

    // 用户等不及，先在空板上画一笔。
    final g = await tester.startGesture(const Offset(120, 300));
    await g.moveTo(const Offset(170, 330));
    await g.moveTo(const Offset(230, 310));
    await g.up();
    await tester.pump(const Duration(milliseconds: 50));

    // 仓库就绪 → 恢复 → 应把刚才的笔迹合并进去并落盘。
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(repo.records, hasLength(1));
    final rec = repo.records.values.single;
    expect(rec.boards, hasLength(5));
    expect(rec.totalStrokes, greaterThan(0));
  });
}
