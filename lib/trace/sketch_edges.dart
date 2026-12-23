import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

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
///
/// 照片（毛发、布纹、草地）直接做梯度会满屏碎边：先 [denoise] 双边滤波压掉
/// 细碎纹理，再模糊求梯度；[minArea] 把面积过小的孤立边缘（碎毛、噪点）整段
/// 丢掉——留下的才是成形的轮廓。两者都为 0 / false 时是原始 Canny。
Uint8List sketchEdgeMask(
  Uint8List rgba,
  int w,
  int h, {
  double sigma = 1.4,
  int minHigh = 56,
  double lowRatio = 0.4,
  bool denoise = false,
  double edgeSigma = 24,
  int denoisePasses = 1,
  int minArea = 0,
}) {
  final n = w * h;
  var out = Uint8List(n);
  if (w < 3 || h < 3) return out;

  // 1. 灰度（Rec.601 亮度，0..255）。
  var lum = Float32List(n);
  for (var i = 0; i < n; i++) {
    final s = i * 4;
    lum[i] = rgba[s] * 0.299 + rgba[s + 1] * 0.587 + rgba[s + 2] * 0.114;
  }
  if (denoise) {
    lum = bilateralSmooth(lum, w, h,
        radius: 2, sigmaSpace: 2.0, sigmaColor: edgeSigma, passes: denoisePasses);
  }

  // 2. 高斯模糊：压掉纹理噪点，边缘位置基本不动。
  final blur = _gaussian(lum, w, h, sigma);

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
  if (minArea > 0) out = dropSmallMaskComponents(out, w, h, minArea);
  return out;
}

/// 双边滤波（保边平滑），输入 / 输出是同一量纲的亮度（这里用 0..255 或 0..1）。
///
/// 窗口 (2·[radius]+1)²：[sigmaSpace] 是空间衰减，[sigmaColor] 是亮度差衰减
/// （与输入同量纲：越小越"保边"，只抹平比它小的起伏）。值域权重查表，
/// 逐像素 O(r²)。毛发、布纹、草地这类 2–6px 的细碎纹理被抹平，物体轮廓、
/// 明暗交界这类大台阶保留——Canny / XDoG 之前的一道去噪。
Float32List bilateralSmooth(
  Float32List lum,
  int w,
  int h, {
  int radius = 2,
  double sigmaSpace = 2.0,
  double sigmaColor = 24,
  int passes = 1,
}) {
  if (radius <= 0 || sigmaSpace <= 0 || sigmaColor <= 0 || passes <= 0) {
    return lum;
  }
  final n = w * h;
  final side = 2 * radius + 1;
  final space = Float32List(side * side);
  for (var dy = -radius; dy <= radius; dy++) {
    for (var dx = -radius; dx <= radius; dx++) {
      space[(dy + radius) * side + dx + radius] =
          math.exp(-(dx * dx + dy * dy) / (2 * sigmaSpace * sigmaSpace));
    }
  }
  // 值域权重表：亮度差量化成 256 档（刻度 = sigmaColor 的 1/64，覆盖 ±4σ）。
  const scale = 64.0;
  final range = Float32List(256);
  for (var i = 0; i < 256; i++) {
    final d = i / scale;
    range[i] = math.exp(-(d * d) / (2 * sigmaColor * sigmaColor));
  }
  var cur = lum;
  for (var pass = 0; pass < passes; pass++) {
    final next = Float32List(n);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final c = cur[y * w + x];
        var acc = 0.0, wsum = 0.0;
        for (var dy = -radius; dy <= radius; dy++) {
          final yy = (y + dy).clamp(0, h - 1);
          final row = yy * w;
          final srow = (dy + radius) * side;
          for (var dx = -radius; dx <= radius; dx++) {
            final xx = (x + dx).clamp(0, w - 1);
            final v = cur[row + xx];
            final idx = ((v - c).abs() * scale + 0.5).toInt();
            final wgt =
                space[srow + dx + radius] * range[idx > 255 ? 255 : idx];
            acc += v * wgt;
            wsum += wgt;
          }
        }
        next[y * w + x] = acc / wsum;
      }
    }
    cur = next;
  }
  return cur;
}

