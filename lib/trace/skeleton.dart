import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;

import '../ai/stroke_library.dart' show AiStrokeSpec;

/// 线稿骨架化：RGBA → 二值化 → Zhang-Suen 细化 → 笔画追踪 → 粉笔笔画。
///
/// 这是"手绘线稿 → 可画笔画"的结构性正确路径（VTracer 2 Line Art 同原理）：
/// 输出中心线笔画，而非色块空心轮廓。纯 Dart，512 图约百毫秒级。
class SkeletonTrace {
  static const palette = <ui.Color>[
    ui.Color(0xFFF6F1E4), // 白
    ui.Color(0xFFEBD65A), // 黄
    ui.Color(0xFFF2AEC0), // 粉
    ui.Color(0xFFA7C6E9), // 蓝
    ui.Color(0xFFA5D6A8), // 绿
  ];

  /// 判定是否线稿：Otsu 前景占比低 + 前景低饱和 → 线稿。
  /// 另加"纸面深色墨水"分支：蓝黑钢笔/中性笔写在白/线格纸上时前景偏彩
  /// （avgSat 高），但纸底低饱和、墨色足够暗——仍属线稿，须走骨架化，
  /// 否则会被当成彩色图走 VTracer 描成一团放射线。
  /// 另加"深底浅字"分支：黑板/暗色笔记照片（Otsu 前景实为深色背景）
  /// ——仍属线稿，调用方须先反相再送模型/OCR（实测：模型直推深底照片
  /// IoU 0.015，反相后 0.85）。具体判定见 [isDarkBoardPhoto]。
  static bool looksLikeLineArt(Uint8List rgba, int w, int h) {
    // 深底浅字优先判定：黑板/暗色笔记照片必须走骨架化路径
    if (isDarkBoardPhoto(rgba, w, h)) return true;
    final gray = _gray(rgba, w, h);
    final th = _otsu(gray);
    var fg = 0, bg = 0;
    var fgSat = 0.0, bgSat = 0.0, fgVal = 0.0;
    for (var i = 0; i < w * h; i++) {
      final r = rgba[i * 4], g = rgba[i * 4 + 1], b = rgba[i * 4 + 2];
      final mx = math.max(r, math.max(g, b));
      final mn = math.min(r, math.min(g, b));
      final sat = mx == 0 ? 0.0 : (mx - mn) / mx;
      // 纯二值图（如 #232323 线稿）Otsu 阈值会正好落在暗色值上，
      // 用严格 < 会得到 0 前景、被误判成彩图；必须 <=。
      if (gray[i] <= th) {
        fg++;
        fgSat += sat;
        fgVal += mx.toDouble();
      } else {
        bg++;
        bgSat += sat;
      }
    }
    final total = w * h;
    final frac = fg / total;
    final avgSat = fn(fg, fgSat);
    // 线稿：前景占比适中偏低、前景低饱和（灰/黑线）
    if (frac > 0.005 && frac < 0.45 && avgSat < 0.22) return true;
    // 纸面深色墨水：纸底低饱和覆盖过半 + 墨色够暗 + 前景占比合理
    final bgFrac = bg / total;
    final bgSatAvg = bg == 0 ? 0.0 : bgSat / bg;
    final fgValAvg = fn(fg, fgVal);
    final paperLike = bgFrac > 0.5 && bgSatAvg < 0.12;
    final darkInk = fgValAvg < 110;
    return paperLike && darkInk && frac > 0.005 && frac < 0.45;
  }

  /// 深底浅字照片（黑板/暗色笔记）判定：直方图主峰暗（<110）且存在
  /// 占比合理、低饱和的亮笔画。此类图 Otsu 的"前景"实为背景，
  /// 墨迹判定/OCR 都需反相后再处理。单测覆盖。
  static bool isDarkBoardPhoto(Uint8List rgba, int w, int h) {
    if (w * h < 64) return false;
    final hist = List<int>.filled(256, 0);
    for (var i = 0; i < w * h; i++) {
      // 灰度内联（避免先建整张 gray 列表）
      hist[(rgba[i * 4] * 299 + rgba[i * 4 + 1] * 587 + rgba[i * 4 + 2] * 114) ~/ 1000]++;
    }
    var peak = 0;
    var peakCount = -1;
    for (var i = 0; i < 256; i++) {
      if (hist[i] > peakCount) {
        peakCount = hist[i];
        peak = i;
      }
    }
    if (peak >= 110) return false; // 浅底不在此列
    final strokeThr = math.max(128, peak + 60);
    var bright = 0;
    var satSum = 0.0;
    for (var i = 0; i < w * h; i++) {
      final v = (rgba[i * 4] * 299 + rgba[i * 4 + 1] * 587 + rgba[i * 4 + 2] * 114) ~/ 1000;
      if (v <= strokeThr) continue;
      final r = rgba[i * 4], g = rgba[i * 4 + 1], b = rgba[i * 4 + 2];
      final mx = math.max(r, math.max(g, b));
      final mn = math.min(r, math.min(g, b));
      satSum += mx == 0 ? 0.0 : (mx - mn) / mx;
      bright++;
    }
    final frac = bright / (w * h);
    final avgSat = bright == 0 ? 1.0 : satSum / bright;
    return frac > 0.004 && frac < 0.40 && avgSat < 0.45;
  }

  /// 反相 RGBA（深底照片预处理：反相后墨迹判定/模型/OCR 按浅底处理）。
  static Uint8List invertRgba(Uint8List rgba) {
    final out = Uint8List(rgba.length);
    for (var i = 0; i < rgba.length; i += 4) {
      out[i] = 255 - rgba[i];
      out[i + 1] = 255 - rgba[i + 1];
      out[i + 2] = 255 - rgba[i + 2];
      out[i + 3] = rgba[i + 3];
    }
    return out;
  }

  static double fn(int fg, double satSum) =>
      fg == 0 ? 0 : satSum / fg;

