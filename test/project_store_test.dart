import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/storage/project_record.dart';
import 'package:chalkboard_mvp/storage/project_store.dart';

import 'board_codec_test.dart' show expectStrokeEq, randomStrokes;

ProjectRecord recOf(ProjectMeta meta, {List<BoardData>? boards,
    InfiniteData? infinite}) =>
    ProjectRecord(
        meta: meta,
        boards: boards ?? [BoardData(randomStrokes(9))],
        infinite: infinite ??
            InfiniteData(randomStrokes(4, 5), const ui.Offset(-50, 25), 0.8));

void main() {
  late Directory tmp;
  late ProjectStore store;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('projstore_');
    store = await ProjectStore.open(tmp);
  });

  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  test('create：空项目落盘 + 目录布局符合规范', () async {
    final meta = await store.create('我的黑板');
    final all = await store.listAll();
    expect(all.length, 1);
    expect(all.first.id, meta.id);
    expect(all.first.name, '我的黑板');
    expect(all.first.boardCount, 1);
    expect(all.first.strokeCount, 0);
    expect(File('${tmp.path}/${meta.id}/project.json').existsSync(), isTrue);
    expect(File('${tmp.path}/index.json').existsSync(), isTrue);
    expect(Directory('${tmp.path}/.trash').existsSync(), isTrue);

    final rec = await store.load(meta.id);
    expect(rec.boards.length, 1);
    expect(rec.boards.first.strokes, isEmpty);
    expect(rec.infinite, isNotNull);
    expect(rec.infinite!.strokes, isEmpty);
    expect(rec.infinite!.scale, 1.0);
  });

  test('save/load：完整往返（笔画逐字段相等，走 compute 隔离线程）', () async {
    final meta = await store.create('往返');
    final boards = [
      BoardData(randomStrokes(25)),
      BoardData(randomStrokes(11, 3)),
    ];
    final inf = InfiniteData(randomStrokes(17, 9),
        const ui.Offset(-123.456, 42.0), 0.375);
    await store.save(recOf(meta.copyWith(updatedAt: DateTime.now()),
        boards: boards, infinite: inf));

    final back = await store.load(meta.id);
    expect(back.boards.length, 2);
    for (var i = 0; i < boards.length; i++) {
      expect(back.boards[i].strokes.length, boards[i].strokes.length);
      for (var j = 0; j < boards[i].strokes.length; j++) {
        expectStrokeEq(boards[i].strokes[j], back.boards[i].strokes[j]);
      }
    }
    expect(back.infinite!.pan, inf.pan);
    expect(back.infinite!.scale, inf.scale);
    for (var j = 0; j < inf.strokes.length; j++) {
      expectStrokeEq(inf.strokes[j], back.infinite!.strokes[j]);
    }
    // 索引计数随正文同步
    final all = await store.listAll();
    expect(all.first.strokeCount, back.totalStrokes);
    expect(all.first.boardCount, 2);
  });

  test('listAll 按 updatedAt 倒序', () async {
    final a = await store.create('a');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final b = await store.create('b');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final c = await store.create('c');
    // 把 a 改成最新
    await store.save(recOf(
        (await store.load(a.id)).meta.copyWith(updatedAt: DateTime.now())));
    final ids = (await store.listAll()).map((m) => m.id).toList();
    expect(ids, [a.id, c.id, b.id]);
  });

  test('rename：正文与索引同步，updatedAt 不变', () async {
    final meta = await store.create('旧名');
    final before = (await store.listAll()).first;
    final renamed = await store.rename(meta.id, '新名');
    expect(renamed.name, '新名');
    expect(renamed.updatedAt, before.updatedAt);
    expect((await store.listAll()).first.name, '新名');
    expect((await store.load(meta.id)).meta.name, '新名');
  });

  test('trash → listAll 消失 / listTrashed 出现 / 目录搬进 .trash', () async {
    final meta = await store.create('待删');
    final dirBefore = Directory('${tmp.path}/${meta.id}');
    expect(dirBefore.existsSync(), isTrue);
    await store.trash(meta.id);

    expect((await store.listAll()), isEmpty);
    final trashed = await store.listTrashed();
    expect(trashed.length, 1);
    expect(trashed.first.meta.id, meta.id);
    expect(Directory('${tmp.path}/.trash/${meta.id}').existsSync(), isTrue);
    expect(dirBefore.existsSync(), isFalse);

    // 彻底删除：仅限回收站内
    await store.destroy(meta.id);
    expect(await store.listTrashed(), isEmpty);
    expect(Directory('${tmp.path}/.trash/${meta.id}').existsSync(), isFalse);
  });

  test('destroy 拒绝活跃项目（必须先进回收站）', () async {
    final meta = await store.create('活跃');
    expect(() => store.destroy(meta.id), throwsA(isA<ProjectStoreException>()));
  });

  test('restore：搬回原位 + 双索引复位', () async {
    final meta = await store.create('可恢复');
    final rec = await store.load(meta.id);
    await store.trash(meta.id);
    await store.restore(meta.id);

    final all = await store.listAll();
    expect(all.length, 1);
    expect(all.first.id, meta.id);
    expect(await store.listTrashed(), isEmpty);
    // 内容完好
    final back = await store.load(meta.id);
    expect(back.meta.name, rec.meta.name);
  });

  test('purgeExpired：超期清理，未到期保留', () async {
    final old = await store.create('旧的');
    final keep = await store.create('新的');
    await store.trash(old.id);
    await store.trash(keep.id);
    // 篡改 old 的入站时间到 31 天前
    final f = File('${tmp.path}/.trash/index.json');
    final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    for (final e in (j['projects'] as List).cast<Map<String, dynamic>>()) {
      if (e['id'] == old.id) {
        e['trashedAt'] = DateTime.now()
            .subtract(const Duration(days: 31))
            .millisecondsSinceEpoch;
      }
    }
    await f.writeAsString(jsonEncode(j));

    await store.purgeExpired(); // 默认 30 天
    final trashed = await store.listTrashed();
    expect(trashed.length, 1);
    expect(trashed.first.meta.id, keep.id);
    expect(Directory('${tmp.path}/.trash/${old.id}').existsSync(), isFalse);
  });

  test('purgeExpired（now 注入）：未到期不动', () async {
    final meta = await store.create('未到期');
    await store.trash(meta.id);
    await store.purgeExpired(now: DateTime.now().add(const Duration(days: 29)));
    expect((await store.listTrashed()).length, 1);
  });

  test('对账：索引幽灵条目（目录没了）→ 重开后摘除', () async {
    final a = await store.create('a');
    final b = await store.create('b');
    // 直接删 b 的目录（模拟外力删除）
    Directory('${tmp.path}/${b.id}').deleteSync(recursive: true);
    final reopened = await ProjectStore.open(tmp);
    final ids = (await reopened.listAll()).map((m) => m.id).toSet();
    expect(ids, {a.id});
  });

  test('对账：孤儿目录（崩溃于写正文后/写索引前）→ 收回索引', () async {
    final meta = await store.create('孤儿的');
    // 模拟：索引条目丢失但正文目录还在
    await File('${tmp.path}/index.json').writeAsString('{"fmt":1,"projects":[]}');
    final reopened = await ProjectStore.open(tmp);
    final all = await reopened.listAll();
    expect(all.length, 1);
    expect(all.first.id, meta.id);
    expect(all.first.name, '孤儿的');
  });

  test('对账：残留 .tmp 清理 + 损坏 index.json 重建', () async {
    await store.create('a');
    // 伪造写一半的临时文件
    await File('${tmp.path}/index.json.tmp').writeAsString('{"fmt":');
    // 伪造损坏的索引
    await File('${tmp.path}/index.json').writeAsString('not-json');
    final reopened = await ProjectStore.open(tmp);
    expect(File('${tmp.path}/index.json.tmp').existsSync(), isFalse);
    // 索引损坏按空重建；此前 create 的项目目录成为孤儿被收回
    expect((await reopened.listAll()).length, 1);
  });

  test('对账：损坏的孤儿目录被跳过，不影响打开与其他项目', () async {
    final ok = await store.create('正常的');
    // 伪造孤儿目录：有 project.json 但内容损坏，且不在索引里
    final badDir = Directory('${tmp.path}/pbad_0000')
      ..createSync(recursive: true);
    await File('${badDir.path}/project.json').writeAsString('{broken');
    final reopened = await ProjectStore.open(tmp);
    final ids = (await reopened.listAll()).map((m) => m.id).toSet();
    expect(ids, {ok.id});
    // 原项目仍可正常读取
    expect((await reopened.load(ok.id)).meta.id, ok.id);
    // 损坏目录保留现场（不删用户数据）
    expect(File('${badDir.path}/project.json').existsSync(), isTrue);
  });

  test('load：缺失/损坏给出 ProjectStoreException', () async {
    expect(() => store.load('nonexistent'), throwsA(isA<ProjectStoreException>()));
    final meta = await store.create('坏');
    await File('${tmp.path}/${meta.id}/project.json').writeAsString('{broken');
    expect(() => store.load(meta.id), throwsA(isA<ProjectStoreException>()));
  });

  test('保存原子性：完成后无 .tmp 残留', () async {
    final meta = await store.create('原子');
    await store.save(recOf(meta.copyWith(updatedAt: DateTime.now())));
    var tmpCount = 0;
    for (final e in Directory('${tmp.path}/${meta.id}').listSync()) {
      if (e.path.endsWith('.tmp')) tmpCount++;
    }
    expect(tmpCount, 0);
  });

  test('writeThumb + thumbOf', () async {
    final meta = await store.create('有图');
    await store.writeThumb(meta.id, [1, 2, 3, 4]);
    final f = store.thumbOf(meta.id);
    expect(f.existsSync(), isTrue);
    expect(f.lengthSync(), 4);
    // 不存在的项目：静默不写
    await store.writeThumb('ghost', [9]);
    expect(store.thumbOf('ghost').existsSync(), isFalse);
  });

  test('id 生成：文件名安全、不碰撞（快连建 30 个）', () async {
    final ids = <String>{};
    for (var i = 0; i < 30; i++) {
      ids.add((await store.create('p$i')).id);
    }
    expect(ids.length, 30);
    for (final id in ids) {
      expect(RegExp(r'^p[a-z0-9]+_[a-f0-9]{4}$').hasMatch(id), isTrue,
          reason: 'id 应为文件名安全格式: $id');
    }
  });
}
