import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/skeleton.dart' as skel;

/// 生成白底 + 手绘笔画测试图。
Uint8List _img(int w, int h, List<List<int>> lines, {int thickness = 4}) {
  final px = Uint8List(w * h * 4);
  for (var i = 0; i < w * h; i++) {
    px[i * 4] = 245;
    px[i * 4 + 1] = 245;
    px[i * 4 + 2] = 240;
    px[i * 4 + 3] = 255;
  }
  void set(int x, int y) {
    if (x < 0 || y < 0 || x >= w || y >= h) return;
    final i = (y * w + x) * 4;
    px[i] = 40;
    px[i + 1] = 40;
    px[i + 2] = 40;
  }

  for (final line in lines) {
    final x0 = line[0], y0 = line[1], x1 = line[2], y1 = line[3];
    const steps = 400;
    for (var s = 0; s <= steps; s++) {
      final x = (x0 + (x1 - x0) * s / steps).round();
      final y = (y0 + (y1 - y0) * s / steps).round();
      for (var dy = 0; dy < thickness; dy++) {
        for (var dx = 0; dx < thickness; dx++) {
          set(x + dx, y + dy);
        }
      }
    }
  }
  return px;
}

Uint8List _maskFrom(Uint8List rgba) {
  final mask = Uint8List(rgba.lengthInBytes ~/ 4);
  for (var i = 0; i < mask.length; i++) {
    if (rgba[i * 4] < 128) mask[i] = 255;
  }
  return mask;
}

void main() {
  group('SkeletonTrace.trace inkMask 路径（本地模型推理）', () {
    const w = 160, h = 160;
    final lines = [
      <int>[20, 30, 140, 30], // 横线
      <int>[80, 30, 80, 130], // 竖线（T 形）
    ];
    final rgba = _img(w, h, lines);
    final mask = _maskFrom(rgba);

    test('掩码直用：绕过 Otsu 二值化，笔画照常产出且覆盖内容', () {
      final strokes = skel.SkeletonTrace.trace(
        rgba, w, h,
        anchor: Offset.zero,
        maxW: 160, maxH: 160,
        inkMask: mask,
      );
      expect(strokes, isNotEmpty);
      // 去横线后 T 形中的竖线保留：直线经 RDP 简化后每笔最少 2 点，
      // 全部点落在 fit 映射后的画布范围内（anchor 为原点）。
      final allPts = strokes.expand((s) => s.points).toList();
      expect(allPts.length, greaterThanOrEqualTo(2));
      for (final p in allPts) {
        expect(p.dx, inInclusiveRange(-160, 160));
        expect(p.dy, inInclusiveRange(-160, 160));
      }
      // 最长笔画应接近竖线原长（~96px 去横线损耗后 ≥ 60）
      final longest = strokes
          .map((s) => s.points.last.distance)
          .reduce((a, b) => a > b ? a : b);
      expect(longest, greaterThan(60.0));
    });

    test('与 Otsu 路径产出笔画数同量级（本地/降级行为一致）', () {
      final viaMask = skel.SkeletonTrace.trace(
        rgba, w, h,
        anchor: Offset.zero,
        maxW: 160, maxH: 160,
        inkMask: mask,
      );
      final viaOtsu = skel.SkeletonTrace.trace(
        rgba, w, h,
        anchor: Offset.zero,
        maxW: 160, maxH: 160,
      );
      expect(viaMask, isNotEmpty);
      expect(viaOtsu, isNotEmpty);
      expect((viaMask.length - viaOtsu.length).abs(), lessThanOrEqualTo(2));
    });

    test('全空掩码 → 无笔画不崩', () {
      final empty = Uint8List(w * h);
      final strokes = skel.SkeletonTrace.trace(
        rgba, w, h,
        anchor: Offset.zero,
        maxW: 160, maxH: 160,
        inkMask: empty,
      );
      expect(strokes, isEmpty);
    });
  });
}
