import 'dart:async';
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/document/camera.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/session/project_session.dart';
import 'package:chalkboard_mvp/document/board_event.dart';
import 'package:chalkboard_mvp/storage/project_record.dart';
import 'package:chalkboard_mvp/storage/project_repo.dart';

/// 内存仓库：可注入失败（第 N 次 save 抛异常）供重试路径测试。
class FakeRepo implements ProjectRepo {
  @override
  bool get supportsJournal => false;

  @override
  Future<void> appendJournal(String id, List<JournalEntry> entries, ProjectMeta meta) async {}

  @override
  Future<List<JournalEntry>> readJournal(String id) async => const [];

  @override
  Future<void> clearJournal(String id) async {}

  final Map<String, ProjectRecord> store = {};
  final List<String> order = [];
  int saveCount = 0;
  int saveInFlight = 0;
  int failSaveAt = -1; // 1-based：第几次 save 抛异常

  @override
  Future<ProjectMeta> create(String name) async {
    final now = DateTime.now();
    final rec = ProjectRecord(
      meta: ProjectMeta(
          id: 'p${store.length}_test',
          name: name,
          createdAt: now,
          updatedAt: now,
          boardCount: 1,
          strokeCount: 0),
      boards: [const BoardData([])],
      infinite: const InfiniteData([], ui.Offset.zero, 1.0),
    );
    store[rec.meta.id] = rec;
    order.add(rec.meta.id);
    return rec.meta;
  }

  @override
  Future<void> save(ProjectRecord rec) async {
    saveCount++;
    saveInFlight++;
    if (saveCount == failSaveAt) {
      saveInFlight--;
      throw StateError('injected failure #$saveCount');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
    store[rec.meta.id] = rec;
    saveInFlight--;
  }

  @override
  Future<ProjectRecord> load(String id) async {
    final rec = store[id];
    if (rec == null) throw ProjectStoreException('missing $id');
    return rec;
  }

  @override
  Future<List<ProjectMeta>> listAll() async {
    final list = [for (final r in store.values) r.meta];
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  @override
  Future<List<TrashedProject>> listTrashed() async => const [];

  @override
  Future<ProjectMeta> rename(String id, String name) async =>
      (await load(id)).meta.copyWith(name: name);

  @override
  Future<void> trash(String id) async {}

  @override
  Future<void> restore(String id) async {}

  @override
  Future<void> destroy(String id) async => store.remove(id);

  @override
  Future<void> purgeExpired({Duration? retention, DateTime? now}) async {}

  @override
  Future<void> writeThumb(String id, List<int> pngBytes) async {}

  @override
  Future<Uint8List?> readThumb(String id) async => null;
}

/// 支持 journal 的仓库：记录每次 appendJournal 收到的条目。
class JournalRepo extends FakeRepo {
  @override
  bool get supportsJournal => true;

  final List<List<JournalEntry>> appends = [];

  @override
  Future<void> appendJournal(
      String id, List<JournalEntry> entries, ProjectMeta meta) async {
    appends.add(List<JournalEntry>.of(entries));
  }
}

Stroke chalkStroke(double x0, double y0) => Stroke(
    const StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7),
    [
      StrokePoint(ui.Offset(x0, y0), .5),
      StrokePoint(ui.Offset(x0 + 40, y0), .6)
    ],
    true);

/// 可在 save 中途挂起的仓库：验证「落盘 await 期间的新编辑」不被丢掉。
class BlockingRepo extends FakeRepo {
  Completer<void>? gate;

  @override
  Future<void> save(ProjectRecord rec) async {
    final g = gate;
    if (g != null) {
      gate = null;
      await g.future;
    }
    await super.save(rec);
  }
}

Future<void> _waitUntil(bool Function() cond) async {
  final sw = Stopwatch()..start();
  while (!cond() && sw.elapsedMilliseconds < 1000) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  test('文档变化 → 去抖后自动落盘（含提交笔，不含进行中 active）', () async {
    final repo = FakeRepo();
    final s =
        ProjectSession(repo, autosaveDelay: const Duration(milliseconds: 40));
    final d = BoardDocument();
    final cam = CanvasCamera();
    final rec = await s.bootstrap(newBoardCount: 1);
    expect(rec, isNotNull);
    s.watch(boards: [d], infinite: d, camera: cam);

    d.beginStroke(const ui.Offset(10, 10), .5,
        const StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7),
        simulatedPressure: true);
    d.extendStroke(const ui.Offset(50, 10), .6);
    d.endStroke(); // 提交 → dirty
    // 进行中的另一笔（未提交）不应入盘
    d.beginStroke(const ui.Offset(99, 99), .5,
        const StrokeStyle(color: ui.Color(0xFFEBD65A), size: 5),
        simulatedPressure: true);

    await Future<void>.delayed(const Duration(milliseconds: 120));
    final saved = repo.store[s.currentId]!;
    expect(saved.boards.first.strokes.length, 1);
    expect(saved.boards.first.strokes.first.points.first.pos.dx, 10);
    expect(saved.infinite!.strokes.length, 1);
    s.dispose();
  });