  /// 骨架化入口。返回世界坐标笔画（fit 进 maxW×maxH，中心在 anchor）。
  ///
  /// [textBoxes]：OCR 文本框（原图坐标，可空）。非空时为「誊写本地兜底」
  /// 语义：框内笔画整体剔除（文本由誊写重写，不与原字重叠上屏），
  /// 框外的高直线度长笔画（格线/装订线等背景干扰）也丢弃；空 = 不过滤。
  /// [removeRules]：掩码路径下是否删除贯穿整行 / 整列的长直线（格线、页边）。
  /// 线稿（边缘检测）要关掉：那里的长直线是画面本身（地平线、边框、楼角）。
  static List<AiStrokeSpec> trace(
    Uint8List rgba,
    int w,
    int h, {
    ui.Offset anchor = ui.Offset.zero,
    double maxW = 720,
    double maxH = 480,
    List<ui.Rect> textBoxes = const [],
    bool forceOtsu = false,
    int pruneSpur = 0,
    bool noMerge = false,
    bool fitToFrame = false,
    Uint8List? inkMask,
    bool removeRules = true,
  }) {
    final effSpur = pruneSpur > 0 ? pruneSpur : math.max(3, w ~/ 120);
    final gray = _gray(rgba, w, h);
    final th0 = _otsu(gray);
    // 底色判定：直方图主峰亮度 <128 = 深底浅线（黑板粉笔拍照）→ 反转。
    // 比"前景占比"稳健——Otsu 切分点漂移不会影响深底/浅底的识别。
    final hist = List<int>.filled(256, 0);
    for (final g in gray) {
      hist[g]++;
    }
    var bg = 250;
    var peak = 0;
    for (var i = 0; i < 256; i++) {
      if (hist[i] > peak) {
        peak = hist[i];
        bg = i;
      }
    }
    final invert = bg < 128;
    debugPrint('[trace-debug] bg=$bg invert=$invert th0=$th0');
    List<bool> bin;
    final sw = Stopwatch()..start();
    if (inkMask != null) {
      // 本地模型掩码路径（iOS 端 ONNX 推理）：掩码已是「什么是墨」的判定，
      // 跳过 Otsu/自适应/彩墨二值化，只做小连通域清理（模型边缘外溢）。
      bin = List<bool>.generate(w * h, (i) => inkMask[i] != 0);
      _removeSmallComponents(bin, w, h, math.max(12, (w * h * 0.00004).round()));
      sw.stop();
      debugPrint('[trace-time] 掩码直用 ${sw.elapsedMilliseconds}ms');
      if (removeRules) {
        final sw2 = Stopwatch()..start();
        bin = _removeRulesGated(bin, w, h);
        sw2.stop();
        debugPrint('[trace-time] 掩码去线(门控) ${sw2.elapsedMilliseconds}ms');
      }
    } else if (!invert) {
      // 浅底深线（纸/白板）：自适应阈值（抗光照不均）+ 彩墨判定 + 去小噪
      // forceOtsu：合成图（字体渲染/纯色图）双峰干净，Otsu 优于自适应
      if (forceOtsu) {
        bin = List<bool>.generate(w * h, (i) => gray[i] < th0);
      } else {
        final block = (w / 12).round().clamp(41, 101);
        bin = _adaptiveBin(gray, w, h, block, 16);
      }
      final ok = _inkEligible(rgba, w, h);
      for (var i = 0; i < w * h; i++) {
        if (bin[i] && !ok[i]) bin[i] = false;
      }
      _removeSmallComponents(bin, w, h, math.max(12, (w * h * 0.00004).round()));
      sw.stop();
      debugPrint('[trace-time] 自适应+彩墨+去噪 ${sw.elapsedMilliseconds}ms');
      // 去横线（横线纸/蓝线纸/格线）：无横线图自动空跑
      final sw2 = Stopwatch()..start();
      final (clean, skew) = _removeLines(bin, w, h);
      sw2.stop();
      bin = clean;
      debugPrint('[trace-time] 去横线 ${sw2.elapsedMilliseconds}ms 倾角 ${skew.toStringAsFixed(1)}°');
    } else {
      // 深底浅线（黑板白粉笔拍照）：全局阈值反转
      bin = List<bool>.generate(w * h, (i) => gray[i] >= th0);
      _removeSmallComponents(bin, w, h, math.max(12, (w * h * 0.00004).round()));
    }
    // 闭运算（十字结构 1 轮）：弥合格线/压缩噪声在笔画上切出的细缝
    bin = _close(bin, w, h);

    final sw3 = Stopwatch()..start();
    final skel = _thin(bin, w, h);
    debugPrint('[trace-time] 细化 ${sw3.elapsedMilliseconds}ms');
    final sw4 = Stopwatch()..start();
    _pruneSpurs(skel, w, h, effSpur);
    debugPrint('[trace-time] 剪枝 ${sw4.elapsedMilliseconds}ms');

    // 线宽估计：每个骨架点到前景边界的距离（近似 = 局部宽度/2）
    final dist = _distanceToBackground(skel, w, h);

    // 追踪
    final strokes = _traceStrokes(skel, dist, w, h, noMerge: noMerge);
    // 内容包围盒（原始前景）
    var minX = 1 << 30, minY = 1 << 30, maxX = -1, maxY = -1;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (bin[y * w + x]) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }
    if (maxX < minX) return const [];

    final bw = (maxX - minX + 1).toDouble();
    final bh = (maxY - minY + 1).toDouble();
    // fitToFrame：按整幅图（而非墨迹包围盒）等比映射，保留元素在画布中的
    // 真实位置。誊写回退位图只含少量标点，若按墨迹包围盒归一化会被拉伸到
    // 画布边缘（标点飞到行首行尾）。
    final double scale;
    final double cx, cy;
    if (fitToFrame) {
      scale = math.min(maxW / w, maxH / h).clamp(0.01, 8.0);
      cx = w / 2;
      cy = h / 2;
    } else {
      scale = math.min(maxW / bw, maxH / bh).clamp(0.02, 8.0);
      cx = (minX + maxX) / 2;
      cy = (minY + maxY) / 2;
    }

    // 前景色（决定粉笔颜色）：平均前景色
    var fr = 0, fgc = 0, fb = 0, fn = 0;
    for (var i = 0; i < w * h; i++) {
      if (bin[i]) {
        fr += rgba[i * 4];
        fgc += rgba[i * 4 + 1];
        fb += rgba[i * 4 + 2];
        fn++;
      }
    }
    final avgColor = ui.Color.fromARGB(
        255, fr ~/ math.max(1, fn), fgc ~/ math.max(1, fn), fb ~/ math.max(1, fn));
    final argb = avgColor.toARGB32();
    final bright = ((argb >> 16 & 0xFF) + (argb >> 8 & 0xFF) + (argb & 0xFF)) / 3;
    // 深色线条 → 白粉笔（黑板语义）；浅/彩色线条 → 最近粉笔色
    final chalkColor =
        bright < 128 ? const ui.Color(0xFFF6F1E4) : _nearest(avgColor);

