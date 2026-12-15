import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';

import '../document/board_document.dart';
import '../engine/stroke_renderer.dart';

class ChunkKey {
  final int cx, cy, bucket;
  const ChunkKey(this.cx, this.cy, this.bucket);

  @override
  bool operator ==(Object other) =>
      other is ChunkKey &&
      other.cx == cx &&
      other.cy == cy &&
      other.bucket == bucket;

  @override
  int get hashCode => Object.hash(cx, cy, bucket);
}

/// 世界空间分块栅格缓存（模式2专用）：
/// - chunk 内相交笔画烘焙成位图，LRU 淘汰
/// - 缩放按 2 的幂分桶（2^[-2..2]），捏合过程中只在跨桶时重渲染
/// - 每帧渲染预算：超出返回 null，调用方**矢量兜底**——性能下限有保证
/// - 提交/撤销/擦除 -> 引擎调 invalidate()，下帧懒重建
///
/// 缓存只读文档（strokesIn 查询），不修改文档——单向依赖。
class ChunkCache {
  final BoardDocument doc;
  final double chunkWorld; // 256 世界单位一块
  final int maxChunks; // LRU 上限
  final double renderDpr; // 已由视图层 cap（≤2）

  final Map<ChunkKey, ui.Image> _cache = {}; // 插入序 = LRU 序
  int _frameBudget = 2;

  // 基准统计
  int renderedCount = 0;
  int evictedCount = 0;
  double totalRenderMs = 0;

  ChunkCache(
    this.doc, {
    this.chunkWorld = 256.0,
    this.maxChunks = 48,
    this.renderDpr = 2.0,
  });

  /// 缩放分桶（2 的幂，钳制 ±2 —— >2 的放大靠位图上采样，见 README 已知限制）。
  static int zoomBucket(double scale) =>
      (math.log(scale) / math.ln2).round().clamp(-2, 2);

  static double bucketScale(int bucket) => math.pow(2.0, bucket).toDouble();

  ui.Rect chunkWorldRect(int cx, int cy) =>
      ui.Rect.fromLTWH(cx * chunkWorld, cy * chunkWorld, chunkWorld, chunkWorld);

  /// 每帧渲染预算（painter 每帧开头调用）。
  void resetFrameBudget([int n = 2]) => _frameBudget = n;

  bool isCached(int cx, int cy, int bucket) =>
      _cache.containsKey(ChunkKey(cx, cy, bucket));

  int get cachedCount => _cache.length;

  /// 取 chunk 位图：命中则 LRU 触碰；未命中且预算内则同步渲染；
  /// 预算耗尽返回 null（调用方矢量兜底，下帧再补）。
  ui.Image? acquire(int cx, int cy, int bucket) {
    final key = ChunkKey(cx, cy, bucket);
    final hit = _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit; // 触碰 LRU
      return hit;
    }
    if (_frameBudget <= 0) return null;
    _frameBudget--;
    final img = _render(key);
    if (img == null) return null;
    _cache[key] = img;
    _evict();
    return img;
  }

  ui.Image? _render(ChunkKey key) {
    final rect = chunkWorldRect(key.cx, key.cy);
    final strokes = doc.strokesIn(rect);
    final px = (chunkWorld * bucketScale(key.bucket) * renderDpr).round();
    final sw = Stopwatch()..start();
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    // CanvasKit 空 picture 坑：必须有至少一条绘制指令
    c.drawRect(
      const ui.Rect.fromLTWH(0, 0, 1, 1),
      ui.Paint()..color = const ui.Color(0x00000000),
    );
    c.clipRect(ui.Rect.fromLTWH(0, 0, px.toDouble(), px.toDouble()));
    c.scale(px / chunkWorld);
    c.translate(-rect.left, -rect.top);
    for (final s in strokes) {
      StrokeRenderer.paintStroke(c, s, complete: true);
    }
    final img = rec.endRecording().toImageSync(px, px);
    totalRenderMs += sw.elapsedMicroseconds / 1000.0;
    renderedCount++;
    return img;
  }

  /// 世界矩形相交的全部 chunk 失效（所有桶）。
  void invalidate(ui.Rect worldRect) {
    final x0 = (worldRect.left / chunkWorld).floor();
    final y0 = (worldRect.top / chunkWorld).floor();
    final x1 = (worldRect.right / chunkWorld).ceil() - 1;
    final y1 = (worldRect.bottom / chunkWorld).ceil() - 1;
    final doomed = <ChunkKey>[];
    for (final k in _cache.keys) {
      if (k.cx >= x0 && k.cx <= x1 && k.cy >= y0 && k.cy <= y1) doomed.add(k);
    }
    for (final k in doomed) {
      _disposeLater(_cache.remove(k));
    }
  }

  void invalidateAll() {
    final doomed = _cache.values.toList();
    _cache.clear();
    for (final img in doomed) {
      _disposeLater(img);
    }
  }

  /// 释放全部缓存位图（引擎销毁 / dpr 变化重建缓存时用）。
  void dispose() => invalidateAll();

  void _evict() {
    while (_cache.length > maxChunks) {
      final k = _cache.keys.first;
      _disposeLater(_cache.remove(k));
      evictedCount++;
    }
  }

  /// 延后一帧释放：清板/失效时当前帧可能仍在用这张 chunk 图。
  void _disposeLater(ui.Image? img) {
    if (img == null) return;
    try {
      SchedulerBinding.instance.addPostFrameCallback((_) => img.dispose());
    } catch (_) {
      img.dispose();
    }
  }
}