/// 去掉 8 连通面积小于 [minArea]（像素）的掩码分量，返回新数组。
///
/// 毛发、树叶、传感器噪点在边缘掩码里是一小段一小段的孤立弧线；成形的
/// 轮廓（哪怕断成几截）面积通常远大于阈值。0 / 255 掩码口径不变。
Uint8List dropSmallMaskComponents(Uint8List mask, int w, int h, int minArea) {
  final n = w * h;
  final out = Uint8List.fromList(mask);
  if (minArea <= 1) return out;
  final seen = Uint8List(n);
  final stack = Int32List(n);
  final comp = Int32List(n);
  for (var start = 0; start < n; start++) {
    if (mask[start] == 0 || seen[start] != 0) continue;
    var sp = 0, cp = 0;
    stack[sp++] = start;
    seen[start] = 1;
    while (sp > 0) {
      final i = stack[--sp];
      comp[cp++] = i;
      final x = i % w, y = i ~/ w;
      for (var dy = -1; dy <= 1; dy++) {
        final ny = y + dy;
        if (ny < 0 || ny >= h) continue;
        for (var dx = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          final nx = x + dx;
          if (nx < 0 || nx >= w) continue;
          final j = ny * w + nx;
          if (mask[j] != 0 && seen[j] == 0) {
            seen[j] = 1;
            stack[sp++] = j;
          }
        }
      }
    }
    if (cp < minArea) {
      for (var k = 0; k < cp; k++) {
        out[comp[k]] = 0;
      }
    }
  }
  return out;
}

/// 线稿风格。
enum SketchStyle {
  /// 线条：Canny 轮廓线，干净利落。
  line,

  /// 素描：XDoG 手绘线条 + 网点明暗。
  tone,
}

/// XDoG（Winnemöller 等，2012）：差分高斯 + 软阈值，得到手绘感的线条掩码
/// （0 / 255，255 = 线条）。
///
/// D = G(σ) − τ·G(kσ)；D ≥ ε 处是纸白，否则按 1 + tanh(φ·(D − ε)) 变暗，
/// 墨量（1 − 值）≥ [inkThreshold] 的像素算线条。
///
/// 默认取 τ = 1、ε 为负：平坦区域 D 恒为 0（不涂），只有边缘暗侧的负瓣出线——
/// 线条粗而连贯，像手描的墨线。经典取值（τ ≈ 0.98、ε 为正）会把中灰区域整片涂满
/// （平坦处 D = (1−τ)·亮度，低于 ε 就变黑），那是「木刻 / 炭笔」的调子，
/// 骨架化后是一团乱线，不适合落笔。合成场景的两档对比见 `docs/sketch_styles.png`。
///
/// [tau] 越接近 1，平坦区域越接近 0；[epsilon] 越大线越粗越黑；[phi] 越大边缘越硬。
/// 算法是公开方法，这里按论文公式自行实现，没有搬用任何库的代码。
Uint8List xdogLineMask(
  Uint8List rgba,
  int w,
  int h, {
  double sigma = 1.6,
  double k = 1.6,
  double tau = 1.0,
  double epsilon = -0.006,
  double phi = 60,
  double inkThreshold = 0.5,
  bool denoise = false,
  double edgeSigma = 0.095,
  int denoisePasses = 1,
  int minArea = 0,
}) {
  final n = w * h;
  var out = Uint8List(n);
  if (w < 3 || h < 3) return out;
  var gray = _luminance01(rgba, n);
  if (denoise) {
    gray = bilateralSmooth(gray, w, h,
        radius: 2, sigmaSpace: 2.0, sigmaColor: edgeSigma, passes: denoisePasses);
  }
  final g1 = _gaussian(gray, w, h, sigma);
  final g2 = _gaussian(gray, w, h, sigma * k);
  for (var i = 0; i < n; i++) {
    final d = g1[i] - tau * g2[i];
    if (d >= epsilon) continue;
    final v = 1.0 + _tanh(phi * (d - epsilon));
    if (1.0 - v >= inkThreshold) out[i] = 255;
  }
  if (minArea > 0) out = dropSmallMaskComponents(out, w, h, minArea);
  return out;
}

