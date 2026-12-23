import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/sketch_edges.dart';
import 'package:chalkboard_mvp/trace/skeleton.dart';
import 'package:chalkboard_mvp/trace/trace_mode.dart';

/// 造一张 RGBA 图：fill 返回该像素的 (r, g, b)。
Uint8List image(int w, int h, (int, int, int) Function(int x, int y) fill) {
  final out = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final (r, g, b) = fill(x, y);
      final i = (y * w + x) * 4;
      out[i] = r;
      out[i + 1] = g;
      out[i + 2] = b;
      out[i + 3] = 255;
    }
  }
  return out;
}

int countOn(Uint8List mask) {
  var n = 0;
  for (final v in mask) {
    if (v != 0) n++;
  }
  return n;
}

/// (x, y) 的 3×3 邻域里有没有边缘。
bool near(Uint8List mask, int w, int x, int y) {
  for (var dy = -1; dy <= 1; dy++) {
    for (var dx = -1; dx <= 1; dx++) {
      if (mask[(y + dy) * w + (x + dx)] != 0) return true;
    }
  }
  return false;
}

void main() {
  group('sketchEdgeMask', () {
    test('纯色图：一条线都不出', () {
      final rgba = image(64, 48, (_, __) => (200, 200, 200));
      final mask = sketchEdgeMask(rgba, 64, 48);
      expect(mask.length, 64 * 48);
      expect(countOn(mask), 0);
    });

    test('输出只有 0 / 255', () {
      final rgba = image(64, 64, (x, y) => x < 32 ? (255, 255, 255) : (20, 20, 20));
      final mask = sketchEdgeMask(rgba, 64, 64);
      expect(mask.every((v) => v == 0 || v == 255), isTrue);
    });

    test('白底上的深色矩形：只在边界出线，内部与远处为空', () {
      const w = 96, h = 80;
      bool inside(int x, int y) => x >= 24 && x < 64 && y >= 20 && y < 56;
      final rgba = image(w, h, (x, y) => inside(x, y) ? (30, 30, 30) : (255, 255, 255));
      final mask = sketchEdgeMask(rgba, w, h);

      // 四条边都有线。
      expect(near(mask, w, 24, 38), isTrue, reason: '左边');
      expect(near(mask, w, 63, 38), isTrue, reason: '右边');
      expect(near(mask, w, 44, 20), isTrue, reason: '上边');
      expect(near(mask, w, 44, 55), isTrue, reason: '下边');
      // 内部、远处没有线。
      expect(near(mask, w, 44, 38), isFalse, reason: '矩形内部');
      expect(near(mask, w, 6, 6), isFalse, reason: '背景');
      // 线很细：远少于矩形的面积。
      expect(countOn(mask), lessThan(24 * 36));
    });

    test('低对比度噪点：不出线（阈值有下限）', () {
      const w = 96, h = 96;
      final rgba = image(w, h, (x, y) {
        final n = 128 + ((x * 73 + y * 151) % 9) - 4; // ±4 的抖动
        return (n, n, n);
      });
      expect(countOn(sketchEdgeMask(rgba, w, h)), 0);
    });

    test('彩色边界（红 / 蓝）也能出线：看的是明暗差，不只是灰度', () {
      const w = 64, h = 64;
      // 两种颜色亮度接近（红 76、蓝 29 差得不多，但绿通道差很多）。
      final rgba = image(w, h, (x, _) => x < 32 ? (220, 30, 30) : (30, 30, 220));
      final mask = sketchEdgeMask(rgba, w, h);
      expect(near(mask, w, 32, 32), isTrue);
    });

    test('太小 / 退化尺寸：返回空掩码，不崩', () {
      expect(sketchEdgeMask(Uint8List(4), 1, 1).length, 1);
      expect(countOn(sketchEdgeMask(Uint8List(2 * 2 * 4), 2, 2)), 0);
    });

    test('接骨架化：一个圆 → 沿圆周的线条笔画', () {
      const w = 128, h = 128, cx = 64.0, cy = 64.0, r = 40.0;
      final rgba = image(w, h, (x, y) {
        final d = math.sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy));
        return d <= r ? (20, 20, 20) : (255, 255, 255);
      });
      final mask = sketchEdgeMask(rgba, w, h);
      // 与线稿档位同一口径：按整幅图等比映射（这里 1:1）、不去长直线。
      final strokes = SkeletonTrace.trace(rgba, w, h,
          anchor: const Offset(cx, cy),
          maxW: w.toDouble(),
          maxH: h.toDouble(),
          inkMask: mask,
          removeRules: false,
          fitToFrame: true);
      expect(strokes, isNotEmpty);

      final pts = <Offset>[for (final s in strokes) ...s.points];
      expect(pts.length, greaterThan(20));
      var off = 0;
      for (final p in pts) {
        final d = math.sqrt((p.dx - cx) * (p.dx - cx) + (p.dy - cy) * (p.dy - cy));
        if ((d - r).abs() > 3) off++;
      }
      // 笔画点基本都贴着圆周（骨架化的中心线允许 1–2px 的抖动）。
      expect(off / pts.length, lessThan(0.1));
    });

    test('笔画是中心线：粗黑条的线稿落在条的两侧边缘，而不是条内填满', () {
      const w = 96, h = 64;
      // 一条 12px 粗的竖条。
      final rgba = image(w, h, (x, _) => (x >= 42 && x < 54) ? (10, 10, 10) : (255, 255, 255));
      final mask = sketchEdgeMask(rgba, w, h);
      final strokes = SkeletonTrace.trace(rgba, w, h,
          anchor: const Offset(48, 32),
          maxW: w.toDouble(),
          maxH: h.toDouble(),
          inkMask: mask,
          removeRules: false,
          fitToFrame: true);
      final pts = <Offset>[for (final s in strokes) ...s.points];
      expect(pts, isNotEmpty);
      // 线条集中在 x≈42 与 x≈53 两侧；条的正中间几乎没有点。
      final mid = pts.where((p) => p.dx > 45 && p.dx < 51).length;
      expect(mid / pts.length, lessThan(0.2));
    });
  });

  group('TraceMode.sketch', () {
    test('保存 / 读取往返，默认仍是临摹', () {
      saveTraceMode(TraceMode.lineArt);
      expect(loadTraceMode(), TraceMode.lineArt);
      saveTraceMode(TraceMode.sketch);
      expect(loadTraceMode(), TraceMode.sketch);
      saveTraceMode(TraceMode.transcribe);
      expect(loadTraceMode(), TraceMode.transcribe);
      saveTraceMode(TraceMode.lineArt);
    });

    test('标签', () {
      expect(labelOf(TraceMode.sketch), '线稿素描');
      expect(labelOf(TraceMode.lineArt), '手写临摹');
      expect(labelOf(TraceMode.transcribe), '誊写重写');
    });
  });
}
