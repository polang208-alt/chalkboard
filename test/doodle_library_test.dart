import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/draw/doodle_library.dart';
import 'package:chalkboard_mvp/draw/doodle_router.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DQD1 二进制', () {
    test('与 quickdraw_lab/verify_binary.py 对账：345 / 27246 / 1223291', () async {
      final bd = await rootBundle.load(DoodleLibrary.assetPath);
      final lib = DoodleLibrary.fromBytes(bd);
      final s = lib.verify();
      expect(s.categories, 345);
      expect(s.samples, 27246);
      expect(s.points, 1223291);
      expect(lib.grid, 1024);
    });

    test('8 个短类别恢复精选数量，并剔除人工复核碎片', () async {
      final bd = await rootBundle.load(DoodleLibrary.assetPath);
      final lib = DoodleLibrary.fromBytes(bd);
      const curated = <String, int>{
        'apple': 70,
        'circle': 46,
        'door': 69,
        'ear': 64,
        'lipstick': 76,
        'pear': 67,
        'square': 53,
        'triangle': 57,
      };
      for (final e in curated.entries) {
        expect(lib.sampleCount(e.key), e.value, reason: e.key);
        expect(lib.sample(e.key, e.value - 1), isNotNull, reason: e.key);
        expect(lib.sample(e.key, e.value), isNull, reason: e.key);
      }
      expect(lib.sampleCount('cat'), 80);
      // 本轮新增的“不完整/碎片”人工剔除也生效。
      expect(lib.sampleCount('rifle'), 76);
      expect(lib.sampleCount('trumpet'), 76);
      expect(lib.sampleCount('leg'), 79);
      expect(lib.sampleCount('finger'), 78);
    });

    test('按需解出单样本，坐标在 0..1024、笔序保留', () async {
      final bd = await rootBundle.load(DoodleLibrary.assetPath);
      final lib = DoodleLibrary.fromBytes(bd);
      expect(lib.has('cat'), isTrue);
      expect(lib.sampleCount('cat'), 80);
      final a = lib.sample('cat', 0)!;
      final b = lib.sample('cat', 79)!;
      expect(a.strokes, isNotEmpty);
      expect(b.strokes, isNotEmpty);
      expect(lib.sample('cat', 80), isNull);
      expect(lib.sample('不存在的类别', 0), isNull);
      for (final stroke in a.strokes) {
        expect(stroke.length, greaterThanOrEqualTo(2));
        for (final p in stroke) {
          expect(p.dx, inInclusiveRange(0, 1024));
          expect(p.dy, inInclusiveRange(0, 1024));
        }
      }
    });

    test('坏 magic 抛错', () {
      final bad = ByteData(16);
      bad.setUint8(0, 0x58);
      expect(() => DoodleLibrary.fromBytes(bad).has('cat'), throwsA(anything));
    });
  });

  group('本地语义路由', () {
    test('中文/别名/英文都能命中', () async {
      final r = await DoodleRouter.load();
      expect(r.resolve('猫')?.name, 'cat');
      expect(r.resolve('画一只小猫')?.name, 'cat');
      expect(r.resolve('汽车')?.name, 'car');
      expect(r.resolve('船')?.name, 'sailboat');
      expect(r.resolve('cat')?.name, 'cat');
      expect(r.resolve('airplane')?.name, 'airplane');
      expect(r.resolve('完全没听过的东西'), isNull);
      expect(r.zhOf('cat'), '猫');
      for (final s in DoodleRouter.suggestions) {
        expect(r.resolve(s), isNotNull, reason: s);
      }
    });

    test('否定词被剥离，命中不受影响', () async {
      final r = await DoodleRouter.load();
      expect(r.resolve('不要画猫')?.name, 'cat');
    });
  });

  group('可复现种子', () {
    test('同种子同结果，换 roll 会变', () {
      const q = '小猫';
      final a = DoodleSeed(DoodleSeed.hash(q, roll: 0));
      final b = DoodleSeed(DoodleSeed.hash(q, roll: 0));
      final c = DoodleSeed(DoodleSeed.hash(q, roll: 1));
      expect(a.pickSample(80), b.pickSample(80));
      expect(a.tiltDegrees.abs(), lessThanOrEqualTo(5));
      expect(c.value, isNot(a.value));
      // 长尾歪图不应被抽到：始终落在评分前 24 张。
      for (var roll = 0; roll < 200; roll++) {
        final d = DoodleSeed(DoodleSeed.hash(q, roll: roll));
        expect(d.pickSample(80), lessThan(24));
      }
    });

    test('连续抽 40 次能落到多张样本上，且 avoid 会跳过最近画过的', () {
      const q = '小猫';
      final seen = <int>{};
      for (var roll = 0; roll < 40; roll++) {
        seen.add(DoodleSeed(DoodleSeed.hash(q, roll: roll)).pickSample(80));
      }
      expect(seen.length, greaterThanOrEqualTo(10));

      final avoid = {for (var i = 0; i < 5; i++) i};
      for (var roll = 0; roll < 100; roll++) {
        final d = DoodleSeed(DoodleSeed.hash(q, roll: roll));
        expect(d.pickSample(80, avoid: avoid), greaterThanOrEqualTo(5));
      }
    });
  });
}
