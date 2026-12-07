import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/document/board_event.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/session/project_session.dart';
import 'package:chalkboard_mvp/storage/project_record.dart';
import 'package:chalkboard_mvp/storage/project_store.dart';

Stroke dot(double x) => Stroke(
      const StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7),
      [StrokePoint(ui.Offset(x, 10), 0.5)],
      false,
    );

void main() {
  test('空仓库 listAll / listTrashed 不崩（首启回归）', () async {
    final dir = await Directory.systemTemp.createTemp('chalk-empty-');
    addTearDown(() => dir.delete(recursive: true));
    final store = await ProjectStore.open(dir);
    expect(await store.listAll(), isEmpty);
    expect(await store.listTrashed(), isEmpty);
  });

  test('journal 追加 → load 回放 → 快照落盘后清理', () async {
    final dir = await Directory.systemTemp.createTemp('chalk-journal-');
    addTearDown(() => dir.delete(recursive: true));
    final store = await ProjectStore.open(dir);
    final meta = await store.create('日志');
    final rec = (await store.load(meta.id)).copyWith(
        boards: [const BoardData([]), const BoardData([])]);
    await store.save(rec);

    final s = dot(1);
    await store.appendJournal(
        meta.id,
        [
          JournalEntry(0, StrokesAdded(1, s)),
        ],
        rec.meta.copyWith(updatedAt: DateTime.now()));

    final loaded = await store.load(meta.id);
    expect(loaded.boards[0].strokes.single.id, s.id);
    expect(loaded.boards[0].revision, 1);

    await store.save(loaded);
    expect(await store.readJournal(meta.id), isEmpty);
  });

  test('journal 按快照 revision 过滤：旧事件不会重复应用', () async {
    final dir = await Directory.systemTemp.createTemp('chalk-journal2-');
    addTearDown(() => dir.delete(recursive: true));
    final store = await ProjectStore.open(dir);
    final meta = await store.create('日志2');
    final s = dot(5);
    final rec = (await store.load(meta.id))
        .copyWith(boards: [BoardData([s], revision: 3)]);
    await store.save(rec);

    await store.appendJournal(
        meta.id,
        [
          JournalEntry(0, StrokesAdded(2, dot(6))), // 旧事件，应跳过
          JournalEntry(0, StrokesAdded(4, dot(7))), // 新事件，应生效
        ],
        rec.meta);

    final loaded = await store.load(meta.id);
    expect(loaded.boards[0].strokes.map((e) => e.id), [s.id, isNotEmpty]);
    expect(loaded.boards[0].strokes.length, 2);
    expect(loaded.boards[0].revision, 4);
  });

  test('会话增量保存：先追加 journal，full flush 才写整份并清理', () async {
    final dir = await Directory.systemTemp.createTemp('chalk-session-j-');
    addTearDown(() => dir.delete(recursive: true));
    final store = await ProjectStore.open(dir);
    final session = ProjectSession(store);
    final rec = await session.bootstrap(newBoardCount: 1);
    expect(rec, isNotNull);
    final doc = BoardDocument();
    session.watch(boards: [doc], page: 0);
    await session.flush(full: true); // watch 后首次必须写全量快照

    for (var i = 0; i < 3; i++) {
      doc.beginStroke(ui.Offset(i * 20.0, 10), .5,
          const StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7),
          simulatedPressure: false);
      doc.extendStroke(ui.Offset(i * 20.0 + 10, 10), .5);
      doc.endStroke();
    }
    await session.flush();
    expect(await store.readJournal(session.currentId!), isNotEmpty);
    expect((await store.load(session.currentId!)).boards.first.strokes.length,
        3);

    await session.flush(full: true);
    expect(await store.readJournal(session.currentId!), isEmpty);
    expect((await store.load(session.currentId!)).boards.first.strokes.length,
        3);
  });

  test('watch 丢弃待落盘事件后必须写全量快照（加板不丢已有笔迹）', () async {
    final dir = await Directory.systemTemp.createTemp('chalk-watch-');
    addTearDown(() => dir.delete(recursive: true));
    final store = await ProjectStore.open(dir);
    final session = ProjectSession(store);
    await session.bootstrap(newBoardCount: 1);

    final a = BoardDocument();
    session.watch(boards: [a], page: 0);
    a.beginStroke(const ui.Offset(0, 0), .5,
        const StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7),
        simulatedPressure: false);
    a.endStroke();

    // 模拟「加一块板」：watch 重新订阅并清空 pending journal。
    final b = BoardDocument();
    session.watch(boards: [a, b], page: 0);
    b.beginStroke(const ui.Offset(10, 10), .5,
        const StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7),
        simulatedPressure: false);
    b.endStroke();

    await session.flush();
    final loaded = await store.load(session.currentId!);
    expect(loaded.boards[0].strokes.length, 1, reason: 'a 的笔迹不能丢');
    expect(loaded.boards[1].strokes.length, 1);
  });
}
