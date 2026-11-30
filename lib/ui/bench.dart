import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';

import '../document/board_document.dart';
import '../engine/board_engine.dart';
import '../engine/stroke.dart';
import '../infinite/infinite_engine.dart';

class BenchResult {
  final double avgMs;
  final double p95Ms;
  final double maxMs;
  final int frames;
  final int strokeCount;
  final int pointCount;
  final int rebuildMs; // 模式1：undo 全量重绘
  final int chunkRendered; // 模式2：chunk 烘焙次数
  final int chunkMs; // 模式2：chunk 烘焙累计耗时
  const BenchResult({
    required this.avgMs,
    required this.p95Ms,
    required this.maxMs,
    required this.frames,
    required this.strokeCount,
    required this.pointCount,
    required this.rebuildMs,
    this.chunkRendered = 0,
    this.chunkMs = 0,
  });
}

BenchResult _stats(
  List<FrameTiming> timings,
  int frames0,
  int strokeCount,
  int pointCount, {
  int rebuildMs = 0,
  int chunkRendered = 0,
  int chunkMs = 0,
}) {
  final spans = timings
      .skip(20) // 跳过预热（shader 编译/首帧）
      .map((t) => t.totalSpan.inMicroseconds / 1000.0)
      .toList()
    ..sort();
  if (spans.isEmpty) {
    return BenchResult(
      avgMs: 0, p95Ms: 0, maxMs: 0, frames: 0,
      strokeCount: strokeCount, pointCount: pointCount,
      rebuildMs: rebuildMs, chunkRendered: chunkRendered, chunkMs: chunkMs,
    );
  }
  final avg = spans.reduce((a, b) => a + b) / spans.length;
  final p95 = spans[(spans.length * 0.95).floor().clamp(0, spans.length - 1)];
  final max = spans.last;
  return BenchResult(
    avgMs: avg, p95Ms: p95, maxMs: max, frames: spans.length,
    strokeCount: strokeCount, pointCount: pointCount,
    rebuildMs: rebuildMs, chunkRendered: chunkRendered, chunkMs: chunkMs,
  );
}

/// 模式1手感基准：走真实渲染管线（begin -> extend(每帧3点) -> end -> 烘焙），
/// 测帧总耗时（build+raster）。画完保留笔迹，可直观看到 60 条粉笔曲线。
Future<BenchResult> runBenchmark(BoardEngine engine) async {
  try {
    return await _runBenchmarkImpl(engine);
  } catch (e, s) {
    // ignore: avoid_print
    print('BENCH ERROR: $e\n$s');
    rethrow;
  }
}

Future<BenchResult> _runBenchmarkImpl(BoardEngine engine) async {
  final timings = <FrameTiming>[];
  void cb(List<FrameTiming> l) => timings.addAll(l);
  SchedulerBinding.instance.addTimingsCallback(cb);

  engine.clearBoard();
  final rand = math.Random(11);
  const strokeCount = 60;
  const ptsPerStroke = 18;
  const ptsPerFrame = 3;
  var pointCount = 0;
  const style = StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 6.0);

  for (var s = 0; s < strokeCount; s++) {
    final x0 = 30 + rand.nextDouble() * 300;
    final y0 = 90 + rand.nextDouble() * 560;
    final amp = 18 + rand.nextDouble() * 46;
    final phase = rand.nextDouble() * 6.283;
    engine.beginStroke(ui.Offset(x0, y0), 0.5, style, simulatedPressure: true);
    for (var p = 1; p < ptsPerStroke; p += ptsPerFrame) {
      for (var k = 0; k < ptsPerFrame && p + k < ptsPerStroke; k++) {
        final t = (p + k) / (ptsPerStroke - 1);
        final x = x0 + t * 220;
        final y = y0 + amp * math.sin(t * 3.6 + phase);
        engine.extendStroke(ui.Offset(x, y), 0.4 + 0.3 * (0.5 + 0.5 * math.sin(t * 9 + phase)));
        pointCount++;
      }
      await SchedulerBinding.instance.endOfFrame;
    }
    engine.endStroke();
  }
  await SchedulerBinding.instance.endOfFrame;
  await Future<void>.delayed(const Duration(milliseconds: 150));
  SchedulerBinding.instance.removeTimingsCallback(cb);

  final rebuild = engine.rebuildNow();
  final res = _stats(timings, 0, strokeCount, pointCount,
      rebuildMs: rebuild.inMilliseconds);
  // ignore: avoid_print
  print('BENCH RESULT: avg=${res.avgMs.toStringAsFixed(2)}ms p95=${res.p95Ms.toStringAsFixed(2)}ms max=${res.maxMs.toStringAsFixed(2)}ms frames=${res.frames} strokes=$strokeCount points=$pointCount rebuild=${rebuild.inMilliseconds}ms');
  return res;
}

