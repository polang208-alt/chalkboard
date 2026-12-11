import 'dart:math' as math;
import 'dart:ui' as ui;

import 'freehand/perfect_freehand.dart' hide StrokePoint;
import 'stroke.dart';
import 'textures.dart';

/// 粉笔感渲染器：轮廓毛糙 + 石板孔隙 + 压力浓淡 + 起收笔干刷。
///
/// 与经典粉笔（实心底 + 颗粒两遍）的区别：这一支把「干介质擦过粗糙石板」
/// 当成主体——笔画本身有孔隙和毛边，轻重会改变浓淡，起收笔变细变淡。
///
/// 手法借鉴 go_paint 的 PencilRenderer / CrayonRenderer（MIT 许可，
/// © 2026 go_paint contributors）：按弧长取确定性噪声沿法向扰动轮廓、
/// 用纸纹 shader + `srcIn` 着色做孔隙填充。本文件是独立实现，没有复制其源码；
/// 许可声明见文件末尾。
///
/// 约束（与 [StrokeRenderer] 相同）：纯函数、世界坐标、不依赖绘制顺序——
/// 模式 1 全量烘焙与模式 2 分块烘焙必须画出同样的像素。
class ChalkDryRenderer {
  const ChalkDryRenderer._();

  /// 轮廓高频扰动波长（世界单位）：粉笔边缘的细碎毛刺。
  static const double _hiWavelength = 3.0;

  /// 轮廓低频扰动波长：粉笔边缘的整体起伏。
  static const double _loWavelength = 14.0;

  static void paint(ui.Canvas canvas, Stroke stroke, {required bool complete}) {
    final style = stroke.style;
    if (stroke.points.isEmpty || style.eraser) return;
    final color = style.color;
    final shader = ChalkTextures.toothShader();

    if (stroke.points.length < 2) {
      _paintDab(canvas, stroke, shader);
      return;
    }

    // 起笔渐细；收笔只在抬笔后渐细（书写中保持笔尖饱满，不出现尖头）。
    final taper = math.max(style.size * 1.5, 6.0);
    final simulate = stroke.simulatedPressure;
    final options = _options(
      style,
      simulate: simulate,
      complete: complete,
      taperStart: taper,
      taperEnd: complete ? taper : null,
    );
    final input = <PointVector>[
      for (final p in stroke.points)
        PointVector(p.pos.dx, p.pos.dy, p.pressure),
    ];
    final strokePoints = getStrokePoints(input, options: options);
    if (strokePoints.isEmpty) return;
    final outline = getStrokeOutlinePoints(
      strokePoints,
      options: options,
      // 模拟压感时把 freehand 算出的「速度压力」写回点里，供浓淡使用。
      rememberSimulatedPressure: simulate && complete,
    );
    if (outline.length < 3) {
      _paintDab(canvas, stroke, shader);
      return;
    }

    // 平均有效压力：真实压感取采样值，模拟压感取上面的速度压力。
    var sum = 0.0;
    for (final p in strokePoints) {
      sum += p.pressure;
    }
    final avgP = (sum / strokePoints.length).clamp(0.0, 1.0);

    final body = _roughContour(outline, style.size);

    // 主体：孔隙 shader 填充被扰动的轮廓；越重越实。
    final bodyAlpha = (0.80 + 0.20 * avgP).clamp(0.0, 1.0);
    canvas.drawPath(
      body,
      ui.Paint()
        ..style = ui.PaintingStyle.fill
        ..isAntiAlias = true
        ..shader = shader
        ..colorFilter = ui.ColorFilter.mode(
          color.withAlpha((bodyAlpha * 255).round()),
          ui.BlendMode.srcIn,
        ),
    );
  }

  /// 单点（点一下）：一个孔隙圆点。
  static void _paintDab(ui.Canvas canvas, Stroke stroke, ui.ImageShader shader) {
    final p = stroke.points.first.pos;
    final r = stroke.style.size * 0.38;
    canvas.drawCircle(
      p,
      r,
      ui.Paint()
        ..isAntiAlias = true
        ..shader = shader
        ..colorFilter = ui.ColorFilter.mode(
            stroke.style.color.withAlpha(225), ui.BlendMode.srcIn),
    );
  }

  /// 把闭合轮廓按弧长做两层法向扰动（高频毛刺 + 低频起伏）。
  ///
  /// 噪声只依赖「沿轮廓走了多远」，所以同一笔画在书写中（未完成）与抬笔后
  /// （已完成）共享同一段前缀的扰动，不会因为补上端帽而整体跳动。
  static ui.Path _roughContour(List<ui.Offset> pts, double size) {
    final path = ui.Path();
    final n = pts.length;
    if (n < 3) return path;
    final amp = (size * 0.09).clamp(0.35, 1.2);
    var arc = 0.0;
    for (var i = 0; i < n; i++) {
      final p = pts[i];
      if (i > 0) arc += (p - pts[i - 1]).distance;
      final prev = pts[(i - 1 + n) % n];
      final next = pts[(i + 1) % n];
      final tx = next.dx - prev.dx;
      final ty = next.dy - prev.dy;
      final len = math.sqrt(tx * tx + ty * ty);
      var x = p.dx;
      var y = p.dy;
      if (len > 1e-5) {
        final d = amp *
            (0.6 * _noise(arc / _hiWavelength) +
                0.4 * _noise(arc / _loWavelength + 7.31));
        x += (-ty / len) * d;
        y += (tx / len) * d;
      }
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    return path;
  }

  /// perfect_freehand 选项：与经典粉笔同一口径，只多了两端的渐细。
  static StrokeOptions _options(
    StrokeStyle s, {
    required bool simulate,
    required bool complete,
    required double taperStart,
    double? taperEnd,
  }) {
    return StrokeOptions(
      size: s.size,
      thinning: s.thinning,
      smoothing: 0.5,
      streamline: s.streamline,
      simulatePressure: simulate,
      isComplete: complete,
      start: StrokeEndOptions.start(
          cap: true, taperEnabled: true, customTaper: taperStart),
      end: taperEnd == null
          ? StrokeEndOptions.end(cap: true, taperEnabled: false)
          : StrokeEndOptions.end(
              cap: true, taperEnabled: true, customTaper: taperEnd),
    );
  }

  /// 确定性 1D 值噪声（三次 Hermite 平滑），输出 [-1, 1]。
  static double _noise(double x) {
    final i0 = x.floor();
    final f = x - i0;
    final u = f * f * (3.0 - 2.0 * f);
    final a = _hash(i0);
    final b = _hash(i0 + 1);
    return a + (b - a) * u;
  }

  /// 整数哈希 → [-1, 1]。只依赖输入，同一设备上每次结果一致。
  static double _hash(int n) {
    var h = (n * 374761393 + 668265263) & 0xFFFFFFFF;
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF;
    return ((h & 0x7FFFFFFF) / 1073741823.5) - 1.0;
  }
}

// ---------------------------------------------------------------------------
// 借鉴来源的许可声明（go_paint，MIT）。本文件为独立实现，未复制其源码；
// 保留此声明是为了履行 MIT 许可对「实质性内容」的要求。
//
// MIT License
//
// Copyright (c) 2026 go_paint contributors
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
// ---------------------------------------------------------------------------
