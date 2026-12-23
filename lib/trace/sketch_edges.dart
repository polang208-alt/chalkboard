import 'dart:math' as math;
import 'dart:typed_data';

/// 照片 / 画作 → 线稿掩码（0 / 255）：纯 Dart 的 Canny 边缘检测。
///
/// 管线：灰度 → 高斯模糊（可分离）→ Sobel 梯度 → 非极大值抑制 → 滞后阈值。
///
/// 与墨迹分割（ONNX）不同：这里不判断「什么是墨」，只找明暗 / 颜色边界，
/// 所以彩色照片、油画、风景照也能转成线条。输出与 `SkeletonTrace.trace` 的
/// `inkMask` 口径一致（w×h 的 0/255 掩码），骨架化与笔画追踪完全复用。
///
/// 阈值：对非极大值抑制后的梯度做 Otsu 分割（强轮廓 / 弱纹理两类），再给一个
/// 下限 [minHigh]——纯色图与低对比度噪点不会满屏出线。
///
/// 复杂度 O(w·h·r)（r = 模糊半径）。请在 ≤768 的图上跑：768×768 在手机上约
/// 百毫秒级，更大的图先下采样（纯 Dart 逐像素循环会明显卡顿）。
Uint8List sketchEdgeMask(
  Uint8List rgba,
  int w,
  int h, {
  double sigma = 1.4,
  int minHigh = 56,
  double lowRatio = 0.4,
}) {
  final n = w * h;
  final out = Uint8List(n);
  if (w < 3 || h < 3) return out;

  // 1. 灰度（Rec.601 亮度）。
  final gray = Float32List(n);
  for (var i = 0; i < n; i++) {
    final s = i * 4;
    gray[i] = rgba[s] * 0.299 + rgba[s + 1] * 0.587 + rgba[s + 2] * 0.114;
  }

  // 2. 高斯模糊：压掉纹理噪点，边缘位置基本不动。
  final blur = _gaussian(gray, w, h, sigma);

  // 3. Sobel 梯度与方向（方向量化成 4 档：0 / 45 / 90 / 135 度）。
  final mag = Float32List(n);
  final dir = Uint8List(n);
  for (var y = 1; y < h - 1; y++) {
    var i = y * w + 1;
    for (var x = 1; x < w - 1; x++, i++) {
      final tl = blur[i - w - 1], t = blur[i - w], tr = blur[i - w + 1];
      final l = blur[i - 1], r = blur[i + 1];
      final bl = blur[i + w - 1], b = blur[i + w], br = blur[i + w + 1];
      final gx = (tr + 2 * r + br) - (tl + 2 * l + bl);
      final gy = (bl + 2 * b + br) - (tl + 2 * t + tr);
      final m = math.sqrt(gx * gx + gy * gy);
      mag[i] = m;
      if (m <= 0) continue;
      final ax = gx.abs(), ay = gy.abs();
      if (ay <= ax * 0.4142) {
        dir[i] = 0; // 梯度水平 → 沿左右比较
      } else if (ax <= ay * 0.4142) {
        dir[i] = 2; // 梯度竖直 → 沿上下比较
      } else {
        dir[i] = (gx > 0) == (gy > 0) ? 1 : 3; // 两条对角线
      }
    }
  }

  // 4. 非极大值抑制：沿梯度方向只留局部最大，线条收成 1px。
  final thin = Float32List(n);
  for (var y = 1; y < h - 1; y++) {
    var i = y * w + 1;
    for (var x = 1; x < w - 1; x++, i++) {
      final m = mag[i];
      if (m <= 0) continue;
      final int a;
      final int b;
      switch (dir[i]) {
        case 0:
          a = i - 1;
          b = i + 1;
        case 2:
          a = i - w;
          b = i + w;
        case 1:
          a = i - w - 1;
          b = i + w + 1;
        default:
          a = i - w + 1;
          b = i + w - 1;
      }
      if (m >= mag[a] && m >= mag[b]) thin[i] = m;
    }
  }

  // 5. 阈值：Otsu + 下限。
  final high = _otsuHigh(thin, minHigh);
  final low = high * lowRatio;

  // 6. 滞后阈值：强边缘直接算线；弱边缘只有连着强边缘才保留（断线接上、噪点丢掉）。
  final stack = <int>[];
  for (var i = 0; i < n; i++) {
    if (thin[i] >= high) {
      out[i] = 255;
      stack.add(i);
    }
  }
  while (stack.isNotEmpty) {
    final i = stack.removeLast();
    final x = i % w, y = i ~/ w;
    for (var dy = -1; dy <= 1; dy++) {
      final ny = y + dy;
      if (ny < 0 || ny >= h) continue;
      for (var dx = -1; dx <= 1; dx++) {
        if (dx == 0 && dy == 0) continue;
        final nx = x + dx;
        if (nx < 0 || nx >= w) continue;
        final j = ny * w + nx;
        if (out[j] == 0 && thin[j] >= low) {
          out[j] = 255;
          stack.add(j);
        }
      }
    }
  }
  return out;
}

/// 可分离高斯模糊（边界取最近像素）。sigma ≤ 0 时原样返回。
Float32List _gaussian(Float32List src, int w, int h, double sigma) {
  if (sigma <= 0) return src;
  final r = math.max(1, (sigma * 3).ceil());
  final kernel = Float32List(2 * r + 1);
  var ksum = 0.0;
  for (var i = -r; i <= r; i++) {
    final v = math.exp(-(i * i) / (2 * sigma * sigma));
    kernel[i + r] = v;
    ksum += v;
  }
  for (var i = 0; i < kernel.length; i++) {
    kernel[i] /= ksum;
  }

  final tmp = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      var acc = 0.0;
      for (var k = -r; k <= r; k++) {
        final xx = (x + k).clamp(0, w - 1);
        acc += src[row + xx] * kernel[k + r];
      }
      tmp[row + x] = acc;
    }
  }

  final out = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var acc = 0.0;
      for (var k = -r; k <= r; k++) {
        final yy = (y + k).clamp(0, h - 1);
        acc += tmp[yy * w + x] * kernel[k + r];
      }
      out[y * w + x] = acc;
    }
  }
  return out;
}

/// 非极大值抑制后的梯度上做 Otsu：返回高阈值（至少 [minHigh]）。
///
/// 梯度量化成 1024 格（每格 4 级）；没有任何候选像素时返回 [minHigh]。
int _otsuHigh(Float32List thin, int minHigh) {
  const bins = 1024;
  final hist = List<int>.filled(bins, 0);
  var total = 0;
  for (var i = 0; i < thin.length; i++) {
    final m = thin[i];
    if (m <= 0) continue;
    hist[(m ~/ 4).clamp(0, bins - 1)]++;
    total++;
  }
  if (total == 0) return minHigh;

  var sum = 0.0;
  for (var b = 0; b < bins; b++) {
    sum += b * hist[b];
  }
  var wB = 0;
  var sumB = 0.0;
  var best = 0;
  var bestVar = -1.0;
  for (var b = 0; b < bins; b++) {
    wB += hist[b];
    if (wB == 0) continue;
    final wF = total - wB;
    if (wF == 0) break;
    sumB += b * hist[b];
    final mB = sumB / wB;
    final mF = (sum - sumB) / wF;
    final between = wB * wF * (mB - mF) * (mB - mF);
    if (between > bestVar) {
      bestVar = between;
      best = b;
    }
  }
  final high = (best + 1) * 4;
  return high < minHigh ? minHigh : high;
}