  test('捕获：页码/相机/多板全量', () {
    final repo = FakeRepo();
    final s = ProjectSession(repo);
    final d0 = BoardDocument()..restoreStrokes([chalkStroke(1, 1)]);
    final d1 = BoardDocument()..restoreStrokes([chalkStroke(2, 2)]);
    final cam = CanvasCamera();
    cam.restore(const ui.Offset(-100, 200), 0.5);
    s.watch(boards: [d0, d1], infinite: d1, camera: cam);
    s.onPageChanged(1);
    final cap = s.capture();
    expect(cap.boards.length, 2);
    expect(cap.page, 1);
    expect(cap.infinite!.pan, const ui.Offset(-100, 200));
    expect(cap.infinite!.scale, 0.5);
    expect(cap.meta.boardCount, 2);
    expect(cap.totalStrokes, 3);
    s.dispose();
  });

  test('持续变化封顶：不等到空闲也落盘（maxWait 强制）', () async {
    final repo = FakeRepo();
    final s = ProjectSession(repo,
        autosaveDelay: const Duration(milliseconds: 200),
        maxWait: const Duration(milliseconds: 100));
    final d = BoardDocument();
    await s.bootstrap();
    s.watch(boards: [d], infinite: d);
    // 每 50ms 一次变化，连续 400ms —— 去抖永不空闲
    for (var i = 0; i < 8; i++) {
      _strokeAt(d, 10.0 + i);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(repo.saveCount, greaterThan(0)); // 100ms 封顶已触发
    s.dispose();
  });

  test('flush 串行：不并发写盘；页面翻动也算编辑', () async {
    final repo = FakeRepo();
    final s = ProjectSession(repo);
    final d = BoardDocument();
    await s.bootstrap();
    s.watch(boards: [d], infinite: d);
    _strokeAt(d, 5);
    s.onPageChanged(1);
    final before = repo.saveCount; // bootstrap 已存 1 次
    final f1 = s.flush();
    final f2 = s.flush();
    await Future.wait([f1, f2]);
    expect(repo.saveInFlight, 0); // 无残留并发
    expect(repo.saveCount, before + 1); // 只有这一次自动保存（第二次 flush 不脏）
    final saved = repo.store[s.currentId]!;
    expect(saved.page, 1);
    s.dispose();
  });

  test('保存失败保留脏标记 → 下次变化重试成功', () async {
    // failSaveAt=2：#1 是 bootstrap 的建库保存（须成功），
    // #2 是首次自动保存（注入失败），#3 重试成功。
    final repo = FakeRepo()..failSaveAt = 2;
    final s =
        ProjectSession(repo, autosaveDelay: const Duration(milliseconds: 30));
    final d = BoardDocument();
    await s.bootstrap();
    s.watch(boards: [d], infinite: d);
    _strokeAt(d, 5);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(repo.saveCount, 2); // 失败了一次
    expect(repo.store[s.currentId]!.boards.first.strokes, isEmpty);
    _strokeAt(d, 7); // 再编辑 → 重试
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(repo.saveCount, 3);
    expect(repo.store[s.currentId]!.boards.first.strokes.length, 2);
    s.dispose();
  });

  test('bootstrap：空仓库 → 新建 newBoardCount 块空板并落盘', () async {
    final repo = FakeRepo();
    final s = ProjectSession(repo);
    final rec = await s.bootstrap(newBoardCount: 5);
    expect(rec!.boards.length, 5);
    expect(repo.store[rec.meta.id]!.boards.length, 5);
    s.dispose();
  });

  test('bootstrap：lastId 优先；lastId 失效 → 最近项目', () async {
    final repo = FakeRepo();
    final a = await repo.create('a');
    await Future<void>.delayed(const Duration(milliseconds: 2));
    final b = await repo.create('b');
    final s = ProjectSession(repo);
    final rec = await s.bootstrap(lastId: a.id);
    expect(rec!.meta.id, a.id);
    final s2 = ProjectSession(repo);
    final rec2 = await s2.bootstrap(lastId: 'ghost');
    expect(rec2!.meta.id, b.id); // listAll 取最新
    s.dispose();
    s2.dispose();
  });

  test('createProject：boardCount 块空板且不切换', () async {
    final repo = FakeRepo();
    final seed = await repo.create('seed');
    final s = ProjectSession(repo);
    await s.bootstrap(lastId: seed.id);
    final rec = await s.createProject('新项目', boardCount: 7);
    expect(rec!.boards.length, 7);
    expect(rec.boards.every((b) => b.strokes.isEmpty), isTrue);
    expect(s.currentId, seed.id); // 未切换
    s.dispose();
  });

  test('switchTo：flush 旧项目 → 载入新；失败不变', () async {
    final repo = FakeRepo();
    final a = await repo.create('a');
    final b = await repo.create('b');
    final s = ProjectSession(repo);
    await s.bootstrap(lastId: a.id);
    final d = BoardDocument();
    s.watch(boards: [d], infinite: d);
    _strokeAt(d, 5); // 在 a 上留一笔（脏）
    final rec = await s.switchTo(b.id);
    expect(rec!.meta.id, b.id);
    expect(s.currentId, b.id);
    // 切换前已 flush：a 的落盘包含那笔
    final savedA = await repo.load(a.id);
    expect(savedA.boards.first.strokes.length, 1);
    // 不存在 → null 且当前不变
    final bad = await s.switchTo('ghost');
    expect(bad, isNull);
    expect(s.currentId, b.id);
    s.dispose();
  });

  test('switchTo：当前项目落盘失败 → 不切换（返回 null，不丢旧项目编辑）', () async {
    final repo = FakeRepo();
    final a = await repo.create('a');
    final b = await repo.create('b');
    final s = ProjectSession(repo,
        retryDelay: const Duration(milliseconds: 2000));
    await s.bootstrap(lastId: a.id);
    final d = BoardDocument();
    s.watch(boards: [d], infinite: d);
    _strokeAt(d, 5);
    repo.failSaveAt = repo.saveCount + 1; // 下一次 save 注入失败
    final rec = await s.switchTo(b.id);
    expect(rec, isNull);
    expect(s.currentId, a.id, reason: '旧项目还没存好，不能切走');
    s.dispose();
  });

  test('watch 清掉未落盘的待写事件时标脏：下一次 flush 写全量快照', () async {
    final repo = FakeRepo();
    final s = ProjectSession(repo,
        autosaveDelay: const Duration(milliseconds: 40),
        retryDelay: const Duration(milliseconds: 40));
    final d = BoardDocument();
    final rec = await s.bootstrap(newBoardCount: 1);
    s.watch(boards: [d]);
    _strokeAt(d, 5);
    expect(await s.flush(), isTrue);
    // 再落一笔，并让这次落盘失败：事件被 drain 进 pendingJournal 等重试
    _strokeAt(d, 7);
    repo.failSaveAt = repo.saveCount + 1;
    expect(await s.flush(), isFalse);
    expect(repo.store[s.currentId]!.boards.first.strokes.length, 1);
    // adopt 会清掉 dirty —— 此时 pendingJournal 仍有未落盘事件
    s.adopt(rec!);
    // 结构变化重新 watch：pendingJournal 被清空，但必须同时标脏
    s.watch(boards: [d, BoardDocument()]);
    expect(await s.flush(), isTrue);
    final saved = repo.store[s.currentId]!;
    expect(saved.boards.first.strokes.length, 2,
        reason: 'watch 丢弃的待写事件必须靠下一次全量快照补回');
    s.dispose();
  });

  test('模式是项目数据：capture 带 infiniteMode，切换后跟着变', () {
    final s = ProjectSession(FakeRepo());
    final d = BoardDocument();
    s.watch(
        boards: [d], infinite: d, camera: CanvasCamera(), infiniteMode: true);
    expect(s.capture().infiniteMode, isTrue);
    s.onModeChanged(false);
    expect(s.capture().infiniteMode, isFalse);
    s.dispose();
  });

  test('onSaved：自动保存成功后回调', () async {
    final repo = FakeRepo();
    final s =
        ProjectSession(repo, autosaveDelay: const Duration(milliseconds: 40));
    final saved = <String>[];
    s.onSaved = (rec) => saved.add(rec.meta.id);
    final d = BoardDocument();
    await s.bootstrap();
    s.watch(boards: [d], infinite: d);
    _strokeAt(d, 5);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(saved, [s.currentId]);
    s.dispose();
  });

  test('journal 落盘不重复追加同一条事件', () async {
    final repo = JournalRepo();
    final s = ProjectSession(repo);
    final d = BoardDocument();
    await s.bootstrap(newBoardCount: 1);
    s.watch(boards: [d]);

    void stroke(double x) {
      d.beginStroke(ui.Offset(x, 10), .5,
          const StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7),
          simulatedPressure: true);
      d.extendStroke(ui.Offset(x + 20, 10), .5);
      d.endStroke();
    }

    stroke(1);
    await s.flush(); // watch 后首次：全量快照（compact），不写 journal
    expect(repo.appends, isEmpty);

    stroke(2);
    await s.flush(); // journal #1
    stroke(3);
    await s.flush(); // journal #2

    expect(repo.appends, hasLength(2));
    expect(repo.appends[0], hasLength(1));
    expect(repo.appends[1], hasLength(1),
        reason: '第二次只追加新事件，不能把上一次的再追加一遍');
    s.dispose();
  });

