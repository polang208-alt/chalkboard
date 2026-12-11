import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../engine/stroke.dart';
import '../../engine/stroke_renderer.dart';
import '../../trace/hanzi_strokes.dart';

/// 笔触粗细实时预览：用真实字幕中线（Make Me a Hanzi）渲染示例字，
/// 笔宽 = 字格 × 基准比例 × [scale]，与画布上的誊写笔感一致。
/// 颜色/几何/渲染器全部复用真实管线（StrokeRenderer），所见即所得。
class StrokePreview extends StatefulWidget {
  final double scale;

  /// 预览用的笔刷（设置页切换「AI 与描摹的笔刷」时实时跟着变）。
  final BrushKind brush;

  const StrokePreview({
    super.key,
    required this.scale,
    this.brush = BrushKind.chalk,
  });

  @override
  State<StrokePreview> createState() => _StrokePreviewState();
}

class _StrokePreviewState extends State<StrokePreview> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    HanziStrokes.ensureLoaded().then((ok) {
      if (mounted) setState(() => _ready = ok);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 116,
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF27382C), Color(0xFF18231C)],
        ),
        border: Border.all(color: const Color(0x1FFFFFFF)),
      ),
      child: _ready
          ? CustomPaint(
              painter: _PreviewPainter(widget.scale, widget.brush),
              child: const SizedBox.expand(),
            )
          : const Center(
              child: Text('预览加载中…',
                  style: TextStyle(color: Color(0x61FFFFFF), fontSize: 12)),
            ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  final double scale;
  final BrushKind brush;
  _PreviewPainter(this.scale, this.brush);

  @override
  void paint(Canvas canvas, Size size) {
    const chars = ['永', '诗', '曳'];
    const cell = 82.0;
    const gap = 22.0;
    // 基准笔宽：字格的 2.7%（与原机默认口径一致），随滑块缩放。
    final strokePx = cell * 0.027 * scale;
    const color = ui.Color(0xFFF6F1E4);

    final totalW = chars.length * cell + (chars.length - 1) * gap;
    var x0 = (size.width - totalW) / 2;
    final cy = size.height / 2;

    for (final ch in chars) {
      final medians = HanziStrokes.strokes(ch.runes.first);
      if (medians != null) {
        final gs = cell / 1024.0;
        for (final s in medians) {
          if (s.length < 2) continue;
          final pts = <ui.Offset>[
            for (final p in s)
              ui.Offset(x0 + p.dx * gs, cy - (p.dy - 390) * gs),
          ];
          StrokeRenderer.paintStroke(
            canvas,
            Stroke(
              StrokeStyle(
                  color: color,
                  size: strokePx,
                  streamline: 0.25,
                  brush: brush),
              [for (final p in pts) StrokePoint(p, 1.0)],
              false,
            ),
            complete: true,
          );
        }
      }
      x0 += cell + gap;
    }
  }

  @override
  bool shouldRepaint(_PreviewPainter old) =>
      old.scale != scale || old.brush != brush;
}