/// 模式2基准：同样 60 笔走无限画布管线（chunk 失效/懒重建 + 矢量兜底），
/// 之后平移扫掠 120 帧——测 chunk 命中后的"纯 blit"平移成本。
Future<BenchResult> runInfiniteBenchmark(InfiniteEngine engine) async {
  final timings = <FrameTiming>[];
  void cb(List<FrameTiming> l) => timings.addAll(l);
  SchedulerBinding.instance.addTimingsCallback(cb);

  engine.clear();
  engine.camera.reset(); // scale 1、pan 0：可见世界 = 视口
  final rand = math.Random(11);
  const strokeCount = 60;
  const ptsPerStroke = 18;
  const ptsPerFrame = 3;
  var pointCount = 0;
  const style = StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 6.0);

  for (var s = 0; s < strokeCount; s++) {
    final x0 = 20 + rand.nextDouble() * 340;
    final y0 = 60 + rand.nextDouble() * 720;
    final amp = 18 + rand.nextDouble() * 46;
    final phase = rand.nextDouble() * 6.283;
    engine.beginStroke(ui.Offset(x0, y0), 0.5, style, simulatedPressure: true);
    for (var p = 1; p < ptsPerStroke; p += ptsPerFrame) {
      for (var k = 0; k < ptsPerFrame && p + k < ptsPerStroke; k++) {
        final t = (p + k) / (ptsPerStroke - 1);
        engine.extendStroke(
          ui.Offset(x0 + t * 220, y0 + amp * math.sin(t * 3.6 + phase)),
          0.4 + 0.3 * (0.5 + 0.5 * math.sin(t * 9 + phase)),
        );
        pointCount++;
      }
      await SchedulerBinding.instance.endOfFrame;
    }
    engine.endStroke();
  }
  await SchedulerBinding.instance.endOfFrame;
  await Future<void>.delayed(const Duration(milliseconds: 250)); // chunk 预热

  // 平移扫掠：来回 120 帧（进入新 chunk = 渲染预算压力；回到已缓存区 = 纯 blit）
  for (var i = 0; i < 80; i++) {
    engine.panBy(ui.Offset(i.isEven ? 30.0 : -30.0, (i % 7 - 3) * 6.0));
    await SchedulerBinding.instance.endOfFrame;
  }
  for (var i = 0; i < 40; i++) {
    engine.panBy(ui.Offset(i.isEven ? -30.0 : 30.0, 0));
    await SchedulerBinding.instance.endOfFrame;
  }
  await Future<void>.delayed(const Duration(milliseconds: 200));
  SchedulerBinding.instance.removeTimingsCallback(cb);

  final cache = engine.cache;
  final chunkMs = cache?.totalRenderMs.round() ?? 0;
  final chunkN = cache?.renderedCount ?? 0;
  final res = _stats(timings, 0, strokeCount, pointCount,
      chunkRendered: chunkN, chunkMs: chunkMs);
  // ignore: avoid_print
  print('BENCH2 RESULT: avg=${res.avgMs.toStringAsFixed(2)}ms p95=${res.p95Ms.toStringAsFixed(2)}ms max=${res.maxMs.toStringAsFixed(2)}ms frames=${res.frames} strokes=$strokeCount points=$pointCount chunks=$chunkN chunkMs=$chunkMs cached=${cache?.cachedCount} evicted=${cache?.evictedCount}');
  return res;
}

/// 首屏涂鸦（世界坐标原点附近，~300x500）。
void seedDemoScribbles(BoardDocument doc, {ui.Offset origin = ui.Offset.zero}) {
  try {
    _seedDemoScribblesImpl(doc, origin);
  } catch (e, s) {
    // ignore: avoid_print
    print('SEED ERROR: $e\n$s');
  }
}

void _seedDemoScribblesImpl(BoardDocument doc, ui.Offset o) {
  const white = StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 6.0);
  const yellow = StrokeStyle(color: ui.Color(0xFFEBD65A), size: 5.0);

  ui.Offset at(double x, double y) => ui.Offset(o.dx + x, o.dy + y);

  void line(StrokeStyle st, ui.Offset a, ui.Offset b) {
    doc.beginStroke(a, .55, st, simulatedPressure: true);
    doc.extendStroke(ui.Offset.lerp(a, b, .5)!, .48);
    doc.extendStroke(b, .55);
    doc.endStroke();
  }

  // 坐标轴
  line(white, at(40, 600), at(336, 600));
  line(white, at(64, 420), at(64, 668));

  // 正弦曲线
  doc.beginStroke(at(72, 520), .6, white, simulatedPressure: true);
  for (var x = 72; x <= 330; x += 8) {
    doc.extendStroke(
      at(x.toDouble(), 520 + 54 * math.sin((x - 72) * 0.045)),
      .45 + .2 * math.sin(x * .1),
    );
  }
  doc.endStroke();

  // 圆（黄粉笔）
  doc.beginStroke(at(318, 240), .55, yellow, simulatedPressure: true);
  for (var i = 1; i <= 44; i++) {
    final a = i / 44 * 6.28318;
    doc.extendStroke(at(250 + 68 * math.cos(a), 240 + 68 * math.sin(a)), .55);
  }
  doc.endStroke();

  // 交叉线 / 下划线
  line(yellow, at(60, 240), at(150, 330));
  line(yellow, at(150, 240), at(60, 330));
  line(white, at(180, 690), at(330, 690));
  line(white, at(180, 712), at(300, 712));
}

/// 无限画布种子：三簇涂鸦散布在世界里（演示平移/缩放/AI 圈注）。
void seedSpreadScribbles(BoardDocument doc) {
  seedDemoScribbles(doc, origin: const ui.Offset(-560, -260));
  seedDemoScribbles(doc, origin: const ui.Offset(-40, -20));
  seedDemoScribbles(doc, origin: const ui.Offset(420, 340));
}