  test('落盘 await 期间的新编辑不丢：保存完成后保持脏并继续落盘', () async {
    final repo = BlockingRepo();
    final s = ProjectSession(repo,
        autosaveDelay: const Duration(milliseconds: 20),
        retryDelay: const Duration(milliseconds: 20));
    final d = BoardDocument();
    await s.bootstrap(newBoardCount: 1);
    s.watch(boards: [d]);
    final g = Completer<void>();
    repo.gate = g;
    _strokeAt(d, 5);
    // 等到自动保存进入 save 并挂起（gate 被消费）
    await _waitUntil(() => repo.gate == null);
    expect(repo.gate, isNull, reason: '第一次保存应已进入 save 并挂起');
    _strokeAt(d, 7); // 落盘期间再落一笔
    g.complete(); // 放行第一次保存（快照里只有 1 笔）
    // 第二次落盘由 dirty 保留 + 去抖定时器接续
    await _waitUntil(() =>
        repo.store[s.currentId]!.boards.first.strokes.length == 2);
    final saved = repo.store[s.currentId]!;
    expect(saved.boards.first.strokes.length, 2,
        reason: 'await 期间的第二笔不能被 _dirty=false 吞掉');
    s.dispose();
  });

  test('保存失败后按 retryDelay 自动重试（无需再编辑）', () async {
    final repo = FakeRepo()..failSaveAt = 2;
    final s = ProjectSession(repo,
        autosaveDelay: const Duration(milliseconds: 20),
        retryDelay: const Duration(milliseconds: 40));
    final d = BoardDocument();
    await s.bootstrap(newBoardCount: 1);
    s.watch(boards: [d]);
    _strokeAt(d, 5);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(repo.saveCount, greaterThanOrEqualTo(3),
        reason: '失败后自动重试，不依赖下一次编辑');
    expect(repo.store[s.currentId]!.boards.first.strokes.length, 1);
    s.dispose();
  });

