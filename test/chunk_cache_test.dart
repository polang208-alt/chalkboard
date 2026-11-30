import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/infinite/chunk_cache.dart';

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
  });
}