double _tanh(double x) {
  if (x > 20) return 1;
  if (x < -20) return -1;
  final e2 = math.exp(2 * x);
  return (e2 - 1) / (e2 + 1);
}

Float32List _luminance01(Uint8List rgba, int n) {
  final gray = Float32List(n);
  for (var i = 0; i < n; i++) {
    final s = i * 4;
    gray[i] = (rgba[s] * 0.299 + rgba[s + 1] * 0.587 + rgba[s + 2] * 0.114) / 255.0;
  }
  return gray;
}

/// 灰度（Rec.601，0..255）。
Float32List _luminance255(Uint8List rgba, int n) {
  final gray = Float32List(n);
  for (var i = 0; i < n; i++) {
    final s = i * 4;
    gray[i] = rgba[s] * 0.299 + rgba[s + 1] * 0.587 + rgba[s + 2] * 0.114;
  }
  return gray;
}

/// 0..255 灰度的 Otsu 阈值（暗 / 亮两类的分界）。
int _otsuLevel(Float32List gray) {
  final hist = List<int>.filled(256, 0);
  for (final v in gray) {
    hist[v.round().clamp(0, 255)]++;
  }
  var total = 0;
  var sum = 0.0;
  for (var i = 0; i < 256; i++) {
    total += hist[i];
    sum += i * hist[i];
  }
  var wB = 0;
  var sumB = 0.0;
  var best = -1.0;
  var th = 128;
  for (var t = 0; t < 256; t++) {
    wB += hist[t];
    if (wB == 0) continue;
    final wF = total - wB;
    if (wF == 0) break;
    sumB += t * hist[t];
    final mB = sumB / wB, mF = (sum - sumB) / wF;
    final v = wB * wF * (mB - mF) * (mB - mF);
    if (v > best) {
      best = v;
      th = t;
    }
  }
  return th;
}

/// 「纸上墨线」画像 [looksInkLines] 的中间量（测试 / 调参用）。
///
/// - [inkFrac] / [inkSat] / [inkVal]：Otsu 暗类（墨迹）的占比、平均饱和度、平均最大通道；
/// - [bgFrac] / [bgVal]：亮类（纸底）的占比与平均最大通道；
/// - [thinness]：墨迹做一遍十字腐蚀（3×3 去四角）后还剩的比例——
///   3px 线约 0.3–0.4，成片的暗块（照片暗部）> 0.6。
class InkLineProfile {
  const InkLineProfile(this.inkFrac, this.inkSat, this.inkVal, this.bgFrac,
      this.bgVal, this.thinness);
  final double inkFrac, inkSat, inkVal, bgFrac, bgVal, thinness;
}

