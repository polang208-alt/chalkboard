import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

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
  static bool looksLikeLineArt(Uint8List rgba, int w, int h) {
    final gray = _gray(rgba, w, h);
    final th = _otsu(gray);
    var fg = 0;
    var fgSat = 0.0;
    for (var i = 0; i < w * h; i++) {
      final r = rgba[i * 4], g = rgba[i * 4 + 1], b = rgba[i * 4 + 2];
      final mx = math.max(r, math.max(g, b));
      final mn = math.min(r, math.min(g, b));
      if (gray[i] < th) {
        fg++;
        fgSat += mx == 0 ? 0 : (mx - mn) / mx;
      }
    }
    final frac = fg / (w * h);
    final avgSat = fn(fg, fgSat);
    // 线稿：前景占比适中偏低、前景低饱和（灰/黑线）
    return frac > 0.005 && frac < 0.45 && avgSat < 0.22;
  }

  static double fn(int fg, double satSum) =>
      fg == 0 ? 0 : satSum / fg;

  /// 骨架化入口。返回世界坐标笔画（fit 进 maxW×maxH，中心在 anchor）。
  static List<AiStrokeSpec> trace(
    Uint8List rgba,
    int w,
    int h, {
    ui.Offset anchor = ui.Offset.zero,
    double maxW = 720,
    double maxH = 480,
  }) {
    final gray = _gray(rgba, w, h);
    final th = _otsu(gray);
    // 前景 = 暗于阈值（白底黑线）。若前景占比 >50%，说明是深底浅线，反转。
    var fgCount = 0;
    for (final g in gray) {
      if (g < th) fgCount++;
    }
    final invert = fgCount > w * h / 2;
    final bin = List<bool>.generate(w * h, (i) {
      final v = gray[i] < th;
      return invert ? !v : v;
    });

    final skel = _thin(bin, w, h);

    // 线宽估计：每个骨架点到前景边界的距离（近似 = 局部宽度/2）
    final dist = _distanceToBackground(skel, w, h);

    // 追踪
    final strokes = _traceStrokes(skel, dist, w, h);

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
    final scale = math.min(maxW / bw, maxH / bh).clamp(0.02, 8.0);
    final cx = (minX + maxX) / 2, cy = (minY + maxY) / 2;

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
    final bright = (avgColor.red + avgColor.green + avgColor.blue) / 3;
    // 深色线条 → 白粉笔（黑板语义）；浅/彩色线条 → 最近粉笔色
    final chalkColor =
        bright < 128 ? const ui.Color(0xFFF6F1E4) : _nearest(avgColor);

    final out = <AiStrokeSpec>[];
    for (final s in strokes) {
      if (s.length < 6) continue;
      // 三点滑动平均去骨架抖动（保端点）
      final sm = <(int, int)>[s.first];
      for (var i = 1; i < s.length - 1; i++) {
        sm.add((
          (s[i - 1].$1 + s[i].$1 + s[i + 1].$1) ~/ 3,
          (s[i - 1].$2 + s[i].$2 + s[i + 1].$2) ~/ 3,
        ));
      }
      sm.add(s.last);
      final pts = <ui.Offset>[
        for (final p in sm)
          ui.Offset(
            anchor.dx + (p.$1 - cx) * scale,
            anchor.dy + (p.$2 - cy) * scale,
          )
      ];
      // 抽稀阈值随分辨率缩放（1024 图用小 eps 保细节）
      final thin = _rdp(pts, 0.9);
      // 宽度：平均骨架距离×2×scale → 世界单位粉笔粗细，clamp
      var d = 0.0;
      for (final p in s) {
        d += dist[p.$2 * w + p.$1];
      }
      d /= s.length;
      final size = (d * 2 * scale).clamp(2.5, 7.0);
      out.add(AiStrokeSpec(color: chalkColor, size: size, points: thin));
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
      List<bool> skel, List<double> dist, int w, int h) {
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
    (int, int)? pickNext(List<(int, int)> cands) {
      for (final c in cands.reversed) {
        if (!visited[c.$1 + c.$2 * w]) return c;
      }
      return null;
    }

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
        // 优先延续方向：与上一方向的余弦相似度（修复：正确归一化）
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
      final nxt = pickNext(cands);
      if (nxt != null) walkFrom(nxt.$1, nxt.$2);
    }
    // 剩余环
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (skel[y * w + x] && !visited[y * w + x]) walkFrom(x, y);
      }
    }
    // 短段合并：交叉笔画被节点切断的段，端点相接且方向连续则拼接
    (double, double) dirOf(List<(int, int)> s, bool head) {
      final p = head ? s[0] : s[s.length - 1];
      final q = head ? s[1] : s[s.length - 2];
      final vx = (q.$1 - p.$1).toDouble(), vy = (q.$2 - p.$2).toDouble();
      final l = math.sqrt(vx * vx + vy * vy);
      return l < 0.001 ? (0.0, 0.0) : (vx / l, vy / l);
    }

    // 短段吸附：交叉产生的小刺段（<14 点）就近并入长段
    for (var i = strokes.length - 1; i >= 0; i--) {
      final s = strokes[i];
      if (s.length >= 14 || s.length < 3) continue;
      var bestJ = -1, bestD = 1e9;
      var sHead = false, oHead = false;
      for (var j = 0; j < strokes.length; j++) {
        if (j == i || strokes[j].length < 6) continue;
        for (final mine in [true, false]) {
          final mp = mine ? s.first : s.last;
          for (final theirs in [true, false]) {
            final tp = theirs ? strokes[j].first : strokes[j].last;
            final d = math
                .sqrt(math.pow((mp.$1 - tp.$1).toDouble(), 2)
                    .toDouble() +
                    math.pow((mp.$2 - tp.$2).toDouble(), 2));
            if (d < bestD) {
              bestD = d;
              bestJ = j;
              sHead = mine;
              oHead = theirs;
            }
          }
        }
      }
      if (bestJ >= 0 && bestD < 6.0) {
        final other = strokes[bestJ];
        // mine=s尾&o头: s+other | mine=s尾&o尾: other+s反 | mine=s头&o头: s反+other | mine=s头&o尾: other+s
        final List<(int, int)> mergedList;
        if (!sHead && oHead) {
          mergedList = [...s, ...other];
        } else if (!sHead && !oHead) {
          mergedList = [...other, ...s.reversed];
        } else if (sHead && oHead) {
          mergedList = [...s.reversed, ...other];
        } else {
          mergedList = [...other, ...s];
        }
        strokes[bestJ] = mergedList;
        strokes.removeAt(i);
      }
    }

    var merged = true;
    while (merged) {
      merged = false;
      outer:
      for (var i = 0; i < strokes.length; i++) {
        if (strokes[i].length < 3) continue;
        final tailDir = dirOf(strokes[i], false);
        for (var j = 0; j < strokes.length; j++) {
          if (i == j || strokes[j].length < 3) continue;
          final pa = strokes[i].last;
          // 正接：j 首接 i 尾
          for (final flip in [false, true]) {
            final pb = flip ? strokes[j].last : strokes[j].first;
            final d = math.sqrt(math
                .pow((pa.$1 - pb.$1).toDouble(), 2)
                .toDouble() +
                math.pow((pa.$2 - pb.$2).toDouble(), 2));
            if (d > 4.5) continue;
            final headDir = dirOf(strokes[j], !flip);
            final cos = tailDir.$1 * headDir.$1 + tailDir.$2 * headDir.$2;
            if (cos < 0.12) continue; // 夹角 > ~83° 不接
            final tail = flip
                ? strokes[j].reversed.toList()
                : List<(int, int)>.from(strokes[j]);
            strokes[i] = [...strokes[i], ...tail.skip(1)];
            strokes.removeAt(j);
            merged = true;
            break outer;
          }
        }
      }
    }
    return strokes;
  }

  // ---------- 工具 ----------

  static ui.Color _nearest(ui.Color c) {
    var best = palette.first;
    var bestD = 1 << 30;
    for (final p in palette) {
      final dr = p.red - c.red, dg = p.green - c.green, db = p.blue - c.blue;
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
}

