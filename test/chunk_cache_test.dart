import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/document/camera.dart';
import 'package:chalkboard_mvp/infinite/chunk_cache.dart';
import 'package:chalkboard_mvp/infinite/infinite_engine.dart';

void main() {
  group('ChunkCache 纯逻辑', () {
    test('zoomBucket 量化到 2 的幂（钳制 ±2）', () {
      expect(ChunkCache.zoomBucket(1.0), 0);
      expect(ChunkCache.zoomBucket(0.9), 0);
      expect(ChunkCache.zoomBucket(1.6), 1);
      expect(ChunkCache.zoomBucket(1.9), 1);
      expect(ChunkCache.zoomBucket(0.6), -1);
      expect(ChunkCache.zoomBucket(0.4), -1);
      expect(ChunkCache.zoomBucket(0.3), -2);
      expect(ChunkCache.zoomBucket(8.0), 2); // 钳制
      expect(ChunkCache.zoomBucket(0.01), -2); // 钳制
    });

    test('bucketScale 是 2 的幂', () {
      expect(ChunkCache.bucketScale(-2), 0.25);
      expect(ChunkCache.bucketScale(0), 1.0);
      expect(ChunkCache.bucketScale(2), 4.0);
    });

    test('ChunkKey 值语义', () {
      expect(const ChunkKey(1, 2, 0) == const ChunkKey(1, 2, 0), isTrue);
      expect(const ChunkKey(1, 2, 0).hashCode, const ChunkKey(1, 2, 0).hashCode);
      expect(const ChunkKey(1, 2, 0) == const ChunkKey(1, 3, 0), isFalse);
      expect(const ChunkKey(1, 2, 0) == const ChunkKey(1, 2, 1), isFalse);
    });

    test('chunkWorldRect 负坐标正确', () {
      final c = ChunkCache(BoardDocument(), chunkWorld: 256);
      final r = c.chunkWorldRect(-1, -2);
      expect(r.left, -256);
      expect(r.top, -512);
      expect(r.width, 256);
    });

    test('InfiniteEngine：dpr 变化重建缓存并释放旧 chunk 位图', () {
      final eng = InfiniteEngine();
      eng.setViewport(const ui.Size(390, 844), 2.0);
      final old = eng.cache!;
      final img = old.acquire(0, 0, 0);
      expect(img, isNotNull);
      expect(old.cachedCount, 1);
      // 同 dpr 不重建
      eng.setViewport(const ui.Size(400, 800), 2.0);
      expect(identical(eng.cache, old), isTrue);
      // dpr 变化 → 新 cache；旧 cache 的位图必须先释放（否则最多 48 张泄漏）
      eng.setViewport(const ui.Size(400, 800), 3.0);
      expect(identical(eng.cache, old), isFalse);
      expect(old.cachedCount, 0, reason: '旧 chunk 图必须在替换前释放');
      expect(eng.cache!.renderDpr, 3.0);
      eng.dispose();
    });

    test('InfiniteEngine 不 dispose 外部注入的 doc / camera', () {
      final doc = BoardDocument();
      final cam = CanvasCamera();
      final eng = InfiniteEngine(document: doc, cam: cam);
      eng.dispose();
      // 注入对象仍可用：若被连带 dispose，addListener 会抛 used-after-dispose
      expect(() => doc.addListener(() {}), returnsNormally);
      expect(() => cam.addListener(() {}), returnsNormally);
      doc.dispose();
      cam.dispose();
    });
  });
}
