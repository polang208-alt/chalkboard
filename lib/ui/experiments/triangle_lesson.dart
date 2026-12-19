import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../engine/stroke.dart';
import '../../engine/stroke_renderer.dart';
import '../board_painter.dart' show BackgroundPainter;
import '../chalk_theme.dart';

/// 一组固定的讲解步骤。先验证画与讲解的节奏，不调用模型，也不写入项目。
abstract final class TriangleLesson {
  static const steps = [
    (
      title: '先找到底和高',
      caption: '把下面这条边当作底。从顶点向底边画一条垂线，这条垂线的长度就是高。',
      drawMs: 1250,
      holdMs: 2050,
    ),
    (
      title: '用两块拼成一块',
      caption: '复制一个同样的三角形，绕右侧边的中点转半圈。两块拼成一个平行四边形，底和高都没变。',
      drawMs: 1350,
      holdMs: 2250,
    ),
    (
      title: '一块就是一半',
      caption: '平行四边形的面积是「底 × 高」。两个三角形一样大，所以一个三角形的面积就是「底 × 高 ÷ 2」。',
      drawMs: 800,
      holdMs: 0,
    ),
  ];

  static final _totalMs = steps.fold(0, (sum, s) => sum + s.drawMs + s.holdMs);
  static final duration = Duration(milliseconds: _totalMs);

  /// [position] 是整场播放位置；[drawing] 是当前一步的落笔进度。
  /// 留给阅读的时间不算落笔时间，因此暂停或跳转不会切断画与文字的对应关系。
  static ({int step, double drawing}) frame(double position) {
    var remaining = (position * _totalMs).round();
    for (var i = 0; i < steps.length - 1; i++) {
      final s = steps[i];
      final length = s.drawMs + s.holdMs;
      if (remaining < length) {
        return (step: i, drawing: _unit(remaining / s.drawMs));
      }
      remaining -= length;
    }
    return (
      step: steps.length - 1,
      drawing: _unit(remaining / steps.last.drawMs),
    );
  }

  /// 跳转显示这一步已经画完的画面，而不是跳到一张空板。
  static double drawnAt(int step) {
    final elapsed = steps.take(step).fold(0, (n, s) => n + s.drawMs + s.holdMs);
    return (elapsed + steps[step].drawMs) / _totalMs;
  }
}

double _unit(double v) => v.clamp(0.0, 1.0).toDouble();

class TriangleLessonBoard extends StatelessWidget {
  const TriangleLessonBoard({super.key, required this.playback});