InkLineProfile inkLineProfile(Uint8List rgba, int w, int h) {
  final n = w * h;
  final gray = _luminance255(rgba, n);
  final th = _otsuLevel(gray);
  final ink = Uint8List(n); // 1 = 暗类
  var inkCount = 0, bgCount = 0;
  var inkSat = 0.0, inkVal = 0.0, bgVal = 0.0;
  for (var i = 0; i < n; i++) {
    final s = i * 4;
    final r = rgba[s], g = rgba[s + 1], b = rgba[s + 2];
    final mx = math.max(r, math.max(g, b));
    final mn = math.min(r, math.min(g, b));
    if (gray[i] <= th) {
      ink[i] = 1;
      inkCount++;
      inkSat += mx == 0 ? 0.0 : (mx - mn) / mx;
      inkVal += mx;
    } else {
      bgCount++;
      bgVal += mx;
    }
  }
  var core = 0;
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      final i = y * w + x;
      if (ink[i] == 0) continue;
      if (ink[i - 1] != 0 &&
          ink[i + 1] != 0 &&
          ink[i - w] != 0 &&
          ink[i + w] != 0) {
        core++;
      }
    }
  }
  return InkLineProfile(
    n == 0 ? 0 : inkCount / n,
    inkCount == 0 ? 0 : inkSat / inkCount,
    inkCount == 0 ? 0 : inkVal / inkCount,
    n == 0 ? 0 : bgCount / n,
    bgCount == 0 ? 0 : bgVal / bgCount,
    inkCount == 0 ? 0 : core / inkCount,
  );
}

/// 是不是「纸上墨线」型原图（手绘线稿、钢笔速写、白板笔线条）？
///
/// 判据：纸底亮（>150）且占大头（>60%）、墨迹暗（<140）且低饱和（<0.25）、
/// 墨迹占比 0.4%–35%、并且是细线（[InkLineProfile.thinness] < 0.55）。
/// 照片 / 画作的暗部是成片的块（腐蚀后大半还在）或带颜色，通不过。
///
/// 线稿档的「线条」对这类图不能做 Canny：每条墨线会被描成两条边（空心双线），
/// 应该直接把墨迹骨架化成一条中心线，所以用 [inkLineMask]。
bool looksInkLines(Uint8List rgba, int w, int h) {
  if (w < 3 || h < 3) return false;
  final p = inkLineProfile(rgba, w, h);
  return p.inkFrac >= 0.004 &&
      p.inkFrac <= 0.35 &&
      p.inkSat < 0.25 &&
      p.inkVal < 140 &&
      p.bgFrac > 0.6 &&
      p.bgVal > 150 &&
      p.thinness > 0 &&
      p.thinness < 0.55;
}

/// 墨迹掩码（0 / 255）：Otsu 二分，暗于阈值的算墨。给线稿档「线条」在
/// 纸上墨线图上当 `inkMask` 用（骨架化后就是一条条中心线）。
Uint8List inkLineMask(Uint8List rgba, int w, int h) {
  final n = w * h;
  final out = Uint8List(n);
  if (w <= 0 || h <= 0) return out;
  final gray = _luminance255(rgba, n);
  final th = _otsuLevel(gray);
  for (var i = 0; i < n; i++) {
    if (gray[i] <= th) out[i] = 255;
  }
  return out;
}

/// 把 [rects] 覆盖的掩码像素清零（图文页里的文字区不描线），返回新数组，不改入参。
///
/// 矩形是掩码自己的像素坐标；超出画布的部分裁掉，和画布不相交的矩形跳过。
Uint8List maskOutRects(Uint8List mask, int w, int h, List<ui.Rect> rects) {
  if (rects.isEmpty || w <= 0 || h <= 0) return mask;
  final out = Uint8List.fromList(mask);
  for (final r in rects) {
    if (!r.isFinite || r.right <= 0 || r.bottom <= 0 || r.left >= w || r.top >= h) {
      continue;
    }
    final x0 = r.left.floor().clamp(0, w - 1);
    final x1 = r.right.ceil().clamp(0, w - 1);
    final y0 = r.top.floor().clamp(0, h - 1);
    final y1 = r.bottom.ceil().clamp(0, h - 1);
    for (var y = y0; y <= y1; y++) {
      final row = y * w;
      for (var x = x0; x <= x1; x++) {
        out[row + x] = 0;
      }
    }
  }
  return out;
}

/// 点 (x, y) 是否落在任一矩形内（网点剔除文字区用）。
bool _inAnyRect(List<ui.Rect> rects, double x, double y) {
  for (final r in rects) {
    if (x >= r.left && x <= r.right && y >= r.top && y <= r.bottom) return true;
  }
  return false;
}

