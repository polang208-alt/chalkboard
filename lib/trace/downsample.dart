import 'dart:typed_data';

/// RGBA 下采样到长边不超过 [maxSide]（盒式平均）。
///
/// 每个输出像素的源窗口按整数边界划分，**保证至少覆盖一个源像素**。
///
/// 旧实现按固定步长 `step = round(1/s)` 取样：输出尺寸是 `floor(边长 × s)`，
/// 步长向上取整后 `输出尺寸 × step` 会超过原图边长，窗口越界时计数为 0，
/// 随后的 `r ~/ n` 抛 IntegerDivisionByZeroException——1280×720、1600×1600
/// 这类常见尺寸必崩（长边 1152–1920 时步长为 2，输出又超过原图一半）。
///
/// 长边本来就不超过 [maxSide] 时原样返回（不拷贝）；宽高为 0 时也原样返回。
///
/// [downsampleSize] 与这里同口径（不实际分配像素）：文字坐标映射要用同一组
/// 目标尺寸，才能和骨架 / 网点落在同一个世界坐标框里。
(Uint8List, int, int) downsampleRgba(
    Uint8List rgba, int w, int h, int maxSide) {
  if (w <= 0 || h <= 0) return (rgba, w, h);
  final long = w > h ? w : h;
  if (long <= maxSide) return (rgba, w, h);
  final (nw, nh) = downsampleSize(w, h, maxSide);
  final out = Uint8List(nw * nh * 4);
  for (var y = 0; y < nh; y++) {
    final y0 = (y * h) ~/ nh;
    var y1 = ((y + 1) * h) ~/ nh;
    if (y1 <= y0) y1 = y0 + 1;
    if (y1 > h) y1 = h;
    for (var x = 0; x < nw; x++) {
      final x0 = (x * w) ~/ nw;
      var x1 = ((x + 1) * w) ~/ nw;
      if (x1 <= x0) x1 = x0 + 1;
      if (x1 > w) x1 = w;
      var r = 0, g = 0, b = 0, a = 0, n = 0;
      for (var sy = y0; sy < y1; sy++) {
        var si = (sy * w + x0) * 4;
        for (var sx = x0; sx < x1; sx++, si += 4) {
          r += rgba[si];
          g += rgba[si + 1];
          b += rgba[si + 2];
          a += rgba[si + 3];
          n++;
        }
      }
      final di = (y * nw + x) * 4;
      out[di] = r ~/ n;
      out[di + 1] = g ~/ n;
      out[di + 2] = b ~/ n;
      out[di + 3] = a ~/ n;
    }
  }
  return (out, nw, nh);
}

/// 下采样后的目标尺寸（与 [downsampleRgba] 同口径，不实际分配像素）。
(int, int) downsampleSize(int w, int h, int maxSide) {
  if (w <= 0 || h <= 0) return (w, h);
  final long = w > h ? w : h;
  if (long <= maxSide) return (w, h);
  final s = maxSide / long;
  return ((w * s).round().clamp(1, w), (h * s).round().clamp(1, h));
}
