import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../document/board_document.dart';
import '../document/camera.dart';
import '../engine/stroke.dart';
import 'chunk_cache.dart';

/// 模式2引擎：**一个无限世界文档 + 可动相机 + 分块栅格缓存**。
///
/// 与模式1的 BoardEngine 平行存在、互不 import（解耦规则①）：
/// 两者共享的只有 BoardDocument（事实源）与 StrokeRenderer（渲染纯函数）。
/// 编辑一律转发文档；缓存失效由文档钩子驱动。
class InfiniteEngine extends ChangeNotifier {
  final BoardDocument doc;
  final CanvasCamera camera;
  ChunkCache? cache;

  /// 自建对象才由本引擎销毁：外部注入的共享文档/相机不能被连带 dispose
  /// （与 BoardEngine 只摘钩子的所有权语义一致）。
  final bool _ownsDoc;
  final bool _ownsCamera;

  ui.Size viewport = ui.Size.zero;

  InfiniteEngine({BoardDocument? document, CanvasCamera? cam})
      : doc = document ?? BoardDocument(),
        camera = cam ?? CanvasCamera(),
        _ownsDoc = document == null,
        _ownsCamera = cam == null {
    doc.addListener(notifyListeners);
    camera.addListener(notifyListeners);
    doc.onStrokeCommitted = _onCommitted;
    doc.onStrokesRemoved = _onRemoved;
    doc.onStrokesRestored = _onRestored;
    doc.onStrokesTransformed = _onTransformed;
    doc.onStrokesReplaced = _onReplaced;
    doc.onCleared = _onCleared;
  }

  double get scale => camera.scale;
  int get zoomPercent => (camera.scale * 100).round();
  ChunkCache? get chunkCache => cache;

  /// 视图 LayoutBuilder 调用；chunk 缓存与视口尺寸无关（世界空间），仅随 dpr 重建。
  void setViewport(ui.Size s, double dpr) {
    viewport = s;
    if (cache == null || cache!.renderDpr != dpr) {
      // dpr 变化要重建缓存：旧 chunk 位图必须先释放，否则旧 cache 被直接
      // 丢弃后最多 48 张 ui.Image 泄漏（没有任何引用再去 dispose 它们）。
      cache?.dispose();
      cache = ChunkCache(doc, renderDpr: dpr);
    }
  }

  // ---- 编辑：转发文档（与人类/AI 同一扇门） ----
  void beginStroke(
    ui.Offset worldP,
    double pressure,
    StrokeStyle style, {
    required bool simulatedPressure,
  }) =>
      doc.beginStroke(worldP, pressure, style, simulatedPressure: simulatedPressure);

  void extendStroke(ui.Offset worldP, double pressure) =>
      doc.extendStroke(worldP, pressure);

  /// 返回提交的粉笔笔画；板擦手势（矢量擦除）返回 null。
  Stroke? endStroke() => doc.endStroke();

  void cancelActive() => doc.cancelActive();

  void undo() => doc.removeLast();

  bool get canUndo => doc.canUndo;

  /// 重做上一步撤销（doc 层重放）。
  void redo() => doc.redoLast();

  bool get canRedo => doc.canRedo;

  void clear() => doc.clear();

  // ---- 相机 ----
  void panBy(ui.Offset screenDelta) => camera.panBy(screenDelta);

  void zoomAt(ui.Offset screenAnchor, double target) =>
      camera.zoomAt(screenAnchor, target);

  void zoomToFit() {
    final b = doc.contentBounds;
    if (b != null && viewport != ui.Size.zero) camera.fit(b, viewport);
  }

  /// 当前可见的 chunk 坐标（世界空间 256 一块）。病态缩放时返回空（painter 矢量兜底）。
  List<(int, int)> visibleChunkCoords() {
    final c = cache;
    if (c == null || viewport == ui.Size.zero) return const [];
    final r = camera.visibleWorld(viewport);
    final cw = c.chunkWorld;
    final x0 = (r.left / cw).floor();
    final y0 = (r.top / cw).floor();
    final x1 = (r.right / cw).ceil() - 1;
    final y1 = (r.bottom / cw).ceil() - 1;
    if (x1 - x0 > 64 || y1 - y0 > 64) return const [];
    final out = <(int, int)>[];
    for (var cx = x0; cx <= x1; cx++) {
      for (var cy = y0; cy <= y1; cy++) {
        out.add((cx, cy));
      }
    }
    return out;
  }

  // ---- 文档钩子 -> chunk 缓存失效 ----
  // 任何提交/删除/恢复都按笔画包围盒失效相交 chunk，下帧懒重建。
  void _onCommitted(Stroke s) {
    cache?.invalidate(BoardDocument.strokeBounds(s));
  }

  void _onRemoved(List<Stroke> removed) => _invalidateStrokes(removed);

  void _onRestored(List<Stroke> restored) => _invalidateStrokes(restored);

  /// 实时擦除拆段：只失效**真正被擦掉的区域**（板擦新走过的线段）。
  ///
  /// 不再按被拆笔画的整条包围盒失效——长斜笔的包围盒近乎整板，
  /// 2px 的板擦段就会让整片 chunk 重渲染（每帧预算只有 2 块）。
  void _onReplaced(List<Stroke> removed, List<Stroke> added, ui.Rect region) {
    cache?.invalidate(region);
  }

  /// AI 整理批量移动：旧+新包围盒并集失效。
  void _onTransformed(List<Stroke> transformed, List<ui.Rect> oldBounds) {
    if (transformed.isEmpty) return;
    ui.Rect? acc;
    for (var i = 0; i < transformed.length; i++) {
      final b = BoardDocument.strokeBounds(transformed[i]); // 新 bbox
      acc = acc == null ? b : acc.expandToInclude(b);
      if (i < oldBounds.length) {
        acc = acc.expandToInclude(oldBounds[i]); // 旧 bbox
      }
    }
    if (acc != null) cache?.invalidate(acc);
  }

  void _invalidateStrokes(List<Stroke> list) {
    if (list.isEmpty) return;
    ui.Rect? acc;
    for (final s in list) {
      final b = BoardDocument.strokeBounds(s);
      acc = acc == null ? b : acc.expandToInclude(b);
    }
    if (acc != null) cache?.invalidate(acc);
  }

  void _onCleared() => cache?.invalidateAll();

  @override
  void dispose() {
    doc.removeListener(notifyListeners);
    camera.removeListener(notifyListeners);
    doc.onStrokeCommitted = null;
    doc.onStrokesRemoved = null;
    doc.onStrokesRestored = null;
    doc.onStrokesTransformed = null;
    doc.onStrokesReplaced = null;
    doc.onCleared = null;
    cache?.dispose();
    if (_ownsDoc) doc.dispose();
    if (_ownsCamera) camera.dispose();
    super.dispose();
  }
}