  final Animation<double> playback;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: _TrianglePainter.width / _TrianglePainter.height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const RepaintBoundary(
              child: CustomPaint(painter: BackgroundPainter()),
            ),
            RepaintBoundary(
              child: CustomPaint(painter: _TrianglePainter(playback)),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrianglePainter extends CustomPainter {
  _TrianglePainter(this.playback) : super(repaint: playback);

  final Animation<double> playback;

  static const width = 360.0;
  static const height = 260.0;
  static const a = Offset(64, 192);
  static const b = Offset(230, 192);
  static const c = Offset(120, 64);
  static final foot = Offset(c.dx, a.dy);
  static final hinge = Offset.lerp(b, c, 0.5)!;

  static final _triangle = _ChalkLine([a, b, c, a], ChalkColors.cream);
  static final _copy = _ChalkLine([a, b, c, a], ChalkColors.cyan);
  static final _base = _ChalkLine([a, b], ChalkColors.yellow);
  static final _heightDashes = [
    for (var i = 0; i < 8; i++)
      _ChalkLine(
        [c + Offset(0, i * 16.0), c + Offset(0, i * 16.0 + 10)],
        ChalkColors.yellow,
        width: 1.9,
      ),
  ];
  static final _rightAngle = _ChalkLine(
    [
      foot - const Offset(0, 12),
      foot + const Offset(12, -12),
      foot + const Offset(12, 0),
    ],
    ChalkColors.yellow,
    width: 1.9,
  );

  @override
  void paint(Canvas canvas, Size size) {
    final f = TriangleLesson.frame(playback.value);
    final scale = size.width / width;
    canvas.save();
    canvas.scale(scale);

    final initial = f.step == 0 ? f.drawing : 1.0;
    _triangle.paint(canvas, _unit(initial / 0.60));

    if (f.step >= 1) {
      final turn = f.step == 1 ? f.drawing : 1.0;
      canvas.save();
      canvas.translate(hinge.dx, hinge.dy);
      canvas.rotate(math.pi * Curves.easeInOut.transform(turn));
      canvas.translate(-hinge.dx, -hinge.dy);
      canvas.drawPath(
        Path()..addPolygon([a, b, c], true),
        Paint()..color = ChalkColors.cyan.withValues(alpha: 0.12),
      );
      _copy.paint(canvas, 1);
      canvas.restore();
      if (turn >= 1) {
        _label(canvas, '①', const Offset(144, 156), ChalkColors.cream);
        _label(canvas, '②', const Offset(205, 101), ChalkColors.cyan);
      }
    }

    final marks = _unit((initial - 0.60) / 0.40);
    _base.paint(canvas, marks);
    for (var i = 0; i < _heightDashes.length; i++) {
      _heightDashes[i].paint(canvas, _unit(marks * _heightDashes.length - i));
    }
    if (marks >= 1) {
      _rightAngle.paint(canvas, 1);
      _label(canvas, '高', const Offset(103, 142), ChalkColors.yellow);
      _label(canvas, '底', const Offset(147, 209), ChalkColors.yellow);
    }

    if (f.step == 2 && f.drawing > 0) {
      // 公式沿着板面出现，而不把等待逐个汉字落笔变成额外阅读负担。
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(88, 226, 184 * f.drawing, 30));
      _label(
        canvas,
        '底 × 高 ÷ 2',
        const Offset(180, 241),
        ChalkColors.cream,
        fontSize: 21,
      );
      canvas.restore();
    }
    canvas.restore();
  }

  static void _label(
    Canvas canvas,
    String text,
    Offset center,
    Color color, {
    double fontSize = 17,
  }) {
    final p = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: color, fontSize: fontSize),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    p.paint(canvas, center - Offset(p.width / 2, p.height / 2));
    p.dispose();
  }

  @override
  bool shouldRepaint(covariant _TrianglePainter oldDelegate) =>
      oldDelegate.playback != playback;
}

/// 均匀采样，让一条边看得见笔头推进，复用正式黑板的粉笔渲染器。
class _ChalkLine {
  _ChalkLine(List<Offset> vertices, Color color, {double width = 2.8})
      : _stroke = Stroke(
          StrokeStyle(color: color, size: width, streamline: 0),
          [
            StrokePoint(vertices.first, 0.5),
            for (var i = 1; i < vertices.length; i++)
              ..._sample(vertices[i - 1], vertices[i]),
          ],
          false,
          id: 'lesson-line',
        );

  static Iterable<StrokePoint> _sample(Offset start, Offset end) sync* {
    final n = math.max(1, ((end - start).distance / 3).ceil());
    for (var i = 1; i <= n; i++) {
      yield StrokePoint(Offset.lerp(start, end, i / n)!, 0.5);
    }
  }

  final Stroke _stroke;

  void paint(Canvas canvas, double progress) {
    if (progress <= 0) return;
    if (progress >= 1) {
      StrokeRenderer.paintStroke(canvas, _stroke, complete: true);
      return;
    }
    final count = 1 + ((_stroke.points.length - 1) * progress).floor();
    StrokeRenderer.paintStroke(
      canvas,
      Stroke(
        _stroke.style,
        _stroke.points.sublist(0, count),
        false,
        id: _stroke.id,
      ),
    );
  }
}
