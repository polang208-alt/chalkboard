import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/downsample.dart';
import 'package:chalkboard_mvp/trace/sketch_edges.dart';
import 'package:chalkboard_mvp/trace/skeleton.dart';

Uint8List solid(int w, int h, (int, int, int) c) {
  final out = Uint8List(w * h * 4);
  for (var i = 0; i < w * h; i++) {
    out[i * 4] = c.$1;
    out[i * 4 + 1] = c.$2;
    out[i * 4 + 2] = c.$3;
    out[i * 4 + 3] = 255;
  }
  return out;
}

void main() {
  group('downsampleRgba', () {
    test('长边不超过上限：原样返回', () {
      final src = solid(400, 300, (10, 20, 30));
      final (out, w, h) = downsampleRgba(src, 400, 300, 768);
      expect(identical(out, src), isTrue);
      expect((w, h), (400, 300));
    });

    test('曾经必崩的尺寸：不再抛异常，输出在上限内', () {
      // 旧实现（固定步长 2）在这些尺寸上窗口越界 → r ~/ 0。
      const cases = <(int, int, int)>[
        (1280, 720, 768),
        (1600, 1600, 768),
        (1920, 1080, 768),
        (1153, 1153, 768),
        (1536, 1152, 768),
        (900, 900, 512),
        (1024, 1024, 512),
        (4000, 10, 768),
        (10, 4000, 768),
        (769, 100, 768),
        (1, 2000, 768),
      ];
      for (final (w, h, maxSide) in cases) {
        final (out, nw, nh) =
            downsampleRgba(solid(w, h, (200, 100, 50)), w, h, maxSide);
        expect(nw, greaterThanOrEqualTo(1), reason: '$w×$h');
        expect(nh, greaterThanOrEqualTo(1), reason: '$w×$h');
        expect(nw > nh ? nw : nh, lessThanOrEqualTo(maxSide), reason: '$w×$h');
        expect(out.length, nw * nh * 4, reason: '$w×$h');
      }
    });

    test('纯色图下采样后仍是纯色', () {
      final (out, nw, nh) =
          downsampleRgba(solid(1280, 720, (200, 100, 50)), 1280, 720, 768);
      for (var i = 0; i < nw * nh; i++) {
        expect(out[i * 4], 200);
        expect(out[i * 4 + 1], 100);
        expect(out[i * 4 + 2], 50);
        expect(out[i * 4 + 3], 255);
      }
    });

    test('4×4 → 2×2：每个输出是 2×2 块的平均', () {
      final src = Uint8List(4 * 4 * 4);
      for (var y = 0; y < 4; y++) {
        for (var x = 0; x < 4; x++) {
          final i = (y * 4 + x) * 4;
          src[i] = x * 40 + y * 4; // 左上 0，右上 160+…，每块四个值不同
          src[i + 1] = 0;
          src[i + 2] = 0;
          src[i + 3] = 255;
        }
      }
      final (out, nw, nh) = downsampleRgba(src, 4, 4, 2);
      expect((nw, nh), (2, 2));
      // 左上块：x∈{0,1}, y∈{0,1} → (0+40+4+44)/4 = 22
      expect(out[0], 22);
      // 右上块：x∈{2,3}, y∈{0,1} → (80+120+84+124)/4 = 102
      expect(out[4], 102);
    });

    test('整条线稿管线在 1280×720 上跑通（回归：旧实现这里直接崩）', () {
      const w = 1280, h = 720;
      final rgba = Uint8List(w * h * 4);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final i = (y * w + x) * 4;
          final inBox = x > 300 && x < 900 && y > 150 && y < 560;
          final v = inBox ? 30 : 240;
          rgba[i] = v;
          rgba[i + 1] = v;
          rgba[i + 2] = v;
          rgba[i + 3] = 255;
        }
      }
      final (small, sw, sh) = downsampleRgba(rgba, w, h, 768);
      final mask = sketchEdgeMask(small, sw, sh);
      final strokes = SkeletonTrace.trace(small, sw, sh,
          anchor: const Offset(195, 400),
          maxW: 390,
          maxH: 500,
          inkMask: mask,
          removeRules: false,
          fitToFrame: true);
      expect(strokes, isNotEmpty);
    });

    test('downsampleSize 与 downsampleRgba 的输出尺寸一致（文字映射同口径）', () {
      const cases = <(int, int, int)>[
        (549, 441, 768),
        (1328, 1992, 768),
        (1920, 1080, 768),
        (1600, 1600, 768),
        (769, 100, 768),
        (900, 900, 512),
        (0, 10, 768),
      ];
      for (final (w, h, maxSide) in cases) {
        final (sw, sh) = downsampleSize(w, h, maxSide);
        if (w <= 0 || h <= 0) {
          expect((sw, sh), (w, h), reason: '$w x $h');
          continue;
        }
        final (_, rw, rh) = downsampleRgba(Uint8List(w * h * 4), w, h, maxSide);
        expect((sw, sh), (rw, rh), reason: '$w x $h → $maxSide');
      }
    });
  });
}
