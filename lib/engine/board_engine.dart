import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../document/board_document.dart';
import '../perf/perf_trace.dart';
import 'stroke.dart';
import 'stroke_renderer.dart';

export 'stroke_renderer.dart';

/// 模式1引擎：**固定视口**（一屏一板，恒等相机）+ 全量烘焙位图缓存。
///
/// 笔画存储委托给 BoardDocument（唯一事实源），本类只负责
/// "这一屏的内容怎么缓存"——文档变化通过钩子驱动烘焙。
/// 模式2的 InfiniteEngine 平行存在，两者互不 import（解耦规则①）。
class BoardEngine extends ChangeNotifier {
  final int id;
  final bool useRaster; // tests 里关掉（无 GPU 环境）
  final BoardDocument doc;

  ui.Size size = ui.Size.zero;
  double dpr = 1.0;
  bool seeded = false;

  ui.Image? _raster;
  bool _rebuildScheduled = false;

  /// 已销毁：帧末回调（重建/通知）不得再执行，否则会 used-after-dispose，
  /// release 下还会多分配一张全视口位图。
  bool _disposed = false;

  // ---- 批量导入（图片描摹）----
  // 导入会连续写入上百笔；每笔提交都会烘一张全视口位图（390×844@3x ≈
  // 12MB），快速连续分配/释放数百张 GPU 图会触发内存峰值。导入期间
  // 节流烘焙（≥150ms 一张，其余留给 endImport 全量重建一次）。
  bool _importing = false;
  DateTime _lastImportBake = DateTime.fromMillisecondsSinceEpoch(0);

  void beginImport() {
    _importing = true;
  }

  void endImport() {
    if (!_importing) return;
    _importing = false;
    if (_disposed) return;
    if (useRaster && doc.strokes.isNotEmpty) {
      _rebuildRaster();
      notifyListeners();
    }
  }

  BoardEngine({required this.id, this.useRaster = true, BoardDocument? document})
      : doc = document ?? BoardDocument() {
    doc.addListener(notifyListeners);
    doc.onStrokeCommitted = _onCommitted;
    doc.onStrokesRemoved = _onRemoved;
    doc.onStrokesRestored = _onRestored;
    doc.onStrokesTransformed = _onTransformed;
    doc.onStrokesReplaced = _onReplaced;
    doc.onCleared = _onCleared;
  }

  // ---- 文档只读透传（UI / 测试 / AI 快照用） ----
  List<Stroke> get strokes => doc.strokes;
  Stroke? get active => doc.active;
  double get activeLen => doc.activeLen;
  ui.Offset? get eraserCursor => doc.eraserCursor;

  ui.Image? get raster => _raster;

  int get _pxW => math.max(1, (size.width * dpr).round());
  int get _pxH => math.max(1, (size.height * dpr).round());

