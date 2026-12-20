import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../engine/stroke.dart';
import '../../engine/stroke_renderer.dart';
import '../board_painter.dart' show BackgroundPainter;

class LessonBoard extends StatelessWidget {
  const LessonBoard({super.key, required this.painter});

  static const width = 360.0;
  static const height = 260.0;
  final CustomPainter painter;

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: width / height,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Stack(
            fit: StackFit.expand,
            children: [
              const RepaintBoundary(
                  child: CustomPaint(painter: BackgroundPainter())),
              RepaintBoundary(child: CustomPaint(painter: painter)),
            ],
          ),
        ),
      );
}

/// 均匀采样，让一条边看得见笔头推进，复用正式黑板的粉笔渲染器。
class LessonChalkLine {
  LessonChalkLine(List<Offset> vertices, Color color, {double width = 2.8})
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
      Stroke(_stroke.style, _stroke.points.sublist(0, count), false,
          id: _stroke.id),
    );
  }
}
