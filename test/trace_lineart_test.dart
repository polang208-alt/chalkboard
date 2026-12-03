import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/skeleton.dart' as skel;

/// 生成 RGBA 测试图：底色 + 若干指定颜色的笔画线段。
Uint8List _img(
  int w,
  int h,
  List<int> bg, {
  List<List<int>> lines = const [],
  int thickness = 3,
}) {
  final px = Uint8List(w * h * 4);
  void set(int x, int y, List<int> c) {
    if (x < 0 || y < 0 || x >= w || y >= h) return;
    final i = (y * w + x) * 4;
    px[i] = c[0];
    px[i + 1] = c[1];
    px[i + 2] = c[2];
    px[i + 3] = 255;
  }

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      set(x, y, bg);
    }
  }
  for (final line in lines) {
    // line = [x0, y0, x1, y1, r, g, b]
    final x0 = line[0], y0 = line[1], x1 = line[2], y1 = line[3];
    final c = [line[4], line[5], line[6]];
    final steps = 400;
    for (var s = 0; s <= steps; s++) {
      final x = (x0 + (x1 - x0) * s / steps).round();
      final y = (y0 + (y1 - y0) * s / steps).round();
      for (var dy = 0; dy < thickness; dy++) {
        for (var dx = 0; dx < thickness; dx++) {
          set(x + dx, y + dy, c);
        }
      }
    }
  }
  return px;
}

void main() {
  group('looksLikeLineArt（线稿/色块路由门）', () {
    test('白底黑线 → 线稿', () {
      final rgba = _img(160, 160, [245, 245, 240], lines: [
        [10, 30, 150, 30, 40, 40, 40],
        [30, 80, 120, 140, 40, 40, 40],
      ]);
      expect(skel.SkeletonTrace.looksLikeLineArt(rgba, 160, 160), isTrue);
    });

    test('整幅彩色块 → 非线稿（走 VTracer）', () {
      // 饱和色占满 >45%，前景高饱和
      final rgba = _img(120, 120, [220, 40, 40]);
      expect(skel.SkeletonTrace.looksLikeLineArt(rgba, 120, 120), isFalse);
    });

    test('白纸蓝黑墨水（前景饱和度高）→ 仍判线稿（paper-like 分支）', () {
      final rgba = _img(160, 160, [252, 250, 245], lines: [
        [15, 40, 145, 40, 25, 25, 100],
        [20, 90, 140, 130, 25, 25, 100],
      ]);
      expect(skel.SkeletonTrace.looksLikeLineArt(rgba, 160, 160), isTrue);
    });

    test('纯白空图 → 非线稿（无前景不描摹）', () {
      final rgba = _img(100, 100, [255, 255, 255]);
      expect(skel.SkeletonTrace.looksLikeLineArt(rgba, 100, 100), isFalse);
    });

    test('深底浅字（黑板照片）→ 判线稿 + isDarkBoardPhoto 命中', () {
      // 深绿黑板底 + 浅灰字迹
      final rgba = _img(160, 160, [52, 60, 48], lines: [
        [15, 30, 145, 30, 190, 196, 194],
        [20, 90, 140, 130, 165, 170, 168],
      ]);
      expect(skel.SkeletonTrace.isDarkBoardPhoto(rgba, 160, 160), isTrue);
      expect(skel.SkeletonTrace.looksLikeLineArt(rgba, 160, 160), isTrue);
    });

    test('深底但大面积亮（暗房照片）→ 非深底手写', () {
      // 暗底但亮区占 50%（超过 0.40 上限）：不是手写字，交给彩色路径
      final rgba = _img(100, 100, [40, 40, 40], lines: [
        [0, 0, 99, 99, 220, 220, 220],
      ], thickness: 80);
      expect(skel.SkeletonTrace.isDarkBoardPhoto(rgba, 100, 100), isFalse);
    });

    test('invertRgba 逐通道反相且 alpha 不变', () {
      final rgba = Uint8List.fromList([10, 20, 30, 255, 200, 100, 50, 128]);
      final out = skel.SkeletonTrace.invertRgba(rgba);
      expect(out, [245, 235, 225, 255, 55, 155, 205, 128]);
    });
  });
}
