import 'dart:math' as math;
import 'dart:ui' as ui;

/// 一条子路径的采样折线。
class PathPolyline {
  final List<ui.Offset> points;
  final bool closed;
  PathPolyline(this.points, this.closed);

  /// 总长度（闭合含末段）。
  double get length {
    var len = 0.0;
    for (var i = 1; i < points.length; i++) {
      len += (points[i] - points[i - 1]).distance;
    }
    if (closed && points.length > 1) {
      len += (points.first - points.last).distance;
    }
    return len;
  }
}

/// SVG path `d` 属性解析器（M/L/H/V/C/S/Q/T/Z，含相对命令；A 不支持则降级直线）。
///
/// vtracer/spline 输出以绝对 M/L/C/Z 为主，这里做宽容解析：按弧长采样成折线，
/// 供粉笔笔画描边使用。
class SvgPathParser {
  /// 解析并采样。[sampleStep] 为曲线近似采样密度（坐标单位）。
  static List<PathPolyline> parse(String d, {double sampleStep = 4}) {
    final subpaths = <PathPolyline>[];
    final tokens = _tokenize(d);
    if (tokens.isEmpty) return subpaths;

    var i = 0;
    var cmd = '';
    var cx = 0.0, cy = 0.0; // 当前点
    var sx = 0.0, sy = 0.0; // 子路径起点
    var lastC2x = 0.0, lastC2y = 0.0; // 上一个三次曲线的第二控制点（S 反射）
    var lastQx = 0.0, lastQy = 0.0; // 上一个二次曲线的控制点（T 反射）
    var hadCurve = false, hadQuad = false;
    var cur = <ui.Offset>[];
    var started = false;

    void flush(bool closed) {
      if (cur.length >= 2) {
        subpaths.add(PathPolyline(cur, closed));
      }
      cur = <ui.Offset>[];
      started = false;
    }

    void addPt(double x, double y) {
      if (!started) {
        started = true;
      }
      cur.add(ui.Offset(x, y));
    }

    ui.Offset sampleCubic(
        ui.Offset p0, ui.Offset p1, ui.Offset p2, ui.Offset p3) {
      final approx =
          (p1 - p0).distance + (p2 - p1).distance + (p3 - p2).distance;
      final n = (approx / sampleStep).ceil().clamp(4, 32);
      var last = p0;
      for (var s = 1; s <= n; s++) {
        final t = s / n;
        final mt = 1 - t;
        final x = mt * mt * mt * p0.dx +
            3 * mt * mt * t * p1.dx +
            3 * mt * t * t * p2.dx +
            t * t * t * p3.dx;
        final y = mt * mt * mt * p0.dy +
            3 * mt * mt * t * p1.dy +
            3 * mt * t * t * p2.dy +
            t * t * t * p3.dy;
        final np = ui.Offset(x, y);
        if ((np - last).distance > 0.01) cur.add(np);
        last = np;
      }
      return p3;
    }

    ui.Offset sampleQuad(ui.Offset p0, ui.Offset p1, ui.Offset p2) {
      final approx = (p1 - p0).distance + (p2 - p1).distance;
      final n = (approx / sampleStep).ceil().clamp(4, 24);
      var last = p0;
      for (var s = 1; s <= n; s++) {
        final t = s / n;
        final mt = 1 - t;
        final x = mt * mt * p0.dx + 2 * mt * t * p1.dx + t * t * p2.dx;
        final y = mt * mt * p0.dy + 2 * mt * t * p1.dy + t * t * p2.dy;
        final np = ui.Offset(x, y);
        if ((np - last).distance > 0.01) cur.add(np);
        last = np;
      }
      return p2;
    }

    // 防御性上限：正常情况下 i 单调前进，至多 O(tokens) 轮；任何未预料的
    // 分支组合都不能让解析器把 UI 线程卡死。
    final maxIter = tokens.length * 8 + 1024;
    var iter = 0;
    while (i < tokens.length) {
      if (++iter > maxIter) break;
      final t = tokens[i];
      // tokens 混有命令字符串与数字；数字不是命令。
      final isCmd = t is String && _isCommand(t);
      if (isCmd) {
        cmd = t;
        i++;
        if (cmd == 'Z' || cmd == 'z') {
          if (started) {
            // 闭合：补回起点
            if (cur.isNotEmpty &&
                (cur.last - ui.Offset(sx, sy)).distance > 0.01) {
              cur.add(ui.Offset(sx, sy));
            }
            flush(true);
          }
          cx = sx;
          cy = sy;
          continue;
        }
      }
      if (cmd.isEmpty) {
        i++;
        continue;
      }
      final rel = cmd == cmd.toLowerCase();
      final C = cmd.toUpperCase();

      double num() {
        if (i >= tokens.length) return 0;
        final v = tokens[i];
        if (v is double) {
          i++;
          return v;
        }
        return 0; // 下一个是命令（数字不够）：不消费，交给外层
      }
      (double, double) pair({double? dx, double? dy}) {
        final x = num();
        final y = num();
        return (x + (dx ?? 0), y + (dy ?? 0));
      }

      switch (C) {
        case 'M':
          final (x, y) = pair(dx: rel ? cx : null, dy: rel ? cy : null);
          flush(false);
          cx = sx = x;
          cy = sy = y;
          addPt(x, y);
          // 隐式后续点按 L 处理
          cmd = rel ? 'l' : 'L';
        case 'L':
          final (x, y) = pair(dx: rel ? cx : null, dy: rel ? cy : null);
          cx = x;
          cy = y;
          addPt(x, y);
        case 'H':
          final x = num() + (rel ? cx : 0);
          cx = x;
          addPt(x, cy);
        case 'V':
          final y = num() + (rel ? cy : 0);
          cy = y;
          addPt(cx, y);
        case 'C':
          final sx0 = cx, sy0 = cy;
          final (x1, y1) = pair(dx: rel ? sx0 : null, dy: rel ? sy0 : null);
          final (x2, y2) = pair(dx: rel ? sx0 : null, dy: rel ? sy0 : null);
          final (x, y) = pair(dx: rel ? sx0 : null, dy: rel ? sy0 : null);
          final p0 = ui.Offset(sx0, sy0);
          cx = x;
          cy = y;
          lastC2x = x2;
          lastC2y = y2;
          hadCurve = true;
          final np = sampleCubic(
              p0, ui.Offset(x1, y1), ui.Offset(x2, y2), ui.Offset(x, y));
          addPt(np.dx, np.dy);
        case 'S':
          final sx0 = cx, sy0 = cy;
          final (x2, y2) = pair(dx: rel ? sx0 : null, dy: rel ? sy0 : null);
          final (x, y) = pair(dx: rel ? sx0 : null, dy: rel ? sy0 : null);
          final x1 = hadCurve ? 2 * sx0 - lastC2x : sx0;
          final y1 = hadCurve ? 2 * sy0 - lastC2y : sy0;
          final p0 = ui.Offset(sx0, sy0);
          cx = x;
          cy = y;
          lastC2x = x2;
          lastC2y = y2;
          hadCurve = true;
          final np = sampleCubic(
              p0, ui.Offset(x1, y1), ui.Offset(x2, y2), ui.Offset(x, y));
          addPt(np.dx, np.dy);
        case 'Q':
          final sx0 = cx, sy0 = cy;
          final (x1, y1) = pair(dx: rel ? sx0 : null, dy: rel ? sy0 : null);
          final (x, y) = pair(dx: rel ? sx0 : null, dy: rel ? sy0 : null);
          final p0 = ui.Offset(sx0, sy0);
          cx = x;
          cy = y;
          lastQx = x1;
          lastQy = y1;
          hadQuad = true;
          final np = sampleQuad(p0, ui.Offset(x1, y1), ui.Offset(x, y));
          addPt(np.dx, np.dy);
        case 'T':
          final sx0 = cx, sy0 = cy;
          final (x, y) = pair(dx: rel ? sx0 : null, dy: rel ? sy0 : null);
          final x1 = hadQuad ? 2 * sx0 - lastQx : sx0;
          final y1 = hadQuad ? 2 * sy0 - lastQy : sy0;
          final p0 = ui.Offset(sx0, sy0);
          cx = x;
          cy = y;
          lastQx = x1;
          lastQy = y1;
          hadQuad = true;
          final np = sampleQuad(p0, ui.Offset(x1, y1), ui.Offset(x, y));
          addPt(np.dx, np.dy);
        case 'A':
          // A rx ry x-axis-rotation large-arc-flag sweep-flag x y
          final rx = num().abs();
          final ry = num().abs();
          final rot = num();
          final largeArc = num() != 0;
          final sweep = num() != 0;
          final (x, y) = pair(dx: rel ? cx : null, dy: rel ? cy : null);
          final p0 = ui.Offset(cx, cy);
          final p1 = ui.Offset(x, y);
          cx = x;
          cy = y;
          if (rx <= 1e-6 || ry <= 1e-6 || (p0 - p1).distance <= 1e-6) {
            addPt(x, y); // 半径为零 → 退化成直线
            break;
          }
          final phi = rot * math.pi / 180.0;
          final cosP = math.cos(phi), sinP = math.sin(phi);
          final dx2 = (p0.dx - p1.dx) / 2, dy2 = (p0.dy - p1.dy) / 2;
          var x1p = cosP * dx2 + sinP * dy2;
          var y1p = -sinP * dx2 + cosP * dy2;
          var rx2 = rx * rx, ry2 = ry * ry;
          final x1p2 = x1p * x1p, y1p2 = y1p * y1p;
          final lambda = x1p2 / rx2 + y1p2 / ry2;
          if (lambda > 1) {
            final f = math.sqrt(lambda);
            rx2 *= lambda;
            ry2 *= lambda;
            x1p *= f;
            y1p *= f;
          }
          final numr = rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2;
          final den = rx2 * y1p2 + ry2 * x1p2;
          final coef = den == 0
              ? 0.0
              : (largeArc == sweep ? -1 : 1) *
                  math.sqrt(math.max(0.0, numr) / den);
          final cxp = coef * (math.sqrt(rx2) * y1p / math.sqrt(ry2));
          final cyp = coef * (-math.sqrt(ry2) * x1p / math.sqrt(rx2));
          final cxArc = cosP * cxp - sinP * cyp + (p0.dx + p1.dx) / 2;
          final cyArc = sinP * cxp + cosP * cyp + (p0.dy + p1.dy) / 2;
          double angleBetween(double ux, double uy, double vx, double vy) {
            final dot = ux * vx + uy * vy;
            final len = math.sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy));
            if (len <= 1e-12) return 0;
            var a = math.acos((dot / len).clamp(-1.0, 1.0));
            if (ux * vy - uy * vx < 0) a = -a;
            return a;
          }

          final ux = (x1p - cxp) / math.sqrt(rx2);
          final uy = (y1p - cyp) / math.sqrt(ry2);
          final vx = (-x1p - cxp) / math.sqrt(rx2);
          final vy = (-y1p - cyp) / math.sqrt(ry2);
          final theta1 = angleBetween(1, 0, ux, uy);
          var dTheta = angleBetween(ux, uy, vx, vy);
          if (!sweep && dTheta > 0) dTheta -= 2 * math.pi;
          if (sweep && dTheta < 0) dTheta += 2 * math.pi;
          final rMax = math.max(math.sqrt(rx2), math.sqrt(ry2));
          final n = (dTheta.abs() * rMax / sampleStep).ceil().clamp(4, 96);
          for (var sIdx = 1; sIdx <= n; sIdx++) {
            final t = theta1 + dTheta * sIdx / n;
            final ct = math.cos(t), st = math.sin(t);
            final xr = math.sqrt(rx2) * ct, yr = math.sqrt(ry2) * st;
            addPt(cosP * xr - sinP * yr + cxArc, sinP * xr + cosP * yr + cyArc);
          }
        default:
          // 未知命令（含 `Z` 后紧跟数字：Z 不消费参数，cmd 仍为 Z）：
          // 必须至少消费一个 token，否则 i 原地不动 → 死循环卡死 UI。
          final step = _argCount(C);
          i += step > 0 ? step : 1;
          continue;
      }
    }
    if (started && cur.length >= 2) {
      subpaths.add(PathPolyline(cur, false));
    }
    return subpaths;
  }

  static bool _isCommand(String t) => t.length == 1 && _letters.contains(t);

  static const _letters = 'MmLlHhVvCcSsQqTtZzAa';

  static int _argCount(String upper) {
    switch (upper) {
      case 'A':
        return 7;
      default:
        return 0;
    }
  }

  /// 词法：命令字母与数字（含负号/小数）。
  static List<dynamic> _tokenize(String d) {
    final out = <dynamic>[];
    var i = 0;
    while (i < d.length) {
      final c = d[i];
      if (_letters.contains(c)) {
        out.add(c);
        i++;
      } else if (c == '-' ||
          c == '.' ||
          (c.codeUnitAt(0) >= 0x30 && c.codeUnitAt(0) <= 0x39)) {
        final start = i;
        // 数字：可选负号、整数、小数、指数；SVG 允许省略分隔符（如 1-2、1.5.5）
        i++;
        var seenDot = c == '.';
        while (i < d.length) {
          final ch = d[i];
          if (ch.codeUnitAt(0) >= 0x30 && ch.codeUnitAt(0) <= 0x39) {
            i++;
          } else if (ch == '.' && !seenDot) {
            seenDot = true;
            i++;
          } else if ((ch == 'e' || ch == 'E') && i + 1 < d.length) {
            final nx = d[i + 1];
            if (nx == '-' ||
                nx == '+' ||
                (nx.codeUnitAt(0) >= 0x30 && nx.codeUnitAt(0) <= 0x39)) {
              i += 2;
              continue;
            }
            break;
          } else if (ch == '-' &&
              i > start &&
              d[i - 1] != 'e' &&
              d[i - 1] != 'E') {
            break; // 新负数
          } else {
            break;
          }
        }
        out.add(double.tryParse(d.substring(start, i)) ?? 0.0);
      } else {
        i++;
      }
    }
    return out;
  }
}
