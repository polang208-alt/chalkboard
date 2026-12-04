// _rdp / _catmullRomResample 行为验证（函数体从 skeleton.dart 复刻）。
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';

List<Offset> rdp(List<Offset> pts, double eps) {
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

List<Offset> catmullRomResample(List<Offset> ptsRaw, double step) {
  final pts = <Offset>[ptsRaw.first];
  for (var i = 1; i < ptsRaw.length; i++) {
    if ((ptsRaw[i] - pts.last).distance > 0.01) pts.add(ptsRaw[i]);
  }
  if (pts.length < 3) return pts;
  var cur = pts;
  for (var round = 0; round < 2; round++) {
    final next = <Offset>[cur.first];
    for (var i = 0; i < cur.length - 1; i++) {
      final p = cur[i], q = cur[i + 1];
      next.add(Offset(p.dx * 0.75 + q.dx * 0.25, p.dy * 0.75 + q.dy * 0.25));
      next.add(Offset(p.dx * 0.25 + q.dx * 0.75, p.dy * 0.25 + q.dy * 0.75));
    }
    next.add(cur.last);
    cur = next;
  }
  final out = <Offset>[cur.first];
  var acc = 0.0;
  for (var i = 1; i < cur.length; i++) {
    final segStart = cur[i - 1];
    final seg = cur[i] - segStart;
    final segLen = seg.distance;
    if (segLen < 1e-6) continue;
    var t = 0.0;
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

double pathLen(List<Offset> ps) {
  var L = 0.0;
  for (var i = 1; i < ps.length; i++) {
    L += (ps[i] - ps[i - 1]).distance;
  }
  return L;
}

void main() {
  test('rdp 保留弯曲', () {
    // 100px 弧线（四分之一圆）
    final arc = <Offset>[
      for (var i = 0; i <= 50; i++)
        Offset(100 - 100 * math.cos(i / 50 * math.pi / 2),
            100 * math.sin(i / 50 * math.pi / 2)),
    ];
    final out = rdp(arc, 1.0);
    // ignore: avoid_print
    print('ARC: ${arc.length}pt len=${pathLen(arc).toStringAsFixed(0)} -> '
        'rdp ${out.length}pt len=${pathLen(out).toStringAsFixed(0)}');
    expect(out.length, greaterThan(3));
  });

  test('resample 保留长度', () {
    final arc = <Offset>[
      for (var i = 0; i <= 50; i++)
        Offset(100 - 100 * math.cos(i / 50 * math.pi / 2),
            100 * math.sin(i / 50 * math.pi / 2)),
    ];
    final simplified = rdp(arc, 1.0);
    final res = catmullRomResample(simplified, 7.0);
    expect(res.length, greaterThan(10)); // 弯曲弧线重采样不得塌缩成 2 点
    expect(pathLen(res), greaterThan(pathLen(simplified) * 0.85));
  });

  test('锯齿路径（骨架楼梯）', () {
    final zig = <Offset>[
      for (var i = 0; i <= 100; i++) Offset(i.toDouble(), (i % 2).toDouble()),
    ];
    final s = rdp(zig, 1.0);
    final r = catmullRomResample(s, 7.0);
    // ignore: avoid_print
    print('ZIG: ${zig.length}pt len=${pathLen(zig).toStringAsFixed(0)} -> '
        'rdp ${s.length}pt len=${pathLen(s).toStringAsFixed(0)} -> '
        'res ${r.length}pt len=${pathLen(r).toStringAsFixed(0)}');
  });
}
