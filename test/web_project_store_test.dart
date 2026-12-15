import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;
import 'package:chalkboard_mvp/storage/project_repo.dart';
import 'package:chalkboard_mvp/storage/web_project_store.dart';

void main() {
  test('web 多项目：新建/列表/重命名/回收站/恢复/缩略图', () async {
    // 这些 key 在测试的内存存储里；清空避免相互影响。
    kv.write('chalkboard.webstore.v2', '');
    kv.write('chalkboard.project.v1', '');
    kv.write('chalkboard.webstore.migrated', '');

    final s = WebProjectStore();
    final a = await s.create('项目 A');
    final b = await s.create('项目 B');

    final list = await s.listAll();
    expect(list.length, 2);
    expect(list.map((m) => m.name), containsAll(['项目 A', '项目 B']));

    await s.rename(a.id, '项目 A2');
    expect((await s.load(a.id)).meta.name, '项目 A2');

    await s.writeThumb(a.id, [1, 2, 3, 4]);
    expect(await s.readThumb(a.id), orderedEquals([1, 2, 3, 4]));

    await s.trash(a.id);
    final trash = await s.listTrashed();
    expect(trash.length, 1);
    expect(trash.first.meta.id, a.id);
    expect((await s.listAll()).any((m) => m.id == a.id), isFalse);

    await s.restore(a.id);
    expect((await s.listAll()).any((m) => m.id == a.id), isTrue);

    await s.trash(a.id);
    await s.destroy(a.id);
    expect(await s.listTrashed(), isEmpty);
    expect((await s.listAll()).any((m) => m.id == b.id), isTrue);
  });

  test('WebProjectStore：超预算写入抛 ProjectStoreException（不再静默完成）',
      () async {
    kv.write('chalkboard.webstore.v2', '');
    final store = WebProjectStore();
    final huge = List<String>.filled(3000 * 1024, 'x').join();
    await expectLater(
        store.create(huge), throwsA(isA<ProjectStoreException>()));
  });
}
