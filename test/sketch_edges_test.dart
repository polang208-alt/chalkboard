import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/stroke_library.dart' show AiStrokeSpec;
import 'package:chalkboard_mvp/trace/downsample.dart';
import 'package:chalkboard_mvp/trace/sketch_edges.dart';
import 'package:chalkboard_mvp/trace/sketch_pipeline.dart';
import 'package:chalkboard_mvp/trace/skeleton.dart';
import 'package:chalkboard_mvp/trace/trace_mode.dart';

import 'sketch_scene.dart';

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

    test('线稿风格保存 / 读取往返，默认线条', () {
      saveSketchStyle(SketchStyle.line);
      expect(loadSketchStyle(), SketchStyle.line);
      saveSketchStyle(SketchStyle.tone);
      expect(loadSketchStyle(), SketchStyle.tone);
      saveSketchStyle(SketchStyle.line);
    });
  });

  group('xdogLineMask', () {
    test('平坦区域（亮 / 暗）不出线：默认 τ=1 时 D 恒为 0', () {
      final bright = image(64, 64, (_, __) => (240, 240, 240));
      final dark = image(64, 64, (_, __) => (20, 20, 20));
      expect(countOn(xdogLineMask(bright, 64, 64)), 0);
      expect(countOn(xdogLineMask(dark, 64, 64)), 0);
    });

    test('白底深色矩形：暗侧边缘出线，线比 Canny 粗，内部与背景为空', () {
      const w = 96, h = 80;
      bool inside(int x, int y) => x >= 24 && x < 64 && y >= 20 && y < 56;
      final rgba =
          image(w, h, (x, y) => inside(x, y) ? (30, 30, 30) : (255, 255, 255));
      final mask = xdogLineMask(rgba, w, h);

      expect(near(mask, w, 24, 38), isTrue, reason: '左边');
      expect(near(mask, w, 44, 20), isTrue, reason: '上边');
      expect(near(mask, w, 44, 38), isFalse, reason: '矩形内部');
      expect(near(mask, w, 6, 6), isFalse, reason: '背景');
      expect(countOn(mask), greaterThan(countOn(sketchEdgeMask(rgba, w, h))),
          reason: 'XDoG 的线更粗');
    });

    test('输出只有 0 / 255；退化尺寸返回空', () {
      final rgba =
          image(64, 64, (x, _) => x < 32 ? (255, 255, 255) : (20, 20, 20));
      expect(xdogLineMask(rgba, 64, 64).every((v) => v == 0 || v == 255), isTrue);
      expect(countOn(xdogLineMask(Uint8List(4), 1, 1)), 0);
    });

    test('经典取值（τ<1、ε 为正）会把暗部整片涂满——默认不用它', () {
      // 平坦的暗灰（亮度约 0.12）：τ=0.98、ε=0.012 时 D = (1−τ)·亮度 ≈ 0.0024，
      // 软阈值后墨量过半 → 整片出线。
      final dark = image(64, 64, (_, __) => (30, 30, 30));
      expect(countOn(xdogLineMask(dark, 64, 64, tau: 0.98, epsilon: 0.012)),
          64 * 64);
      // 默认取值（τ=1、ε 为负）不会。
      expect(countOn(xdogLineMask(dark, 64, 64)), 0);
    });

    test('接骨架化：XDoG 线条能追踪成笔画', () {
      const w = 128, h = 128;
      final rgba = image(w, h, (x, y) {
        final d = math.sqrt((x - 64) * (x - 64) + (y - 64) * (y - 64));
        return d <= 40 ? (20, 20, 20) : (255, 255, 255);
      });
      final strokes = SkeletonTrace.trace(rgba, w, h,
          anchor: const Offset(64, 64),
          maxW: w.toDouble(),
          maxH: h.toDouble(),
          inkMask: xdogLineMask(rgba, w, h),
          removeRules: false,
          fitToFrame: true);
      expect(strokes, isNotEmpty);
    });
  });

  group('screentoneDots', () {
    test('全亮图：没有网点', () {
      expect(screentoneDots(image(96, 96, (_, __) => (250, 250, 250)), 96, 96),
          isEmpty);
    });

    test('全暗图：每个格点一个满网点，最近邻间距 = period', () {
      const w = 96, h = 96;
      final dots =
          screentoneDots(image(w, h, (_, __) => (10, 10, 10)), w, h, period: 10);
      expect(dots, isNotEmpty);
      for (final d in dots) {
        expect(d.radius, closeTo(10 * math.sqrt(1 / math.pi), 1e-9));
      }
      final d0 = dots.first;
      final nearest = dots
          .skip(1)
          .map((d) => math.sqrt(
              (d.x - d0.x) * (d.x - d0.x) + (d.y - d0.y) * (d.y - d0.y)))
          .reduce(math.min);
      expect(nearest, closeTo(10, 1e-6));
    });

    test('越暗网点越大', () {
      const w = 64, h = 64;
      final light =
          screentoneDots(image(w, h, (_, __) => (140, 140, 140)), w, h, period: 10);
      final dark =
          screentoneDots(image(w, h, (_, __) => (40, 40, 40)), w, h, period: 10);
      expect(light, isNotEmpty);
      expect(dark, isNotEmpty);
      expect(dark.first.radius, greaterThan(light.first.radius));
    });

    test('maxDots：网点再多也不超过上限（先加大格距）', () {
      const w = 256, h = 256;
      final dots = screentoneDots(image(w, h, (_, __) => (10, 10, 10)), w, h,
          period: 6, maxDots: 300);
      expect(dots, isNotEmpty);
      expect(dots.length, lessThanOrEqualTo(300));
    });

    test('孤点不出：只有阈值边缘的一个格点够暗', () {
      const w = 96, h = 96;
      // 格点 (5,5) 的位置（period 10 时 = 5·10/√2）。
      const cx = 5 * 10 / math.sqrt2, cy = 5 * 10 / math.sqrt2;
      Uint8List disc(double r) => image(w, h, (x, y) {
            final d = math.sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy));
            return d <= r ? (10, 10, 10) : (250, 250, 250);
          });
      // 小圆斑只盖住一个格点：不出点。
      expect(screentoneDots(disc(4), w, h, period: 10), isEmpty);
      // 大圆斑盖住相邻格点：正常出点。
      expect(screentoneDots(disc(14), w, h, period: 10), isNotEmpty);
    });

    test('退化尺寸 / 非正上限：返回空', () {
      expect(screentoneDots(Uint8List(4), 1, 1), isEmpty);
      expect(
          screentoneDots(image(32, 32, (_, __) => (0, 0, 0)), 32, 32, maxDots: 0),
          isEmpty);
    });
  });

  group('sketchStrokes（线稿管线）', () {
    const anchor = Offset(200, 150);
    List<AiStrokeSpec> run(SketchStyle style, {int maxDots = 2000}) {
      final (rgba, w, h) = sketchScene();
      return sketchStrokes(rgba, w, h,
          style: style,
          anchor: anchor,
          maxW: 320,
          maxH: 240,
          maxDots: maxDots);
    }

    /// 网点笔画：7 个点、首尾闭合、绕圆心等距。返回圆心到点的距离（不是网点则为 null）。
    double? dotRadius(AiStrokeSpec s) {
      if (s.points.length != 7 || s.points.first != s.points.last) return null;
      final cx = (s.points[0].dx + s.points[3].dx) / 2;
      final cy = (s.points[0].dy + s.points[3].dy) / 2;
      final r = math.sqrt((s.points[0].dx - cx) * (s.points[0].dx - cx) +
          (s.points[0].dy - cy) * (s.points[0].dy - cy));
      for (final p in s.points) {
        final d = math.sqrt((p.dx - cx) * (p.dx - cx) + (p.dy - cy) * (p.dy - cy));
        if ((d - r).abs() > 1e-9) return null;
      }
      return r;
    }

    test('线条档：出白粉笔笔画，全部落在内容框内', () {
      final strokes = run(SketchStyle.line);
      expect(strokes, isNotEmpty);
      for (final s in strokes) {
        expect(s.color, SkeletonTrace.palette.first);
        expect(s.points, isNotEmpty);
        for (final p in s.points) {
          expect(p.dx, inInclusiveRange(anchor.dx - 160, anchor.dx + 160));
          expect(p.dy, inInclusiveRange(anchor.dy - 120, anchor.dy + 120));
        }
      }
    });

    test('素描档 = 线条 + 网点：网点数与 screentoneDots 一致，笔画比线条档多', () {
      final (rgba, w, h) = sketchScene();
      // 480×360 不超过 maxSide 768：管线里不发生下采样，网点口径与这里一致。
      final (small, sw, sh) = downsampleRgba(rgba, w, h, 768);
      expect(identical(small, rgba), isTrue);
      final expected = screentoneDots(small, sw, sh, maxDots: 2000).length;
      expect(expected, greaterThan(0));

      final line = run(SketchStyle.line);
      final tone = run(SketchStyle.tone);
      final dots = tone.where((s) => dotRadius(s) != null).length;
      expect(dots, expected);
      expect(tone.length, greaterThan(line.length));
    });

    test('素描档：网点是闭合小圆圈，半径不小于 0.6', () {
      final tone = run(SketchStyle.tone);
      final dots = [
        for (final s in tone)
          if (dotRadius(s) != null) dotRadius(s)!
      ];
      expect(dots, isNotEmpty);
      for (final r in dots) {
        expect(r, greaterThanOrEqualTo(0.6 - 1e-9));
      }
      // 与线条同一支白粉笔。
      expect(tone.every((s) => s.color == SkeletonTrace.palette.first), isTrue);
    });

    test('maxDots 上限被遵守', () {
      final tone = run(SketchStyle.tone, maxDots: 50);
      final dots = tone.where((s) => dotRadius(s) != null).length;
      expect(dots, greaterThan(0));
      expect(dots, lessThanOrEqualTo(50));
    });

    test('纯色图 / 退化尺寸：不崩', () {
      // 全亮：两档都为空（没有边缘，也没有暗部）。
      final bright = image(96, 96, (_, __) => (250, 250, 250));
      for (final style in SketchStyle.values) {
        expect(
            sketchStrokes(bright, 96, 96,
                style: style, anchor: anchor, maxW: 320, maxH: 240),
            isEmpty,
            reason: '$style');
      }
      // 平坦的中灰：没有边缘可描，但暗部该有网点——素描档只剩网点。
      final gray = image(96, 96, (_, __) => (128, 128, 128));
      expect(
          sketchStrokes(gray, 96, 96,
              style: SketchStyle.line, anchor: anchor, maxW: 320, maxH: 240),
          isEmpty);
      final tone = sketchStrokes(gray, 96, 96,
          style: SketchStyle.tone, anchor: anchor, maxW: 320, maxH: 240);
      expect(tone, isNotEmpty);
      expect(tone.every((s) => dotRadius(s) != null), isTrue);
      // 退化尺寸。
      expect(
          sketchStrokes(Uint8List(4), 1, 1,
              style: SketchStyle.tone, anchor: anchor, maxW: 320, maxH: 240),
          isEmpty);
    });
  });
}
