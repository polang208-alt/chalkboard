import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;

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

/// 网点笔画的圆心（7 点闭合圆且绕圆心等距）；不是网点返回 null。
Offset? dotCenterOf(AiStrokeSpec s) {
  if (s.points.length != 7 || s.points.first != s.points.last) return null;
  final cx = (s.points[0].dx + s.points[3].dx) / 2;
  final cy = (s.points[0].dy + s.points[3].dy) / 2;
  final r = math.sqrt((s.points[0].dx - cx) * (s.points[0].dx - cx) +
      (s.points[0].dy - cy) * (s.points[0].dy - cy));
  for (final p in s.points) {
    final d = math.sqrt((p.dx - cx) * (p.dx - cx) + (p.dy - cy) * (p.dy - cy));
    if ((d - r).abs() > 1e-9) return null;
  }
  return Offset(cx, cy);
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

    test('denoise：细碎纹理不再满屏出线，台阶边还在', () {
      const w = 96, h = 64;
      Uint8List noisy((int, int, int) Function(int x, int y) base) =>
          image(w, h, (x, y) {
            final n = ((x * 53 + y * 29) % 61) - 30;
            final (r, g, b) = base(x, y);
            return ((r + n).clamp(0, 255), (g + n).clamp(0, 255), (b + n).clamp(0, 255));
          });
      // 左亮右暗的台阶，两边都带 ±30 的细噪声。
      final rgba = noisy((x, y) => x < w ~/ 2 ? (220, 220, 220) : (45, 45, 45));
      final raw = sketchEdgeMask(rgba, w, h);
      final denoised = sketchEdgeMask(rgba, w, h, denoise: true);
      // 有去噪：台阶处的边还在，噪声边少很多。
      expect(near(denoised, w, w ~/ 2, h ~/ 2), isTrue);
      expect(countOn(denoised), lessThan(countOn(raw)));
      // 全是细噪声的平坦图：不去噪会出一些线，去噪后出一条都不出（或几乎不出）。
      final flat = noisy((_, __) => (128, 128, 128));
      expect(countOn(sketchEdgeMask(flat, w, h, denoise: true)),
          lessThanOrEqualTo(countOn(sketchEdgeMask(flat, w, h)) ~/ 4));
    });

    test('minArea：孤立的短边被剪掉，长边保留', () {
      const w = 128, h = 96;
      // 一条 4px 宽的长竖线（x=30..33，全高 → 两条边各 96px）
      // + 一个 8×8 的小方块（四条边连成一圈，约 28px）。
      final rgba = image(w, h, (x, y) {
        final bar = x >= 30 && x < 34;
        final dot = x >= 90 && x < 98 && y >= 40 && y < 48;
        return bar || dot ? (20, 20, 20) : (250, 250, 250);
      });
      final all = sketchEdgeMask(rgba, w, h);
      final pruned = sketchEdgeMask(rgba, w, h, minArea: 60);
      // 小方块的边被剪掉，长竖线的边还在。
      expect(near(all, w, 94, 40), isTrue, reason: '方块上边原本有线');
      expect(near(pruned, w, 94, 40), isFalse, reason: '方块被剪');
      expect(near(pruned, w, 30, 50), isTrue, reason: '长竖线保留');
      expect(countOn(pruned), lessThan(countOn(all) - 20));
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

  group('bilateralSmooth（保边去纹理）', () {
    test('噪声被抹平，明暗台阶保留', () {
      const w = 64, h = 48;
      final lum = Float32List(w * h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final n = ((x * 37 + y * 61) % 41) - 20.0; // ±20 的抖动
          lum[y * w + x] = (x < w ~/ 2 ? 220.0 : 40.0) + n;
        }
      }
      double stdOf(Float32List v, bool left) {
        var sum = 0.0, sum2 = 0.0;
        var n = 0;
        for (var y = 0; y < h; y++) {
          for (var x = left ? 3 : w ~/ 2 + 3; x < (left ? w ~/ 2 - 3 : w - 3); x++) {
            final a = v[y * w + x];
            sum += a;
            sum2 += a * a;
            n++;
          }
        }
        final m = sum / n;
        return math.sqrt(math.max(0, sum2 / n - m * m));
      }

      expect(stdOf(lum, true), greaterThan(8));
      final out = bilateralSmooth(lum, w, h, sigmaColor: 24);
      // 同一侧的噪声起伏被抹掉大半。
      expect(stdOf(out, true), lessThan(stdOf(lum, true) / 3));
      expect(stdOf(out, false), lessThan(stdOf(lum, false) / 3));
      // 台阶还在：左半还亮、右半还暗，交界附近没有被抹成一片灰。
      expect(out[24 * w + (w ~/ 2 - 2)], greaterThan(150));
      expect(out[24 * w + (w ~/ 2 + 2)], lessThan(110));
    });

    test('低对比度细纹理（2px 棋盘格 ±15）被抹平，半径 0 原样返回', () {
      const w = 48, h = 48;
      final lum = Float32List(w * h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          lum[y * w + x] = ((x ~/ 2 + y ~/ 2).isEven ? 140.0 : 110.0);
        }
      }
      expect(identical(bilateralSmooth(lum, w, h, radius: 0), lum), isTrue);
      final out = bilateralSmooth(lum, w, h, sigmaColor: 24);
      var lo = double.infinity, hi = 0.0;
      for (final v in out) {
        if (v < lo) lo = v;
        if (v > hi) hi = v;
      }
      expect(hi - lo, lessThan(40), reason: '棋盘格的明暗起伏（原 30）应被压掉大半');
    });
  });

  group('dropSmallMaskComponents', () {
    test('小碎点去掉，成块的留下，不改原数组', () {
      const w = 32, h = 32;
      final mask = Uint8List(w * h);
      // 一个 2×2 的小点（面积 4）
      for (final (x, y) in const [(2, 2), (3, 2), (2, 3), (3, 3)]) {
        mask[y * w + x] = 255;
      }
      // 一个 5×5 的块（面积 25）
      for (var y = 10; y < 15; y++) {
        for (var x = 10; x < 15; x++) {
          mask[y * w + x] = 255;
        }
      }
      final out = dropSmallMaskComponents(mask, w, h, 10);
      expect(out[2 * w + 2], 0);
      expect(out[12 * w + 12], 255);
      expect(mask[2 * w + 2], 255, reason: '原数组不变');
    });
  });

  group('文字框剔除', () {
    test('maskOutRects：框内清零、框外不动、不改原数组、越界 / 非有限矩形忽略', () {
      final mask = Uint8List(10 * 8)..fillRange(0, 80, 255);
      final out = maskOutRects(mask, 10, 8, const [Rect.fromLTRB(2, 3, 4, 5)]);
      for (var y = 0; y < 8; y++) {
        for (var x = 0; x < 10; x++) {
          final inside = x >= 2 && x <= 4 && y >= 3 && y <= 5;
          expect(out[y * 10 + x], inside ? 0 : 255, reason: '($x,$y)');
        }
      }
      expect(mask[3 * 10 + 2], 255, reason: '原数组不变');

      final outside = maskOutRects(mask, 10, 8, const [
        Rect.fromLTRB(-50, -50, -10, -10),
        Rect.fromLTRB(20, 20, 30, 30),
        Rect.fromLTRB(double.nan, 0, 1, 1),
      ]);
      expect(outside.every((v) => v == 255), isTrue);
      expect(identical(maskOutRects(mask, 10, 8, const []), mask), isTrue);
    });

    test('screentoneDots exclude：框内不出网点，框外照旧', () {
      const w = 96, h = 96;
      final dark = image(w, h, (_, __) => (10, 10, 10));
      final all = screentoneDots(dark, w, h, period: 10);
      expect(all, isNotEmpty);
      final kept = screentoneDots(dark, w, h,
          period: 10, exclude: const [Rect.fromLTRB(0, 0, 48, 96)]);
      expect(kept.length, lessThan(all.length));
      expect(kept, isNotEmpty);
      expect(kept.every((d) => d.x > 48), isTrue, reason: '只剩右半边');
      expect(
          screentoneDots(dark, w, h,
              period: 10, exclude: const [Rect.fromLTRB(0, 0, 96, 96)]),
          isEmpty);
    });
  });

  group('looksInkLines / inkLineMask（纸上墨线）', () {
    // 白纸（±4 噪声）+ 3px 宽的黑线（房子轮廓 / 直线 / 圆）。
    (Uint8List, int, int) inkDrawing() {
      const w = 160, h = 120;
      bool onLine(int x, int y) {
        final border = x < 3 || x >= w - 3 || y < 3 || y >= h - 3;
        final bar = y >= 40 && y < 43 && x > 20 && x < 140;
        final vbar = x >= 60 && x < 63 && y > 20 && y < 100;
        return border || bar || vbar;
      }

      return (image(w, h, (x, y) {
        final n = ((x * 13 + y * 7) % 9) - 4;
        if (onLine(x, y)) return (25 + n, 25 + n, 25 + n);
        return (245 + n, 242 + n, 236 + n);
      }), w, h);
    }

    test('白纸黑线：判为纸上墨线；inkLineMask 盖住墨线、不盖纸底', () {
      final (rgba, w, h) = inkDrawing();
      final p = inkLineProfile(rgba, w, h);
      expect(p.inkFrac, lessThan(0.2));
      expect(p.inkSat, lessThan(0.1));
      expect(p.thinness, lessThan(0.55));
      expect(looksInkLines(rgba, w, h), isTrue);

      final mask = inkLineMask(rgba, w, h);
      expect(mask.length, w * h);
      expect(mask[41 * w + 100], 255, reason: '横线上的像素是墨');
      expect(mask[10 * w + 100], 0, reason: '纸底不是墨');
      expect(mask.every((v) => v == 0 || v == 255), isTrue);
    });

    test('彩色照片 / 灰度照片（暗部成块）：不是纸上墨线', () {
      // 彩色：饱和的渐变 + 中间一块暗色。
      const w = 96, h = 96;
      final colorPhoto = image(w, h, (x, y) {
        final d = (x - 48) * (x - 48) + (y - 48) * (y - 48);
        if (d < 400) return (90, 60, 40);
        return (40 + x, 120 + y ~/ 2, 200 - y);
      });
      expect(looksInkLines(colorPhoto, w, h), isFalse);

      // 灰度：暗部是一大片（不是细线）。
      final grayPhoto = image(w, h, (x, y) {
        return (x > 20 && x < 70 && y > 20 && y < 70) ? (40, 40, 40) : (200, 200, 200);
      });
      expect(looksInkLines(grayPhoto, w, h), isFalse);
    });

    test('退化尺寸不是纸上墨线', () {
      expect(looksInkLines(Uint8List(4), 1, 1), isFalse);
      expect(looksInkLines(Uint8List(2 * 2 * 4), 2, 2), isFalse);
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

    test('纸上墨线：线条档走墨迹骨架化（单线居中，不是 Canny 的双边）', () {
      // 一条 3px 的竖线，白纸（像钢笔线稿）。
      const w = 96, h = 64;
      final rgba = image(
          w, h, (x, _) => (x >= 46 && x < 49) ? (20, 20, 20) : (248, 248, 248));
      expect(looksInkLines(rgba, w, h), isTrue);
      final line = sketchStrokes(rgba, w, h,
          style: SketchStyle.line,
          anchor: const Offset(48, 32),
          maxW: w.toDouble(),
          maxH: h.toDouble());
      final pts = <Offset>[for (final s in line) for (final p in s.points) p];
      expect(pts, isNotEmpty);
      // 笔画点集中在墨线中心（x≈47）附近，而不是两侧的 x≈46 / 48 两条边。
      final mid = pts.where((p) => (p.dx - 47).abs() <= 1.5).length;
      expect(mid / pts.length, greaterThan(0.8));
      // 对照：同样的图走 Canny（照片路径）会得到贴两侧的边，width 方向上有两条线。
      expect(sketchEdgeMask(rgba, w, h).where((v) => v != 0).length,
          greaterThan(pts.length));
    });

    test('纸上墨线：线条与素描给出不同的笔画（风格有效）', () {
      const w = 128, h = 96;
      // 白纸上的黑线：一条横线 + 两条竖线（3px 宽）。
      final rgba = image(w, h, (x, y) {
        final ink = (y >= 50 && y < 53 && x > 10 && x < 118) ||
            (x >= 30 && x < 33 && y > 20 && y < 86) ||
            (x >= 90 && x < 93 && y > 20 && y < 86);
        return ink ? (22, 22, 22) : (246, 243, 235);
      });
      expect(looksInkLines(rgba, w, h), isTrue);
      final line = sketchStrokes(rgba, w, h,
          style: SketchStyle.line,
          anchor: const Offset(64, 48),
          maxW: 128,
          maxH: 96);
      final tone = sketchStrokes(rgba, w, h,
          style: SketchStyle.tone,
          anchor: const Offset(64, 48),
          maxW: 128,
          maxH: 96);
      expect(line, isNotEmpty);
      expect(tone, isNotEmpty);
      // 两档的笔画几何不相同（墨迹骨架 vs XDoG 手绘线）。
      expect(tone.map((s) => s.points).toList(),
          isNot(equals(line.map((s) => s.points).toList())));
      // 都是白粉笔。
      expect(line.every((s) => s.color == SkeletonTrace.palette.first), isTrue);
      expect(tone.every((s) => s.color == SkeletonTrace.palette.first), isTrue);
    });

    test('文字框：图文页的文字不描线、不出网点，图片部分照旧', () {
      const w = 240, h = 160;
      // 纸面 + 一块深色「文字」（左上横条）+ 一块深色「图片」（右侧大圆）。
      final rgba = image(w, h, (x, y) {
        final text = x >= 16 && x < 120 && y >= 16 && y < 34;
        final dx = x - 186, dy = y - 96;
        final disc = dx * dx + dy * dy <= 44 * 44;
        return text || disc ? (30, 30, 30) : (245, 243, 235);
      });
      const textBox = Rect.fromLTRB(16, 16, 119, 33);
      bool inBox(double x, double y) =>
          x >= 16 && x <= 119 && y >= 16 && y <= 33;
      List<AiStrokeSpec> run(SketchStyle style, {List<Rect> boxes = const []}) =>
          sketchStrokes(rgba, w, h,
              style: style,
              anchor: const Offset(120, 80),
              maxW: 240,
              maxH: 160,
              textBoxes: boxes);

      // 线条：剔除前文字块边界有笔画；剔除后框里一条都没有，圆还在。
      final lineBefore = run(SketchStyle.line);
      final lineAfter = run(SketchStyle.line, boxes: const [textBox]);
      var beforeIn = 0, afterIn = 0, afterOut = 0;
      for (final s in lineBefore) {
        for (final p in s.points) {
          if (inBox(p.dx, p.dy)) beforeIn++;
        }
      }
      for (final s in lineAfter) {
        for (final p in s.points) {
          if (inBox(p.dx, p.dy)) {
            afterIn++;
          } else {
            afterOut++;
          }
        }
      }
      expect(beforeIn, greaterThan(0), reason: '剔除前文字块被描成碎线');
      expect(afterIn, 0, reason: '剔除后框内没有笔画');
      expect(afterOut, greaterThan(10), reason: '圆（图片区）的线还在');

      // 素描：文字块里有网点 / 笔画；剔除后框里既没有线也没有网点，圆里的网点还在。
      final toneBefore = run(SketchStyle.tone);
      final toneAfter = run(SketchStyle.tone, boxes: const [textBox]);
      int dotsInside(List<AiStrokeSpec> ss) => ss
          .map(dotCenterOf)
          .where((c) => c != null && inBox(c.dx, c.dy))
          .length;
      expect(dotsInside(toneBefore), greaterThan(0));
      expect(dotsInside(toneAfter), 0);
      var pointsInAfter = 0, dotsAfter = 0;
      for (final s in toneAfter) {
        if (dotCenterOf(s) != null) dotsAfter++;
        for (final p in s.points) {
          if (inBox(p.dx, p.dy)) pointsInAfter++;
        }
      }
      expect(pointsInAfter, 0, reason: '框内没有线条笔画，也没有网点');
      expect(dotsAfter, greaterThan(0), reason: '圆里的网点还在');
    });

    test('图文混排：文字框原位重写成粉笔字，图片区照旧走线条 / 素描', () {
      const w = 240, h = 160;
      // 与上一条同一张图：纸面 + 深色「文字」横条（左上）+ 深色「图片」大圆（右侧）。
      final rgba = image(w, h, (x, y) {
        final text = x >= 16 && x < 120 && y >= 16 && y < 34;
        final dx = x - 186, dy = y - 96;
        final disc = dx * dx + dy * dy <= 44 * 44;
        return text || disc ? (30, 30, 30) : (245, 243, 235);
      });
      const textBox = Rect.fromLTRB(16, 16, 119, 33);
      const textLine = 'HELLO';
      bool inBox(double x, double y) =>
          x >= 16 && x <= 119 && y >= 16 && y <= 33;
      bool inDisc(double x, double y) {
        final dx = x - 186, dy = y - 96;
        return dx * dx + dy * dy <= 60 * 60;
      }

      List<AiStrokeSpec> run(SketchStyle style,
          {bool boxes = true, bool text = false}) {
        final base = sketchStrokes(rgba, w, h,
            style: style,
            anchor: const Offset(120, 80),
            maxW: 240,
            maxH: 160,
            textBoxes: boxes ? const [textBox] : const []);
        if (!text) return base;
        return [
          ...base,
          ...sketchTextStrokes(w, h, const [(textBox, textLine)],
                  anchor: const Offset(120, 80),
                  maxW: 240,
                  maxH: 160,
                  hanziLoaded: false)
              .strokes,
        ];
      }

      int boxPoints(List<AiStrokeSpec> ss) {
        var n = 0;
        for (final s in ss) {
          for (final p in s.points) {
            if (inBox(p.dx, p.dy)) n++;
          }
        }
        return n;
      }

      int discPoints(List<AiStrokeSpec> ss) {
        var n = 0;
        for (final s in ss) {
          for (final p in s.points) {
            if (inDisc(p.dx, p.dy)) n++;
          }
        }
        return n;
      }

      for (final style in SketchStyle.values) {
        final excluded = run(style);
        final mixed = run(style, text: true);
        expect(boxPoints(excluded), 0, reason: '$style：纯剔除时框内留白');
        expect(boxPoints(mixed), greaterThan(0), reason: '$style：文字原位重写进框内');
        // 图片区照旧：圆里的笔画 / 网点一条不少。
        expect(discPoints(mixed), discPoints(excluded), reason: '$style：圆区不受影响');
        expect(discPoints(mixed), greaterThan(0), reason: '$style：圆还在画');
      }

      // 混排的文字是中文粉笔字宽度（笔宽跟字号走），不是原图被描出的空心边。
      final lineMixed = run(SketchStyle.line, text: true);
      final lineExcluded = run(SketchStyle.line);
      final textStrokes = lineMixed.length - lineExcluded.length;
      expect(textStrokes, greaterThan(0));
      // 文字行的所有点都在框内（不越框、不盖到圆上）。
      var leaked = 0;
      for (final s in lineMixed) {
        final allInBox =
            s.points.every((p) => inBox(p.dx, p.dy) || inDisc(p.dx, p.dy));
        if (!allInBox) leaked++;
      }
      expect(leaked, 0, reason: '文字笔画不越框，也不压到图片区');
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