  /// LayoutBuilder 里调用；同值直接返回，且**不 notify**（build 期间禁止）。
  void setViewport(ui.Size s, double d) {
    if (s == size && d == dpr) return;
    final hadContent = doc.strokes.isNotEmpty;
    size = s;
    dpr = d;
    _setRaster(null); // 尺寸变了，旧位图作废
    if (useRaster && hadContent && !_rebuildScheduled) {
      _rebuildScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _rebuildScheduled = false;
        if (_disposed) return;
        if (_raster == null && doc.strokes.isNotEmpty) {
          _rebuildRaster();
          notifyListeners();
        }
      });
    }
  }

  // ---- 编辑：全部转发给文档（与 AI 走同一扇门） ----
  void beginStroke(
    ui.Offset p,
    double pressure,
    StrokeStyle style, {
    required bool simulatedPressure,
  }) =>
      doc.beginStroke(p, pressure, style, simulatedPressure: simulatedPressure);

  void extendStroke(ui.Offset p, double pressure) =>
      doc.extendStroke(p, pressure);

  /// 返回提交的粉笔笔画；板擦手势（矢量擦除）返回 null。
  Stroke? endStroke() => doc.endStroke();

  void cancelActive() => doc.cancelActive();

  Stroke? removeLastStroke() => doc.removeLast()?.stroke;

  /// 重做上一步撤销（doc 层重放）。
  void redoLastStroke() => doc.redoLast();

  bool get canUndo => doc.canUndo;

  bool get canRedo => doc.canRedo;

  void clearBoard() => doc.clear();

  /// 全量重放（undo 代价测量用）。
  Duration rebuildNow() {
    final sw = Stopwatch()..start();
    if (useRaster) _rebuildRaster();
    return sw.elapsed;
  }

  // ---- 文档钩子 -> 位图缓存维护 ----
  void _onCommitted(Stroke s) {
    if (!useRaster) return;
    if (_importing) {
      final now = DateTime.now();
      if (now.difference(_lastImportBake).inMilliseconds >= 150) {
        _lastImportBake = now;
        _bake(s);
      } // 否则跳过：endImport() 全量重建补齐
      return;
    }
    _bake(s);
  }

  void _onRemoved(List<Stroke> removed) {
    if (!useRaster) return;
    if (doc.strokes.isEmpty) {
      _setRaster(_blankRaster());
    } else {
      _rebuildRaster();
    }
  }

  /// 撤销擦除恢复的笔画：z 序在中间，增量烘焙会盖错层级 → 全量重放
  ///（真机实测 9ms，60fps 预算内）。
  void _onRestored(List<Stroke> restored) {
    if (!useRaster) return;
    _rebuildRaster();
  }

  /// AI 整理批量移动：全量重放（变换可能影响任意 z 序）。
  void _onTransformed(List<Stroke> transformed, List<ui.Rect> oldBounds) {
    if (!useRaster) return;
    _rebuildRaster();
  }

  /// 实时擦除拆段：一帧里可能拆好几次，合并成**一次**全量重放（下一帧生效）。
  ///
  /// 不直接同步重放：手势期间每个 pointer 事件都会命中，叠起来会把一帧的
  /// 预算吃光；攒到帧末重放一次，反馈只晚一帧，手感不掉帧。
  void _onReplaced(List<Stroke> removed, List<Stroke> added, ui.Rect region) {
    if (!useRaster) return;
    _scheduleRebuild(); // 模式1 固定视口：整屏重放，region 用不上
  }

  void _scheduleRebuild() {
    if (_rebuildScheduled) return;
    _rebuildScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rebuildScheduled = false;
      if (_disposed) return; // 引擎已销毁（页面退出/模式切换）：不再重放、不再通知
      if (size == ui.Size.zero) return;
      if (doc.strokes.isEmpty) {
        _setRaster(_blankRaster());
      } else {
        _rebuildRaster();
      }
      notifyListeners();
    });
  }

  void _onCleared() {
    if (useRaster) _setRaster(_blankRaster());
  }

  ui.Image? _blankRaster() {
    if (size == ui.Size.zero) return null;
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    // CanvasKit 上无任何绘制指令的 picture 会在 toImageSync 抛
    // "PictureRecorder is not recording"，补一个透明 no-op。
    c.drawRect(
      const ui.Rect.fromLTWH(0, 0, 1, 1),
      ui.Paint()..color = const ui.Color(0x00000000),
    );
    return rec.endRecording().toImageSync(_pxW, _pxH);
  }

  void _bake(Stroke s) {
    if (size == ui.Size.zero) return;
    if (_raster == null) {
      // 位图丢失（首笔/改窗口/恢复现场）：全量重放，**包含新笔 s**
      //（提交钩子触发时它已在 doc.strokes 里）。
      // v0.2.2 修复：此前这里重放时跳过新笔且提前 return——空白黑板的
      // 第一笔抬笔即从位图上消失，直到下一次全量重建才回来。
      final rec = ui.PictureRecorder();
      final c = ui.Canvas(rec);
      c.drawRect(
        const ui.Rect.fromLTWH(0, 0, 1, 1),
        ui.Paint()..color = const ui.Color(0x00000000),
      );
      c.scale(dpr, dpr);
      for (final st in doc.strokes) {
        StrokeRenderer.paintStroke(c, st, complete: true);
      }
      _setRaster(rec.endRecording().toImageSync(_pxW, _pxH));
      return;
    }
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    // 注意顺序：先 1:1 拷贝旧位图（设备像素空间），再切到逻辑坐标系画新笔。
    c.drawImage(_raster!, ui.Offset.zero, ui.Paint()..filterQuality = ui.FilterQuality.low);
    c.scale(dpr, dpr);
    StrokeRenderer.paintStroke(c, s, complete: true);
    // toImageSync 已同步栅格化（旧图内容已进新图），旧图可立即释放。
    _setRaster(rec.endRecording().toImageSync(_pxW, _pxH));
  }

  void _rebuildRaster() {
    if (size == ui.Size.zero) return;
    PerfTrace.mark('raster.start');
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    c.drawRect(
      const ui.Rect.fromLTWH(0, 0, 1, 1),
      ui.Paint()..color = const ui.Color(0x00000000),
    );
    c.scale(dpr, dpr);
    for (final s in doc.strokes) {
      StrokeRenderer.paintStroke(c, s, complete: true);
    }
    _setRaster(rec.endRecording().toImageSync(_pxW, _pxH));
    PerfTrace.mark('raster.done');
    PerfTrace.report('raster');
  }

  /// 替换位图并释放旧图：每次提交/撤销都会换图，不 dispose 会把全视口
  /// 位图（390×844@3x ≈ 12MB）堆积给 GC 兜底，高频书写时 GPU 内存持续峰值。
  void _setRaster(ui.Image? img) {
    final old = _raster;
    _raster = img;
    if (old == null) return;
    // 当前帧的 picture 可能仍引用旧图；下一帧再释放。web/CanvasKit 上
    // 立刻 dispose 正在被 picture 使用的 image 会抛 null check / 白屏。
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  @override
  void dispose() {
    _disposed = true;
    doc.removeListener(notifyListeners);
    doc.onStrokeCommitted = null;
    doc.onStrokesRemoved = null;
    doc.onStrokesRestored = null;
    doc.onStrokesTransformed = null;
    doc.onStrokesReplaced = null;
    doc.onCleared = null;
    _raster?.dispose();
    _raster = null;
    super.dispose();
  }
}
