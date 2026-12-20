import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../ai/visual_lesson_transport.dart';
import '../chalk_theme.dart';
import 'lesson_board.dart';

/// 把已校验的步骤编译成有界的粉笔笔画与标签；暂停/回看不需要重走网络。
class LessonDrawing {
  LessonDrawing(this.step) : _marks = step.marks.map(_resolve).toList();

  final LessonStep step;
  final List<void Function(Canvas, double)> _marks;

  static void Function(Canvas, double) _resolve(LessonMark mark) {
    final color = switch (mark.color) {
      'yellow' => ChalkColors.yellow,
      'blue' => ChalkColors.cyan,
      _ => ChalkColors.cream,
    };
    if (mark.kind == 'label') {
      return (canvas, progress) {
        if (progress <= 0) return;
        final center = mark.points.single;
        final text = TextPainter(
          text: TextSpan(
              text: mark.text, style: TextStyle(fontSize: 15, color: color)),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: 210);
        final x = (center.dx - text.width / 2)
            .clamp(8.0, LessonBoard.width - text.width - 8)
            .toDouble();
        final at = Offset(x, center.dy - text.height / 2);
        canvas.save();
        canvas.clipRect(
            Rect.fromLTWH(at.dx, at.dy, text.width * progress, text.height));
        text.paint(canvas, at);
        canvas.restore();
        text.dispose();
      };
    }
    final line = LessonChalkLine(_vertices(mark), color);
    if (mark.kind != 'arrow') return line.paint;

    final end = mark.points.last;
    final direction = end - mark.points.first;
    final arm = math.min(10, direction.distance * 0.4).toDouble();
    final base = end - direction / direction.distance * arm;
    final wing =
        Offset(-direction.dy, direction.dx) / direction.distance * (arm * 0.48);
    final head = LessonChalkLine([base + wing, end, base - wing], color);
    return (canvas, progress) {
      line.paint(canvas, _unit(progress / 0.8));
      head.paint(canvas, _unit((progress - 0.8) / 0.2));
    };
  }

  static List<Offset> _vertices(LessonMark mark) {
    final points = mark.points;
    if (mark.kind != 'ellipse' && mark.kind != 'curve') return points;
    final path = Path();
    if (mark.kind == 'ellipse') {
      path.addOval(Rect.fromPoints(points.first, points.last));
    } else {
      path.moveTo(points.first.dx, points.first.dy);
      for (var i = 1; i + 2 < points.length; i += 3) {
        path.cubicTo(points[i].dx, points[i].dy, points[i + 1].dx,
            points[i + 1].dy, points[i + 2].dx, points[i + 2].dy);
      }
    }
    final metric = path.computeMetrics().firstOrNull;
    if (metric == null || metric.length < 1) return [points.first];
    final count = (metric.length / 4).ceil().clamp(2, 200);
    return [
      for (var i = 0; i <= count; i++)
        metric.getTangentForOffset(metric.length * i / count)!.position,
    ];
  }

  void paint(Canvas canvas, double progress) {
    for (var i = 0; i < _marks.length; i++) {
      _marks[i](canvas, _unit(progress * _marks.length - i));
    }
  }
}

double _unit(double value) => value.clamp(0.0, 1.0).toDouble();

class StreamLessonPainter extends CustomPainter {
  StreamLessonPainter(this.drawings, this.progress) : super(repaint: progress);

  /// 仅传入走到当前步骤为止的快照，不让缓冲区里未播放的步骤提前上板。
  final List<LessonDrawing> drawings;
  final Animation<double> progress;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / LessonBoard.width);
    for (var i = 0; i < drawings.length; i++) {
      drawings[i].paint(canvas, i == drawings.length - 1 ? progress.value : 1);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant StreamLessonPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.drawings.length != drawings.length ||
      (drawings.isNotEmpty && oldDelegate.drawings.last != drawings.last);
}