/// 一个网点：中心与半径（图像像素坐标）。
class ToneDot {
  const ToneDot(this.x, this.y, this.radius);
  final double x;
  final double y;
  final double radius;
}

/// 网点明暗（调幅网点）：越暗的区域网点越大越密。
///
/// 亮度先做高斯模糊（压掉纹理），在 45° 旋转的方格（最近邻间距 [period]）上取样：
/// 亮度低于 [base] 开始出点，[range] 之内从无到满；半径 r = period·√(t/π)
/// （覆盖率 = t）。亮度高于 [base] 的区域干净无点。
///
/// 网点太密会拖慢落笔：超过 [maxDots] 时先加大格距，仍超量再均匀抽稀。
///
/// [exclude] 里的矩形（像素坐标）不出网点：图文页的文字区不铺网点。
List<ToneDot> screentoneDots(
  Uint8List rgba,
  int w,
  int h, {
  double sigma = 2.5,
  double period = 10,
  double base = 0.6,
  double range = 0.5,
  double minRadius = 0.8,
  int maxDots = 2000,
  List<ui.Rect> exclude = const [],
}) {
  if (w < 3 || h < 3 || maxDots <= 0) return const [];
  final blur = _gaussian(_luminance01(rgba, w * h), w, h, sigma);
  var p = period;
  var dots = const <ToneDot>[];
  for (var attempt = 0; attempt < 6; attempt++) {
    dots = _dotsForPeriod(blur, w, h, p, base, range, minRadius);
    if (exclude.isNotEmpty) {
      dots = [
        for (final d in dots)
          if (!_inAnyRect(exclude, d.x, d.y)) d
      ];
    }
    if (dots.length <= maxDots) return dots;
    p *= 1.2;
  }
  final kept = <ToneDot>[];
  final stride = dots.length / maxDots;
  for (var i = 0; i < maxDots; i++) {
    kept.add(dots[(i * stride).floor()]);
  }
  return kept;
}

List<ToneDot> _dotsForPeriod(Float32List blur, int w, int h, double period,
    double base, double range, double minRadius) {
  final step = period / math.sqrt2;
  final maxR = period * math.sqrt(1 / math.pi);
  final nx = ((w - 1) / step).floor();
  final ny = ((h - 1) / step).floor();
  final row = nx + 1;
  // 先在格点上算半径（0 = 不出点），再丢掉没有任何邻点的孤点：孤点只会出现在
  // 明暗交界的那条阈值线上（亮区里恰好够暗的一个像素），是噪点不是明暗。
  final radii = Float64List(row * (ny + 1));
  for (var j = 0; j <= ny; j++) {
    final y = j * step;
    // 45° 旋转的方格：只取 i + j 为偶数的格点，最近邻间距正好是 period。
    for (var i = (j.isEven ? 0 : 1); i <= nx; i += 2) {
      final x = i * step;
      final lum = blur[y.round() * w + x.round()];
      final t = ((base - lum) / range).clamp(0.0, 1.0);
      if (t <= 0) continue;
      final r = maxR * math.sqrt(t);
      if (r >= minRadius) radii[j * row + i] = r;
    }
  }
  final dots = <ToneDot>[];
  for (var j = 0; j <= ny; j++) {
    for (var i = (j.isEven ? 0 : 1); i <= nx; i += 2) {
      final r = radii[j * row + i];
      if (r <= 0) continue;
      var neighbors = 0;
      // 最近邻在格点下标里是四条对角线（间距 = period）。
      for (final (di, dj) in const [(1, 1), (1, -1), (-1, 1), (-1, -1)]) {
        final ii = i + di, jj = j + dj;
        if (ii < 0 || ii > nx || jj < 0 || jj > ny) continue;
        if (radii[jj * row + ii] > 0) neighbors++;
      }
      if (neighbors == 0) continue;
      dots.add(ToneDot(i * step, j * step, r));
    }
  }
  return dots;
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
