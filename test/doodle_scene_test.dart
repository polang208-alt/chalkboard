import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/draw/doodle_router.dart';
import 'package:chalkboard_mvp/draw/doodle_scene.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const box = ui.Rect.fromLTWH(0, 0, 390, 500);

  late DoodleRouter router;
  setUpAll(() async => router = await DoodleRouter.load());

  test('一句多物：按出现顺序解析出多个类别', () {
    final items = DoodleScenePlanner.plan(
        query: '小猫和房子', router: router, box: box, seed: 1);
    expect(items.map((e) => e.name), ['cat', 'house']);
    expect(items.map((e) => e.zh), ['猫', '房子']);
  });

  test('元素落在画布内、互不重叠（同种子可复现）', () {
    final a = DoodleScenePlanner.plan(
        query: '猫 狗 树 花', router: router, box: box, seed: 3);
    final b = DoodleScenePlanner.plan(
        query: '猫 狗 树 花', router: router, box: box, seed: 3);
    expect(a.length, 4);
    for (var i = 0; i < a.length; i++) {
      expect(a[i].rect, b[i].rect);
      expect(box.contains(a[i].rect.center), isTrue);
      for (var j = i + 1; j < a.length; j++) {
        expect(a[i].rect.overlaps(a[j].rect), isFalse);
      }
    }
  });

  test('元素数有上限（最多 5 个）', () {
    final items = DoodleScenePlanner.plan(
        query: '猫 狗 树 花 山 太阳 月亮 鱼', router: router, box: box, seed: 5);
    expect(items.length, DoodleScenePlanner.maxItems);
  });

  test('识别不出任何物体 → 空列表（调用方据此提示）', () {
    expect(
      DoodleScenePlanner.plan(
          query: '随便写点什么', router: router, box: box, seed: 1),
      isEmpty,
    );
  });

  test('resolveAll：长词优先且不重复同类', () {
    final m = router.resolveAll('小汽车和房子');
    expect(m.map((e) => e.name), ['car', 'house']);
    expect(router.resolveAll('猫和猫'), hasLength(1));
    // 长词先占位：「雨伞」不会被单字「雨」拆开。
    expect(router.resolveAll('雨伞和雨').map((e) => e.name), ['umbrella', 'rain']);
  });

  test('resolveAll：否定词「不要/别画」里的词不画', () {
    expect(router.resolveAll('画猫不要狗').map((e) => e.name), ['cat']);
    expect(router.resolveAll('画一只猫，不要狗和鸟，谢谢').map((e) => e.name),
        ['cat']);
    expect(router.resolveAll('别画树，画房子').map((e) => e.name), ['house']);
    // 全部被否定 → 空（交由调用方提示）
    expect(router.resolveAll('不要猫'), isEmpty);
  });
}