  test('板擦手势进行中推迟落盘，抬笔后补存（避免快照与事件错位）', () async {
    final repo = FakeRepo();
    final s =
        ProjectSession(repo, autosaveDelay: const Duration(milliseconds: 40));
    final d = BoardDocument();
    await s.bootstrap(newBoardCount: 1);
    s.watch(boards: [d]);

    // 一条 y=0 的横线（每 20 一个采样点）
    d.beginStroke(const ui.Offset(0, 0), .5,
        const StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7),
        simulatedPressure: true);
    for (var x = 20.0; x <= 200.0; x += 20.0) {
      d.extendStroke(ui.Offset(x, 0), .5);
    }
    d.endStroke();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final before = repo.saveCount;

    // 板擦划过中段，但不抬笔
    d.beginStroke(const ui.Offset(100, -60), .5,
        const StrokeStyle.eraser(size: 24), simulatedPressure: true);
    d.extendStroke(const ui.Offset(100, 0), .5);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(repo.saveCount, before, reason: '手势进行中不落盘');

    d.endStroke();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(repo.saveCount, greaterThan(before));
    final saved = repo.store[s.currentId]!;
    expect(saved.boards.first.strokes.length, 2, reason: '落盘的是擦断后的两截');
    s.dispose();
  });
}

/// 在文档上落一笔并提交（测试便捷函数）。
Stroke _strokeAt(BoardDocument d, double x) {
  final st = Stroke(
      const StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7),
      [
        StrokePoint(ui.Offset(x, 10), .5),
        StrokePoint(ui.Offset(x + 20, 10), .5)
      ],
      true);
  d.beginStroke(st.points.first.pos, .5, st.style, simulatedPressure: true);
  d.extendStroke(st.points.last.pos, .5);
  d.endStroke();
  return st;
}
