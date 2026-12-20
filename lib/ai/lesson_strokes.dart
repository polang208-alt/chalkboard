import 'dart:math' as math;
import 'dart:ui' as ui;

import '../trace/hanzi_strokes.dart';
import '../trace/text_strokes.dart' show TextStrokes;
import 'stroke_library.dart' show AiStrokeSpec;
import 'visual_lesson_transport.dart' show LessonMark, LessonStep;

/// 一步板书（已通过传输层校验）→ 当前板可写的笔画规格。
///
/// 模型只认一块 360×260 的空白板；这里把它等比映射到 [target]（世界坐标），
/// 让画图 / 图解和「当前板」的 AI 落笔走同一条写入管线——画板是唯一落笔面。
class LessonStrokes {
  LessonStrokes._();

  /// 模型使用的单板尺寸（与 prompt 里的 360×260 一致）。
  static const double boardWidth = 360;
  static const double boardHeight = 260;

  static Future<LessonStrokeResult> toSpecs(
    LessonStep step, {
    required ui.Rect target,
    required ui.Color Function(String name) colorOf,
  }) async {
    final scale =
        math.min(target.width / boardWidth, target.height / boardHeight);
    final size = (3.2 * scale).clamp(2.0, 5.0).toDouble();
    final strokes = <AiStrokeSpec>[];
    final warnings = <String>[];
    var hanziLoaded = false;
    for (final mark in step.marks) {
      final color = colorOf(mark.color);
      if (mark.kind == 'label') {
        final text = mark.text ?? '';
        hanziLoaded = hanziLoaded || await HanziStrokes.ensureLoaded();
        // 字号有下限：板书缩得很小时也不写看不清的小字。
        final em = (20 * scale).clamp(18.0, 64.0);
        final rect = ui.Rect.fromCenter(
          center: _map(mark.points.single, target),
          width: em * math.max(1, text.runes.length) * 1.2,
          height: em,
        );
        // 笔触跟着字号走：先量一次字号，再按「字号 × 0.09」定笔触。
        // 固定笔触配小字会糊成一团（粗笔画比字还宽）。
        var written = TextStrokes.write(
          text: text,
          rect: rect,
          color: color,
          strokeSize: 1.0,
          hanziLoaded: hanziLoaded,
        );
        if (written.strokes.isEmpty) {
          warnings.add('标签「$text」没有可用的字形，已跳过');
        } else {
          final fitted =
              (written.fontSize * 0.09).clamp(1.0, 4.0).toDouble();
          if ((fitted - 1.0).abs() > 0.05) {
            written = TextStrokes.write(
              text: text,
              rect: rect,
              color: color,
              strokeSize: fitted,
              hanziLoaded: hanziLoaded,
            );
          }
          strokes.addAll(written.strokes);
        }
        continue;
      }
      final vertices = _vertices(mark, target, scale);
      if (vertices.length < 2) {
        warnings.add('一个图元没有可画出的长度，已跳过');
        continue;
      }
      if (mark.kind == 'arrow') {
        strokes.add(_spec(vertices, color, size));
        strokes.add(_spec(_arrowHead(vertices.first, vertices.last, scale),
            color, size));
        continue;
      }
      strokes.add(_spec(vertices, color, size));
    }
    return LessonStrokeResult(strokes, warnings);
  }

  static ui.Offset _map(ui.Offset p, ui.Rect target) => ui.Offset(
        target.left + p.dx / boardWidth * target.width,
        target.top + p.dy / boardHeight * target.height,
      );

  static AiStrokeSpec _spec(List<ui.Offset> points, ui.Color color, double size) =>
      AiStrokeSpec(color: color, size: size, points: points);

  /// 折线 / 箭头 / 椭圆 / 三次贝塞尔 → 世界坐标折线（按间距补点，笔头推进看得见）。
  static List<ui.Offset> _vertices(LessonMark mark, ui.Rect target, double scale) {
    final mapped = [for (final p in mark.points) _map(p, target)];
    switch (mark.kind) {
      case 'ellipse':
        final rect = ui.Rect.fromPoints(mapped.first, mapped.last);
        const count = 48;
        return [
          for (var i = 0; i <= count; i++)
            ui.Offset(
              rect.center.dx + rect.width / 2 * math.cos(2 * math.pi * i / count),
              rect.center.dy + rect.height / 2 * math.sin(2 * math.pi * i / count),
            ),
        ];
      case 'curve':
        final out = <ui.Offset>[];
        for (var i = 0; i + 3 < mapped.length; i += 3) {
          out.addAll(_cubic(mapped[i], mapped[i + 1], mapped[i + 2], mapped[i + 3]));
        }
        return out;
      default:
        return _resample(mapped, 6.0 * scale);
    }
  }

  static List<ui.Offset> _cubic(
      ui.Offset p0, ui.Offset p1, ui.Offset p2, ui.Offset p3) {
    const steps = 24;
    return [
      for (var i = 0; i <= steps; i++)
        _bezier(p0, p1, p2, p3, i / steps),
    ];
  }

  static ui.Offset _bezier(
      ui.Offset p0, ui.Offset p1, ui.Offset p2, ui.Offset p3, double t) {
    final u = 1 - t;
    return p0 * (u * u * u) +
        p1 * (3 * u * u * t) +
        p2 * (3 * u * t * t) +
        p3 * (t * t * t);
  }

  static List<ui.Offset> _resample(List<ui.Offset> points, double step) {
    if (points.length < 2) return points;
    final gap = step < 2 ? 2.0 : step;
    final out = <ui.Offset>[points.first];
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1];
      final b = points[i];
      final n = math.max(1, ((b - a).distance / gap).ceil());
      for (var k = 1; k <= n; k++) {
        out.add(ui.Offset.lerp(a, b, k / n)!);
      }
    }
    return out;
  }

  /// 箭头头部：两翼夹角固定，长度随箭头缩短（太短的箭头不画头）。
  static List<ui.Offset> _arrowHead(ui.Offset from, ui.Offset to, double scale) {
    final dir = to - from;
    final len = dir.distance;
    if (len < 1) return const [];
    final unit = dir / len;
    final arm = math.min(14.0 * scale, len * 0.35);
    final base = to - unit * arm;
    final wing = ui.Offset(-unit.dy, unit.dx) * arm * 0.6;
    return [base + wing, to, base - wing];
  }
}

class LessonStrokeResult {
  const LessonStrokeResult(this.strokes, this.warnings);

  final List<AiStrokeSpec> strokes;
  final List<String> warnings;

  bool get isEmpty => strokes.isEmpty;
}