    var droppedText = 0;
    var droppedLine = 0;
    final out = <AiStrokeSpec>[];
    for (final s in strokes) {
      if (s.length < 6) continue;
      if (textBoxes.isNotEmpty) {
        // 框内笔画剔除：文本已被誊写重写，原图框内笔画不再上屏（与远程
        // 分支的「框外临摹」语义一致；此前本地兜底会把原字骨架也画上去，
        // 与重写文字双重叠加）。
        final mid = ui.Offset(
          (s.first.$1 + s.last.$1) / 2,
          (s.first.$2 + s.last.$2) / 2,
        );
        if (textBoxes.any((b) => b.contains(mid))) {
          droppedText++;
          continue;
        }
        // 框外干扰线：格线/装订线特征的长直线丢弃
        if (_isBackgroundLine(s, w)) {
          droppedLine++;
          continue;
        }
      }
      // 三点滑动平均去骨架抖动（保端点），迭代 2 轮
      var cur = s;
      for (var round = 0; round < 2; round++) {
        final sm = <(int, int)>[cur.first];
        for (var i = 1; i < cur.length - 1; i++) {
          sm.add((
            (cur[i - 1].$1 + cur[i].$1 + cur[i + 1].$1) ~/ 3,
            (cur[i - 1].$2 + cur[i].$2 + cur[i + 1].$2) ~/ 3,
          ));
        }
        sm.add(cur.last);
        cur = sm;
      }
      final sm = cur;
      // 抽稀（保转折）→ 重采样：在图像空间做（eps/步长与分辨率挂钩，
      // 不受 fit 缩放影响——此前在世界坐标做，整页照片压到 0.35 比例后
      // 单字笔画仅 2~7 世界单位，被 RDP eps 0.9 直接折叠成 2 点直线段，
      // 真实照片实测质量崩坏的直接原因）；最后一步才映射到世界坐标。
      final imgPts = <ui.Offset>[
        for (final p in sm) ui.Offset(p.$1.toDouble(), p.$2.toDouble()),
      ];
      final thinImg = _catmullRomResample(_rdp(imgPts, 1.0), 7.0);
      final pts = <ui.Offset>[
        for (final p in thinImg)
          ui.Offset(
            anchor.dx + (p.dx - cx) * scale,
            anchor.dy + (p.dy - cy) * scale,
          )
      ];
      // 宽度：与远程管线同公式同口径（dist×2+1）×scale×1.12/0.962，
      // clamp 2.5~9.0。此前本地用 clamp(4.0, 8.0)：整页导入时比例粗细
      // 仅 ~1-2 世界单位，全部被顶到 4.0——比掩码笔画粗 4~8 倍，
      // 14 单位高的字直接糊成色块（真实照片实测质量崩坏的主因）。
      var d = 0.0;
      for (final p in s) {
        d += dist[p.$2 * w + p.$1];
      }
      d /= s.length;
      final size = ((d * 2 + 1.0) * scale * 1.12 / 0.962).clamp(2.5, 9.0);
      out.add(AiStrokeSpec(color: chalkColor, size: size, points: pts));
    }
    if (droppedText > 0 || droppedLine > 0) {
      debugPrint('[trace] 誊写兜底: 剔除框内笔画 $droppedText 条 / 背景直线 $droppedLine 条');
    }
    return out;
  }

  // ---------- 灰度 / Otsu ----------

  static List<int> _gray(Uint8List rgba, int w, int h) {
    final g = List<int>.filled(w * h, 0);
    for (var i = 0; i < w * h; i++) {
      g[i] = (rgba[i * 4] * 299 + rgba[i * 4 + 1] * 587 + rgba[i * 4 + 2] * 114) ~/ 1000;
    }
    return g;
  }

  static int _otsu(List<int> gray) {
    final hist = List<int>.filled(256, 0);
    for (final g in gray) {
      hist[g]++;
    }
    final total = gray.length;
    var sum = 0;
    for (var i = 0; i < 256; i++) {
      sum += i * hist[i];
    }
    var sumB = 0, wB = 0;
    var maxVar = -1.0, th = 128;
    for (var t = 0; t < 256; t++) {
      wB += hist[t];
      if (wB == 0) continue;
      final wF = total - wB;
      if (wF == 0) break;
      sumB += t * hist[t];
      final mB = sumB / wB, mF = (sum - sumB) / wF;
      final v = wB * wF * (mB - mF) * (mB - mF);
      if (v > maxVar) {
        maxVar = v;
        th = t;
      }
    }
    return th;
  }

  /// 形态学闭运算：膨胀→腐蚀（十字结构元，1 轮）。
  static List<bool> _close(List<bool> bin, int w, int h) {
    final dil = List<bool>.filled(w * h, false);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = y * w + x;
        if (bin[i] ||
            (x > 0 && bin[i - 1]) ||
            (x < w - 1 && bin[i + 1]) ||
            (y > 0 && bin[i - w]) ||
            (y < h - 1 && bin[i + w])) {
          dil[i] = true;
        }
      }
    }
    final ero = List<bool>.filled(w * h, true);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = y * w + x;
        if (x > 0 && !dil[i - 1]) ero[i] = false;
        if (x < w - 1 && !dil[i + 1]) ero[i] = false;
        if (y > 0 && !dil[i - w]) ero[i] = false;
        if (y < h - 1 && !dil[i + w]) ero[i] = false;
      }
    }
    // 保底：闭运算只增不大幅减（避免细笔画被腐蚀吃掉）
    for (var i = 0; i < w * h; i++) {
      if (bin[i]) ero[i] = true;
    }
    return ero;
  }

  // ---------- 预处理（移植自 OpenCV 实战管线：自适应阈值/彩墨/去横线） ----------

  /// 积分图 + box 均值的自适应阈值（抗光照不均）。
  /// 前景 = 像素 < 局部均值 - C。返回 true=前景（墨）。
  static List<bool> _adaptiveBin(List<int> gray, int w, int h, int block, int c) {
    // 积分图（(w+1)*(h+1)）
    final ii = List<int>.filled((w + 1) * (h + 1), 0);
    for (var y = 0; y < h; y++) {
      var rowSum = 0;
      for (var x = 0; x < w; x++) {
        rowSum += gray[y * w + x];
        ii[(y + 1) * (w + 1) + x + 1] = ii[y * (w + 1) + x + 1] + rowSum;
      }
    }
    final half = block ~/ 2;
    final out = List<bool>.filled(w * h, false);
    for (var y = 0; y < h; y++) {
      final y0 = math.max(0, y - half), y1 = math.min(h - 1, y + half);
      for (var x = 0; x < w; x++) {
        final x0 = math.max(0, x - half), x1 = math.min(w - 1, x + half);
        final area = (x1 - x0 + 1) * (y1 - y0 + 1);
        final s = ii[(y1 + 1) * (w + 1) + x1 + 1] -
            ii[y0 * (w + 1) + x1 + 1] -
            ii[(y1 + 1) * (w + 1) + x0] +
            ii[y0 * (w + 1) + x0];
        final mean = s / area;
        out[y * w + x] = gray[y * w + x] < mean - c;
      }
    }
    return out;
  }

  /// 墨水判定：无彩色(S<100) 或 足够暗(V<150)；红印章按色相单独排除。
  /// （蓝黑钢笔墨水 S=255 比蓝线还"彩"——不能只看饱和度）
  static List<bool> _inkEligible(Uint8List rgba, int w, int h) {
    final ok = List<bool>.filled(w * h, true);
    for (var i = 0; i < w * h; i++) {
      final r = rgba[i * 4], g = rgba[i * 4 + 1], b = rgba[i * 4 + 2];
      final mx = math.max(r, math.max(g, b));
      final mn = math.min(r, math.min(g, b));
      final v = mx;
      final s = mx == 0 ? 0 : (mx - mn) * 255 ~/ mx;
      // 色相近似判定红章（红/品红区间）
      var isRed = false;
      if (s > 150) {
        // 红色系：r 最高且 g、b 低
        if (r == mx && g < r * 0.55 && b < r * 0.75) isRed = true;
      }
      final ink = (s < 100) || (v < 150);
      ok[i] = ink && !isRed;
    }
    return ok;
  }

  /// 连通域去小噪点（8 连通 BFS，面积 < minArea 删除）。
  static void _removeSmallComponents(
      List<bool> bin, int w, int h, int minArea) {
    final lab = List<int>.filled(w * h, -1);
    final queue = <int>[];
    var n = 0;
    for (var start = 0; start < w * h; start++) {
      if (!bin[start] || lab[start] >= 0) continue;
      n++;
      var area = 0;
      lab[start] = n;
      queue.clear();
      queue.add(start);
      var head = 0;
      while (head < queue.length) {
        final i = queue[head++];
        area++;
        final x = i % w, y = i ~/ w;
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            if (dx == 0 && dy == 0) continue;
            final nx = x + dx, ny = y + dy;
            if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
            final ni = ny * w + nx;
            if (bin[ni] && lab[ni] < 0) {
              lab[ni] = n;
              queue.add(ni);
            }
          }
        }
      }
      if (area < minArea) {
        for (final i in queue) {
          bin[i] = false;
        }
      }
    }
  }

  /// nearest 旋转（绕图中心）。
  static List<bool> _rotate(
      List<bool> bin, int w, int h, double angDeg) {
    final ang = angDeg * math.pi / 180;
    final cos = math.cos(ang), sin = math.sin(ang);
    final cx = w / 2, cy = h / 2;
    final out = List<bool>.filled(w * h, false);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        // 逆变换：输出像素 ← 输入像素
        final sx = (x - cx) * cos + (y - cy) * sin + cx;
        final sy = -(x - cx) * sin + (y - cy) * cos + cy;
        final ix = sx.round(), iy = sy.round();
        if (ix >= 0 && iy >= 0 && ix < w && iy < h) {
          out[y * w + x] = bin[iy * w + ix];
        }
      }
    }
    return out;
  }

  /// 膨胀 / 腐蚀（矩形核，rx×ry）。
  static List<bool> _dilate(List<bool> bin, int w, int h, int rx, int ry) {
    final out = List<bool>.filled(w * h, false);
    for (var y = 0; y < h; y++) {
      final y0 = math.max(0, y - ry), y1 = math.min(h - 1, y + ry);
      for (var x = 0; x < w; x++) {
        final x0 = math.max(0, x - rx), x1 = math.min(w - 1, x + rx);
        var hit = false;
        for (var yy = y0; yy <= y1 && !hit; yy++) {
          for (var xx = x0; xx <= x1; xx++) {
            if (bin[yy * w + xx]) {
              hit = true;
              break;
            }
          }
        }
        out[y * w + x] = hit;
      }
    }
    return out;
  }

  static List<bool> _erode(List<bool> bin, int w, int h, int rx, int ry) {
    final inv = List<bool>.filled(w * h, false);
    for (var i = 0; i < w * h; i++) {
      inv[i] = !bin[i];
    }
    final dilInv = _dilate(inv, w, h, rx, ry);
    final out = List<bool>.filled(w * h, false);
    for (var i = 0; i < w * h; i++) {
      out[i] = !dilInv[i];
    }
    return out;
  }

  /// 投影法估计横线倾角（降采样粗估 1° + 全图细估 0.2°，范围 ±8°）。
  static double _estimateSkew(List<bool> bin, int w, int h) {
    List<bool> rot(List<bool> src, int ww, int hh, double a) =>
        _rotate(src, ww, hh, a);
    // 降采样 1/4 提速
    final sw = w ~/ 4, sh = h ~/ 4;
    final small = List<bool>.filled(sw * sh, false);
    for (var y = 0; y < sh; y++) {
      for (var x = 0; x < sw; x++) {
        small[y * sw + x] = bin[(y * 4) * w + (x * 4)];
      }
    }
    double projVar(List<bool> src, int ww, int hh, double a) {
      final r = rot(src, ww, hh, a);
      final rows = List<int>.filled(hh, 0);
      for (var y = 0; y < hh; y++) {
        for (var x = 0; x < ww; x++) {
          if (r[y * ww + x]) rows[y]++;
        }
      }
      var mean = 0.0;
      for (final v in rows) {
        mean += v;
      }
      mean /= hh;
      var vr = 0.0;
      for (final v in rows) {
        vr += (v - mean) * (v - mean);
      }
      return vr / hh;
    }

    var best = 0.0, bestV = -1.0;
    for (var a = -8.0; a <= 8.0; a += 1.0) {
      final v = projVar(small, sw, sh, a);
      if (v > bestV) {
        bestV = v;
        best = a;
      }
    }
    for (var a = best - 1.0; a <= best + 1.0; a += 0.2) {
      final v = projVar(bin, w, h, a);
      if (v > bestV) {
        bestV = v;
        best = a;
      }
    }
    return best;
  }

  /// 去横线主流程（横线纸/蓝线纸/方格线）：投影转正 → 横向膨胀桥接 →
  /// 超长核开运算提线（×2 遍清残线）→ 安全网（候选组件高度过滤）→
  /// 转回原角度扣除 → 竖向闭运算修补笔画缺口 → 孤立扁平残段清除。
  /// 返回 (处理后二值图, 估计倾角)。
  static (List<bool>, double) _removeLines(List<bool> bin, int w, int h) {
    final ang = _estimateSkew(bin, w, h);
    final rot = _rotate(bin, w, h, ang);
    // 无横线图自动空跑：核长 0.9×宽，笔画不可能达到
    final klen = math.max(80, (w * 0.55).toInt());
    const brkLen = 20;
    var cur = rot;
    // ignore: unused_local_variable
    var removedAny = false;
    final lineMask = List<bool>.filled(w * h, false);
    for (var pass = 0; pass < 2; pass++) {
      final dil = _dilate(cur, w, h, brkLen, 0);
      // 开运算 = 腐蚀 + 膨胀（横长核）
      var op = _erode(dil, w, h, klen ~/ 2, 0);
      op = _dilate(op, w, h, klen ~/ 2, 0);
      // 安全网：候选组件高度 > max(10, 0.06H) 剔除（那是笔画群不是线）
      final lab = List<int>.filled(w * h, -1);
      final queue = <int>[];
      var n = 0;
      final maxH = math.max(10.0, h * 0.06);
      for (var start = 0; start < w * h; start++) {
        if (!op[start] || lab[start] >= 0) continue;
        n++;
        final members = <int>[];
        var minY = 1 << 30, maxY = -1;
        lab[start] = n;
        queue.clear();
        queue.add(start);
        var head = 0;
        while (head < queue.length) {
          final i = queue[head++];
          members.add(i);
          if (i ~/ w < minY) minY = i ~/ w;
          if (i ~/ w > maxY) maxY = i ~/ w;
          final x = i % w, y = i ~/ w;
          for (var dy = -1; dy <= 1; dy++) {
            for (var dx = -1; dx <= 1; dx++) {
              if (dx == 0 && dy == 0) continue;
              final nx = x + dx, ny = y + dy;
              if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
              final ni = ny * w + nx;
              if (op[ni] && lab[ni] < 0) {
                lab[ni] = n;
                queue.add(ni);
              }
            }
          }
        }
        if (maxY - minY > maxH) {
          for (final i in members) {
            op[i] = false;
          }
        }
      }
      var any = false;
      for (var i = 0; i < w * h; i++) {
        if (op[i]) {
          lineMask[i] = true;
          any = true;
        }
      }
      if (any) removedAny = true;
      final next = List<bool>.filled(w * h, false);
      for (var i = 0; i < w * h; i++) {
        next[i] = cur[i] && !op[i];
      }
      cur = next;
    }
    var noLine = cur;
    // 转回原角度
    noLine = _rotate(noLine, w, h, -ang);
    // 只能在原有墨水像素里删（旋转插值不新增墨）
    for (var i = 0; i < w * h; i++) {
      noLine[i] = noLine[i] && bin[i];
    }
    // 收尾：孤立扁平残段（宽 >0.06W、高 ≤8、长宽比 >10）
    _removeFlatFragments(noLine, w, h);
    // 竖向闭运算修补笔画缺口
    final closed = _dilate(noLine, w, h, 0, 2);
    final closed2 = _erode(closed, w, h, 0, 2);
    // 保底：闭运算不应腐蚀掉已保留的笔画（注意是去线后的 noLine，不是原始 bin）
    for (var i = 0; i < w * h; i++) {
      if (noLine[i]) closed2[i] = true;
    }
    return (closed2, ang);
  }

  /// 模型掩码的贯穿线删除（与远程管线同语义）：仅当存在整行/整列
  /// 长墨线（覆盖 ≥ 70% 边长，真格线/页边）时才启动；用行/列游程扫描
  /// 实现（等价于长程开运算，但不重蹈 Otsu 兜底路径大核腐蚀的性能坑）。
  ///
  /// 此前误用 Otsu 路径的 [_removeLines]（55% 宽核 + 膨胀桥接）：真实照片
  /// 实测会把整行文字当横线删掉——掩码被大面积吃掉只剩碎笔。
  static List<bool> _removeRulesGated(List<bool> bin, int w, int h) {
    final rowCount = List<int>.filled(h, 0);
    final colCount = List<int>.filled(w, 0);
    for (var y = 0; y < h; y++) {
      final base = y * w;
      for (var x = 0; x < w; x++) {
        if (bin[base + x]) {
          rowCount[y]++;
          colCount[x]++;
        }
      }
    }
    var rowMax = 0, colMax = 0;
    for (var y = 0; y < h; y++) {
      if (rowCount[y] > rowMax) rowMax = rowCount[y];
    }
    for (var x = 0; x < w; x++) {
      if (colCount[x] > colMax) colMax = colCount[x];
    }
    final hasH = rowMax > w * 0.70;
    final hasV = colMax > h * 0.70;
    if (!hasH && !hasV) return bin; // 无贯穿长线：零损耗
    var cur = bin;
    if (hasH) {
      // 竖 3 膨胀桥接 → 横 5 闭运算 → 行游程 ≥ k 判线 → 3×3 膨胀护边 → 扣除
      var t = _dilate(cur, w, h, 0, 1);
      t = _closeRect(t, w, h, 2, 0);
      final k = math.max(60, (w * 0.30).toInt());
      final line = List<bool>.filled(w * h, false);
      for (var y = 0; y < h; y++) {
        final base = y * w;
        var x = 0;
        while (x < w) {
          if (t[base + x]) {
            var x2 = x;
            while (x2 < w && t[base + x2]) {
              x2++;
            }
            if (x2 - x >= k) {
              for (var i = x; i < x2; i++) {
                line[base + i] = true;
              }
            }
            x = x2;
          } else {
            x++;
          }
        }
      }
      final lineD = _dilate(line, w, h, 1, 1);
      final out = List<bool>.filled(w * h, false);
      for (var i = 0; i < w * h; i++) {
        out[i] = cur[i] && !lineD[i];
      }
      cur = out;
    }
    if (hasV) {
      // 横 3 膨胀桥接 → 竖 5 闭运算 → 列游程 ≥ k 判线 → 3×3 膨胀护边 → 扣除
      var t = _dilate(cur, w, h, 1, 0);
      t = _closeRect(t, w, h, 0, 2);
      final k = math.max(60, (h * 0.30).toInt());
      final line = List<bool>.filled(w * h, false);
      for (var x = 0; x < w; x++) {
        var y = 0;
        while (y < h) {
          if (t[y * w + x]) {
            var y2 = y;
            while (y2 < h && t[y2 * w + x]) {
              y2++;
            }
            if (y2 - y >= k) {
              for (var i = y; i < y2; i++) {
                line[i * w + x] = true;
              }
            }
            y = y2;
          } else {
            y++;
          }
        }
      }
      final lineD = _dilate(line, w, h, 1, 1);
      final out = List<bool>.filled(w * h, false);
      for (var i = 0; i < w * h; i++) {
        out[i] = cur[i] && !lineD[i];
      }
      cur = out;
    }
    return cur;
  }

  /// 矩形闭运算（膨胀→腐蚀，十字/矩形核 rx×ry）。
  static List<bool> _closeRect(List<bool> bin, int w, int h, int rx, int ry) {
    final dil = _dilate(bin, w, h, rx, ry);
    return _erode(dil, w, h, rx, ry);
  }

  /// 孤立扁平残段清除：宽 >0.06W、高 ≤8、长宽比 >10 的连通域。
  static void _removeFlatFragments(List<bool> bin, int w, int h) {
    final lab = List<int>.filled(w * h, -1);
    final queue = <int>[];
    for (var start = 0; start < w * h; start++) {
      if (!bin[start] || lab[start] >= 0) continue;
      final members = <int>[];
      var minX = 1 << 30, maxX = -1, minY = 1 << 30, maxY = -1;
      lab[start] = 0;
      queue.clear();
      queue.add(start);
      var head = 0;
      while (head < queue.length) {
        final i = queue[head++];
        members.add(i);
        final x = i % w, y = i ~/ w;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            if (dx == 0 && dy == 0) continue;
            final nx = x + dx, ny = y + dy;
            if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
            final ni = ny * w + nx;
            if (bin[ni] && lab[ni] < 0) {
              lab[ni] = 0;
              queue.add(ni);
            }
          }
        }
      }
      final bw = maxX - minX + 1, bh = maxY - minY + 1;
      if (bw > w * 0.06 && bh <= 8 && bw / math.max(1, bh) > 10) {
        for (final i in members) {
          bin[i] = false;
        }
      }
    }
  }

  /// 骨架剪枝：删除端点出发、长度 ≤ maxSpur、终止于节点的短分支（飞白刺）。
  static void _pruneSpurs(List<bool> skel, int w, int h, int maxSpur) {
    int nb(int x, int y) {
      var n = 0;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          final nx = x + dx, ny = y + dy;
          if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
          if (skel[ny * w + nx]) n++;
        }
      }
      return n;
    }

    for (var pass = 0; pass < 2; pass++) {
      final ends = <(int, int)>[];
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          if (skel[y * w + x] && nb(x, y) == 1) ends.add((x, y));
        }
      }
      for (final (ex, ey) in ends) {
        if (!skel[ey * w + ex]) continue;
        final path = <(int, int)>[ (ex, ey) ];
        var cx = ex, cy = ey;
        var px = -1, py = -1;
        var reachedNode = false;
        while (path.length <= maxSpur) {
          (int, int)? nxt;
          var cnt = 0;
          for (var dy = -1; dy <= 1; dy++) {
            for (var dx = -1; dx <= 1; dx++) {
              if (dx == 0 && dy == 0) continue;
              final nx = cx + dx, ny = cy + dy;
              if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
              if (nx == px && ny == py) continue;
              final ni = ny * w + nx;
              if (!skel[ni]) continue;
              if (path.length >= 2 && ni == path[path.length - 2].$1 + path[path.length - 2].$2 * w) {
                continue;
              }
              cnt++;
              nxt = (nx, ny);
            }
          }
          if (cnt != 1) {
            reachedNode = nb(cx, cy) >= 3;
            break;
          }
          path.add(nxt!);
          px = cx;
          py = cy;
          cx = nxt.$1;
          cy = nxt.$2;
        }
        // 短分支且终止于节点 → 是刺
        if (path.length <= maxSpur && reachedNode) {
          for (final p in path) {
            skel[p.$2 * w + p.$1] = false;
          }
        }
      }
    }
  }


  // ---------- Zhang-Suen 细化 ----------

  static List<bool> _thin(List<bool> bin, int w, int h) {
    final img = List<bool>.from(bin);
    final toDelete = <int>[];
    var changed = true;
    while (changed) {
      changed = false;
      for (var pass = 0; pass < 2; pass++) {
        toDelete.clear();
        for (var y = 1; y < h - 1; y++) {
          for (var x = 1; x < w - 1; x++) {
            final i = y * w + x;
            if (!img[i]) continue;
            final p2 = img[i - w],
                p3 = img[i - w + 1],
                p4 = img[i + 1],
                p5 = img[i + w + 1],
                p6 = img[i + w],
                p7 = img[i + w - 1],
                p8 = img[i - 1],
                p9 = img[i - w - 1];
            final b = [p2, p3, p4, p5, p6, p7, p8, p9];
            var bn = 0;
            for (final v in b) {
              if (v) bn++;
            }
            if (bn < 2 || bn > 6) continue;
            var a = 0;
            for (var k = 0; k < 8; k++) {
              if (!b[k] && b[(k + 1) % 8]) a++;
            }
            if (a != 1) continue;
            if (pass == 0) {
              if (p2 && p4 && p6) continue;
              if (p4 && p6 && p8) continue;
            } else {
              if (p2 && p4 && p8) continue;
              if (p2 && p6 && p8) continue;
            }
            toDelete.add(i);
          }
        }
        if (toDelete.isNotEmpty) {
          changed = true;
          for (final i in toDelete) {
            img[i] = false;
          }
        }
      }
    }
    return img;
  }

  /// 骨架点到背景的近似距离（BFS 多源）。
  static List<double> _distanceToBackground(List<bool> skel, int w, int h) {
    final dist = List<double>.filled(w * h, 0);
    final queue = <int>[];
    for (var i = 0; i < w * h; i++) {
      if (!skel[i]) {
        dist[i] = 0;
        queue.add(i);
      } else {
        dist[i] = -1;
      }
    }
    var head = 0;
    while (head < queue.length) {
      final i = queue[head++];
      final x = i % w, y = i ~/ w;
      for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        final nx = x + dx, ny = y + dy;
        if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
        final ni = ny * w + nx;
        if (dist[ni] < 0) {
          dist[ni] = dist[i] + 1;
          queue.add(ni);
        }
      }
    }
    return dist;
  }

  // ---------- 笔画追踪 ----------

  /// 返回骨架路径（图像坐标点列）。
  static List<List<(int, int)>> _traceStrokes(
      List<bool> skel, List<double> dist, int w, int h,
      {bool noMerge = false}) {
    final visited = List<bool>.filled(w * h, false);
    int nb(int x, int y) {
      var n = 0;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          final nx = x + dx, ny = y + dy;
          if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
          if (skel[ny * w + nx]) n++;
        }
      }
      return n;
    }

    final ends = <(int, int)>[];
    final nodes = <(int, int)>[];
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (!skel[y * w + x]) continue;
        final n = nb(x, y);
        if (n == 1) ends.add((x, y));
        if (n >= 3) nodes.add((x, y));
      }
    }

    final strokes = <List<(int, int)>>[];

    void walkFrom(int x0, int y0) {
      final path = <(int, int)>[(x0, y0)];
      visited[y0 * w + x0] = true;
      var x = x0, y = y0;
      while (true) {
        final cands = <(int, int)>[];
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            if (dx == 0 && dy == 0) continue;
            final nx = x + dx, ny = y + dy;
            if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
            final ni = ny * w + nx;
            if (skel[ni] && !visited[ni]) cands.add((nx, ny));
          }
        }
        if (cands.isEmpty) break;
        // 优先延续方向：与上一方向的余弦相似度
        (int, int)? best;
        if (path.length >= 2) {
          final px0 = x - path[path.length - 2].$1;
          final py0 = y - path[path.length - 2].$2;
          final pl = math.sqrt(px0 * px0 + py0 * py0);
          if (pl > 0.001) {
            final ux = px0 / pl, uy = py0 / pl;
            var bestCos = -0.999;
            for (final c in cands) {
              final vx = c.$1 - x, vy = c.$2 - y;
              final vl = math.sqrt(vx * vx + vy * vy);
              if (vl < 0.001) continue;
              final cos = (vx * ux + vy * uy) / vl;
              if (cos > bestCos) {
                bestCos = cos;
                best = c;
              }
            }
          }
        }
        final nxt = best ?? cands.first;
        visited[nxt.$2 * w + nxt.$1] = true;
        path.add(nxt);
        x = nxt.$1;
        y = nxt.$2;
      }
      if (path.length >= 6) strokes.add(path);
    }

    // 从端点开始
    for (final (ex, ey) in ends) {
      if (!visited[ey * w + ex]) walkFrom(ex, ey);
    }
    // 节点间的剩余段
    for (final (nx, ny) in nodes) {
      final cands = <(int, int)>[];
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          final ax = nx + dx, ay = ny + dy;
          if (ax < 0 || ay < 0 || ax >= w || ay >= h) continue;
          final ai = ay * w + ax;
          if (skel[ai] && !visited[ai]) cands.add((ax, ay));
        }
      }
      for (final c in cands) {
        if (!visited[c.$1 + c.$2 * w]) walkFrom(c.$1, c.$2);
      }
    }
    // 剩余环
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (skel[y * w + x] && !visited[y * w + x]) walkFrom(x, y);
      }
    }

    if (noMerge) return strokes;

    // 服务端同款两级合并（junction v4b + gap）：骨架在交叉点被切碎
    //（真实照片实测：~767 个交叉点把字切成 ~1800 段平均 5.6px 的碎段），
    // 端点聚簇配对 + BFS 链式拼回完整笔画。旧的单遍贪心合并（3.5px+
    // cos0.2）拼不回交叉密集的手写体——本地路径质量远差于远程的直接原因。
    var merged = junctionMerge(strokes);
    merged = gapMerge(merged);
    return merged;
  }

  // ---------- 工具 ----------

  // ---------- 服务端合并算法移植（scripts/junction_merge.py v4b +
  // skeleton_pipeline.py gap_merge；语义逐行对齐，性能按 Dart 调整） ----------

  /// 交叉点邻域聚类合并 v4b：端点聚簇（r ≤ clusterR）→ 簇内方向延续配对
  /// （度数守恒）→ BFS 链式合并。把交叉点切碎的骨架段拼回完整笔画。
  static List<List<(int, int)>> junctionMerge(
    List<List<(int, int)>> strokes, {
    double clusterR = 3.0,
    double mergeCos = -0.5,
  }) {
    final n = strokes.length;
    if (n < 2) return strokes;
    final ne = n * 2;
    (int, int) endPt(int e) {
      final i = e ~/ 2;
      return e % 2 == 0 ? strokes[i][0] : strokes[i][strokes[i].length - 1];
    }

    int other(int e) => e % 2 == 0 ? e + 1 : e - 1;

    final parent = List<int>.generate(ne, (i) => i);
    int find(int x) {
      while (parent[x] != x) {
        parent[x] = parent[parent[x]];
        x = parent[x];
      }
      return x;
    }

    void union(int a, int b) {
      final ra = find(a), rb = find(b);
      if (ra != rb) parent[rb] = ra;
    }

    for (var a = 0; a < ne; a++) {
      for (var b = a + 1; b < ne; b++) {
        if (a ~/ 2 == b ~/ 2) continue;
        final pa = endPt(a), pb = endPt(b);
        final dx = (pa.$1 - pb.$1).toDouble(), dy = (pa.$2 - pb.$2).toDouble();
        if (math.sqrt(dx * dx + dy * dy) <= clusterR) union(a, b);
      }
    }

    (double, double)? enterDir(int e) {
      final i = e ~/ 2;
      final s = strokes[i];
      if (s.length < 2) return null;
      final p = endPt(e);
      final inner = e % 2 == 0 ? s[1] : s[s.length - 2];
      final vx = (p.$1 - inner.$1).toDouble();
      final vy = (p.$2 - inner.$2).toDouble();
      final l = math.sqrt(vx * vx + vy * vy);
      if (l < 1e-9) return null;
      return (vx / l, vy / l);
    }

    final byCluster = <int, List<int>>{};
    for (var e = 0; e < ne; e++) {
      byCluster.putIfAbsent(find(e), () => []).add(e);
    }

    final link = <int, int>{};
    final usedEnd = <int>{};
    for (final members in byCluster.values) {
      final cand = <(double, int, int)>[];
      for (var ai = 0; ai < members.length; ai++) {
        for (var bi = ai + 1; bi < members.length; bi++) {
          final a = members[ai], b = members[bi];
          if (a ~/ 2 == b ~/ 2) continue;
          final da = enterDir(a);
          if (da == null) continue;
          final jb = b ~/ 2;
          final sb = strokes[jb];
          if (sb.length < 2) continue;
          final innerB = b % 2 == 0 ? sb[1] : sb[sb.length - 2];
          final pb = endPt(b);
          final dx = (innerB.$1 - pb.$1).toDouble();
          final dy = (innerB.$2 - pb.$2).toDouble();
          final dl = math.sqrt(dx * dx + dy * dy);
          if (dl < 1e-9) continue;
          final cos = da.$1 * (dx / dl) + da.$2 * (dy / dl);
          if (cos >= mergeCos) cand.add((cos, a, b));
        }
      }
      cand.sort((x, y) => y.$1.compareTo(x.$1));
      for (final (_, a, b) in cand) {
        if (usedEnd.contains(a) || usedEnd.contains(b)) continue;
        link[a] = b;
        link[b] = a;
        usedEnd.add(a);
        usedEnd.add(b);
      }
    }

    final usedSeg = List<bool>.filled(n, false);
    final result = <List<(int, int)>>[];

    List<(int, int)> assemble(List<(int, bool)> chain) {
      final pts = <(int, int)>[];
      for (final (si, enterHead) in chain) {
        final seg = strokes[si];
        if (pts.isEmpty) {
          pts.addAll(enterHead ? seg.reversed.toList() : seg);
        } else {
          final dHead = _dist(seg[0], pts[pts.length - 1]);
          final dTail = _dist(seg[seg.length - 1], pts[pts.length - 1]);
          if (dHead <= dTail) {
            pts.addAll(seg.skip(1));
          } else {
            pts.addAll(seg.reversed.skip(1));
          }
        }
      }
      return pts;
    }

    List<int> bfsDir(int startEnd) {
      final order = <int>[];
      final q = <int>[startEnd];
      final seen = <int>{startEnd};
      var head = 0;
      while (head < q.length) {
        final e = q[head++];
        if (!link.containsKey(e)) break;
        final nxt = link[e]!;
        final j = nxt ~/ 2;
        if (usedSeg[j]) break;
        usedSeg[j] = true;
        order.add(j);
        final o = other(nxt);
        if (!seen.contains(o)) {
          seen.add(o);
          q.add(o);
        }
      }
      return order;
    }

    for (var startI = 0; startI < n; startI++) {
      if (usedSeg[startI]) continue;
      usedSeg[startI] = true;
      final tail = bfsDir(startI * 2 + 1);
      final head = bfsDir(startI * 2);
      final chain = <(int, bool)>[
        for (final e in head.reversed) (e, e % 2 == 0),
        (startI, false),
        for (final e in tail) (e, e % 2 == 0),
      ];
      result.add(assemble(chain));
    }
    return result;
  }

  static double _dist((int, int) a, (int, int) b) {
    final dx = (a.$1 - b.$1).toDouble(), dy = (a.$2 - b.$2).toDouble();
    return math.sqrt(dx * dx + dy * dy);
  }

  /// 断笔拼接（gap_merge）：断开 ≤ maxGap 且出笔方向对齐的笔画贪心配对
  /// （分数 = min(cos 入, cos 出) - 0.02×距离），多轮直到无合并。
  static List<List<(int, int)>> gapMerge(
    List<List<(int, int)>> strokes, {
    double maxGap = 10.0,
    double cosMin = 0.3,
    int rounds = 3,
  }) {
    var cur = strokes;
    for (var r = 0; r < rounds; r++) {
      if (cur.length < 2) break;
      final link = _gapLinks(cur, maxGap, cosMin);
      if (link.isEmpty) break;
      final seen = <int>{};
      final out = <List<(int, int)>>[];
      for (var i = 0; i < cur.length; i++) {
        if (seen.contains(i)) continue;
        final (pts, used) = _assembleChain(cur, link, i);
        seen.addAll(used);
        out.add(pts);
      }
      cur = out;
    }
    return cur;
  }

  static Map<int, int> _gapLinks(
      List<List<(int, int)>> cur, double maxGap, double cosMin) {
    final keys = <int>[];
    final coord = <int, (int, int)>{};
    final dirs = <int, (double, double)?>{};
    for (var i = 0; i < cur.length; i++) {
      final s = cur[i];
      if (s.length < 2) continue;
      for (final e in [0, 1]) {
        final k = i * 2 + e;
        keys.add(k);
        coord[k] = e == 0 ? s[0] : s[s.length - 1];
        dirs[k] = _outDir(s, e);
      }
    }
    final cand = <(double, int, int)>[];
    for (var ai = 0; ai < keys.length; ai++) {
      final ka = keys[ai];
      final pa = coord[ka]!;
      final da = dirs[ka];
      if (da == null) continue;
      for (var bi = ai + 1; bi < keys.length; bi++) {
        final kb = keys[bi];
        if (ka ~/ 2 == kb ~/ 2) continue;
        final pb = coord[kb]!;
        final db = dirs[kb];
        if (db == null) continue;
        final dx = (pb.$1 - pa.$1).toDouble();
        final dy = (pb.$2 - pa.$2).toDouble();
        final d = math.sqrt(dx * dx + dy * dy);
        if (d > maxGap || d < 0.01) continue;
        final gx = dx / d, gy = dy / d;
        final c1 = da.$1 * gx + da.$2 * gy;
        final c2 = -(db.$1 * gx + db.$2 * gy);
        final score = math.min(c1, c2);
        if (score >= cosMin) cand.add((score - 0.02 * d, ka, kb));
      }
    }
    cand.sort((x, y) => y.$1.compareTo(x.$1));
    final link = <int, int>{};
    final used = <int>{};
    for (final (_, ka, kb) in cand) {
      if (used.contains(ka) || used.contains(kb)) continue;
      link[ka] = kb;
      link[kb] = ka;
      used.add(ka);
      used.add(kb);
    }
    return link;
  }

  static (double, double)? _outDir(List<(int, int)> s, int e) {
    if (s.length < 2) return null;
    final p = e == 0 ? s[0] : s[s.length - 1];
    final q = e == 0 ? s[1] : s[s.length - 2];
    final vx = (q.$1 - p.$1).toDouble(), vy = (q.$2 - p.$2).toDouble();
    final l = math.sqrt(vx * vx + vy * vy);
    return l < 0.001 ? null : (vx / l, vy / l);
  }

  static (List<(int, int)>, Set<int>) _assembleChain(
      List<List<(int, int)>> cur, Map<int, int> link, int start) {
    var pts = List<(int, int)>.from(cur[start]);
    final used = <int>{start};
    // 尾向延伸：link[(cs,1)] = (ns, ne) → 段 ns 的 ne 端接上
    var k = _key(start, 1);
    while (link.containsKey(k)) {
      final nk = link[k]!;
      final ns = nk ~/ 2, ne = nk % 2;
      if (used.contains(ns)) break;
      final seg = cur[ns];
      // ne==0：link 指向 ns 头 → 顺序接（跳过重复端点）
      final seq = ne == 0 ? seg : seg.reversed.toList();
      pts.addAll(seq.skip(1));
      used.add(ns);
      k = _key(ns, 1 - ne);
    }
    // 头向延伸
    k = _key(start, 0);
    while (link.containsKey(k)) {
      final nk = link[k]!;
      final ns = nk ~/ 2, ne = nk % 2;
      if (used.contains(ns)) break;
      final seg = cur[ns];
      // ne==1：link 指向 ns 尾 → 顺序放到 pts 前
      final seq = ne == 1 ? seg : seg.reversed.toList();
      pts.insertAll(0, seq.take(seq.length - 1));
      used.add(ns);
      k = _key(ns, 1 - ne);
    }
    return (pts, used);
  }

  static int _key(int seg, int end) => seg * 2 + end;

  /// 背景线判定（格线/装订线）：直线度 ≥0.97、长度 ≥ 图宽 30%、
  /// 且角度接近水平/垂直（±3°）——手写字迹不会产生完美的横平竖直长直线。
  /// （框内/框外的区分由调用方负责：誊写路径已先行剔除框内笔画。）
  static bool _isBackgroundLine(List<(int, int)> s, int w) {
    final p0 = ui.Offset(s.first.$1.toDouble(), s.first.$2.toDouble());
    final p1 = ui.Offset(s.last.$1.toDouble(), s.last.$2.toDouble());
    var pathLen = 0.0;
    for (var i = 1; i < s.length; i++) {
      pathLen += (ui.Offset(s[i].$1.toDouble(), s[i].$2.toDouble()) -
              ui.Offset(s[i - 1].$1.toDouble(), s[i - 1].$2.toDouble()))
          .distance;
    }
    final direct = (p1 - p0).distance;
    final straightness = pathLen > 0 ? direct / pathLen : 0.0;
    if (straightness < 0.97 || direct < w * 0.3) return false;
    final angle = ((p1.dy - p0.dy) / math.max(1e-6, (p1.dx - p0.dx).abs()))
        .abs();
    final vertical = (p1.dx - p0.dx).abs() < (p1.dy - p0.dy).abs() * 0.05;
    if (!vertical && angle > 0.05) return false; // tan(3°)≈0.05
    return true;
  }

  static ui.Color _nearest(ui.Color c) {
    var best = palette.first;
    var bestD = 1 << 30;
    for (final p in palette) {
      final pa = p.toARGB32(), ca = c.toARGB32();
      final dr = (pa >> 16 & 0xFF) - (ca >> 16 & 0xFF);
      final dg = (pa >> 8 & 0xFF) - (ca >> 8 & 0xFF);
      final db = (pa & 0xFF) - (ca & 0xFF);
      final d = dr * dr + dg * dg + db * db;
      if (d < bestD) {
        bestD = d;
        best = p;
      }
    }
    return best;
  }

  /// Ramer–Douglas–Peucker 抽稀。
  static List<ui.Offset> _rdp(List<ui.Offset> pts, double eps) {
    if (pts.length < 3) return pts;
    final keep = List<bool>.filled(pts.length, false);
    keep[0] = keep[pts.length - 1] = true;
    void simp(int a, int b) {
      if (b <= a + 1) return;
      final p = pts[a], q = pts[b];
      final dx = q.dx - p.dx, dy = q.dy - p.dy;
      final len = math.sqrt(dx * dx + dy * dy);
      var maxD = -1.0;
      var idx = -1;
      for (var i = a + 1; i < b; i++) {
        final t = pts[i];
        final d = len == 0
            ? (t - p).distance
            : ((dx * (t.dy - p.dy) - dy * (t.dx - p.dx)).abs() / len);
        if (d > maxD) {
          maxD = d;
          idx = i;
        }
      }
      if (maxD > eps && idx > 0) {
        keep[idx] = true;
        simp(a, idx);
        simp(idx, b);
      }
    }

    simp(0, pts.length - 1);
    return [for (var i = 0; i < pts.length; i++) if (keep[i]) pts[i]];
  }

  /// Centripetal Catmull-Rom 样条重采样：RDP 转折点 → 平滑密集点列。
  /// Chaikin 角切割平滑 + 弧长重采样：保形平滑（无样条过冲发散风险）。
  static List<ui.Offset> _catmullRomResample(
      List<ui.Offset> ptsRaw, double step) {
    // 去重：相邻重合点会让后续计算退化
    final pts = <ui.Offset>[ptsRaw.first];
    for (var i = 1; i < ptsRaw.length; i++) {
      if ((ptsRaw[i] - pts.last).distance > 0.01) pts.add(ptsRaw[i]);
    }
    if (pts.length < 3) return pts;
    // Chaikin 2 轮：每段切出 1/4、3/4 点（保形，绝不过冲）
    var cur = pts;
    for (var round = 0; round < 2; round++) {
      final next = <ui.Offset>[cur.first];
      for (var i = 0; i < cur.length - 1; i++) {
        final p = cur[i], q = cur[i + 1];
        next.add(ui.Offset(
          p.dx * 0.75 + q.dx * 0.25,
          p.dy * 0.75 + q.dy * 0.25,
        ));
        next.add(ui.Offset(
          p.dx * 0.25 + q.dx * 0.75,
          p.dy * 0.25 + q.dy * 0.75,
        ));
      }
      next.add(cur.last);
      cur = next;
    }
    // 弧长重采样到 step 间距。
    // v0.7.9 修复致命 bug：旧 carry 逻辑在段长 < step（Chaikin 输出必然
    // 如此）时发射点永不触发且 carry 被错误清零——整条路径只剩首尾 2 点，
    // 所有弯曲笔画被压成直线弦。真实照片实测：弧线 157px → 2pt。
    final out = <ui.Offset>[cur.first];
    var acc = 0.0; // 距上一发射点的累计距离
    for (var i = 1; i < cur.length; i++) {
      final segStart = cur[i - 1];
      final seg = cur[i] - segStart;
      final segLen = seg.distance;
      if (segLen < 1e-6) continue;
      var t = 0.0; // 本段内已走距离
      while (t + (step - acc) <= segLen) {
        t += step - acc;
        out.add(segStart + seg * (t / segLen));
        acc = 0.0;
      }
      acc += segLen - t;
    }
    if ((out.last - cur.last).distance > 1.0) out.add(cur.last);
    return out;
  }


}

