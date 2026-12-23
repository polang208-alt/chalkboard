import 'dart:math' as math;
import 'dart:typed_data';

/// 合成一幅有明暗层次的风景（天空 / 太阳 / 远山 / 房子 / 树 / 草地），给线稿
/// 管线单测与效果对比图共用。纯计算，不依赖任何外部图片（没有版权顾虑）。
///
/// 返回 (rgba, w, h)。亮部（天空、墙面）与暗部（屋顶、门窗、树冠下缘、草地近处）
/// 都有，边缘与明暗渐变也都有——线条档与素描档的差别能直接看出来。
(Uint8List, int, int) sketchScene({int w = 480, int h = 360}) {
  final out = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final u = x / w;
      final v = y / h;

      // 天空：自上而下由蓝到暖白。
      var c = _mix((118, 158, 210), (238, 226, 200), (v / 0.62).clamp(0.0, 1.0));
      var noise = 5;

      // 太阳。
      if (_inDisc(x, y, w, h, 0.80, 0.20, 0.075)) c = (252, 244, 210);

      // 远山：左亮右暗。
      final mountainTop = 0.36 + (u - 0.30).abs() * (0.26 / 0.30);
      if (u < 0.60 && v < 0.62 && v > mountainTop) {
        final t = ((u - 0.30) / 0.30 * 0.5 + 0.5).clamp(0.0, 1.0);
        c = _mix((150, 165, 185), (88, 102, 128), t);
      }

      // 草地：越近越暗。
      if (v >= 0.62) {
        c = _mix((112, 138, 82), (52, 72, 44), ((v - 0.62) / 0.38).clamp(0.0, 1.0));
      }

      // 近坡（右侧）。
      final hillTop = 0.52 + 0.05 * math.sin((u - 0.45) * 9.0);
      if (u > 0.45 && v > hillTop && v < 0.66) {
        c = _mix(
            (72, 98, 66), (44, 64, 44), ((v - hillTop) / 0.14).clamp(0.0, 1.0));
      }

      // 房子：墙（左亮右暗）、屋顶、门、窗。
      if (u >= 0.52 && u <= 0.74 && v >= 0.44 && v <= 0.64) {
        c = u < 0.67 ? (226, 212, 182) : (168, 152, 132);
      }
      if (v >= 0.33 && v <= 0.44 && (u - 0.63).abs() <= (v - 0.33) / 0.11 * 0.13) {
        c = u < 0.63 ? (128, 72, 56) : (92, 48, 40);
      }
      if (u >= 0.585 && u <= 0.625 && v >= 0.52 && v <= 0.64) c = (66, 46, 36);
      if (u >= 0.655 && u <= 0.705 && v >= 0.485 && v <= 0.545) c = (44, 60, 92);

      // 树：树干 + 树冠（上亮下暗，颗粒更粗）。
      if (u >= 0.185 && u <= 0.205 && v >= 0.46 && v <= 0.64) c = (76, 52, 36);
      if (_inDisc(x, y, w, h, 0.195, 0.36, 0.125)) {
        final t = ((v - 0.235) / 0.25).clamp(0.0, 1.0);
        c = _mix((92, 138, 74), (28, 58, 34), t);
        noise = 14;
      }

      final n = _hash(x, y) % (noise * 2 + 1) - noise;
      final i = (y * w + x) * 4;
      out[i] = (c.$1 + n).clamp(0, 255);
      out[i + 1] = (c.$2 + n).clamp(0, 255);
      out[i + 2] = (c.$3 + n).clamp(0, 255);
      out[i + 3] = 255;
    }
  }
  return (out, w, h);
}

(int, int, int) _mix((int, int, int) a, (int, int, int) b, double t) => (
      (a.$1 + (b.$1 - a.$1) * t).round(),
      (a.$2 + (b.$2 - a.$2) * t).round(),
      (a.$3 + (b.$3 - a.$3) * t).round(),
    );

bool _inDisc(int x, int y, int w, int h, double cu, double cv, double r) {
  final dx = x - cu * w;
  final dy = y - cv * h;
  return dx * dx + dy * dy <= r * r * h * h;
}

int _hash(int x, int y) {
  var v = (x * 374761393 + y * 668265263) & 0x7fffffff;
  v = ((v ^ (v >> 13)) * 1274126177) & 0x7fffffff;
  return v ^ (v >> 16);
}
