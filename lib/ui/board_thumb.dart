import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../document/board_document.dart';
import '../engine/stroke_renderer.dart';
import 'board_tone.dart';

/// 项目列表缩略图：文档 → 小尺寸 PNG。
///
/// 与 [BoardCapture]（AI 的"眼睛"，仅人类笔画、1568 长边）的分工：
/// 缩略图反映板上**全部内容**（含 AI 笔画——誊写结果也该出现在列表里）。
/// 导出（分享/存相册）复用本渲染器，仅参数不同（见 BoardExport）。
class BoardThumb {
  BoardThumb._();

  static const int maxSide = 480;
  static const double pad = 24.0;

  /// 兼容旧调用：默认黑板色的常量；实际渲染默认跟随当前 [boardTone]。
  static const ui.Color bg = ui.Color(0xFF1B2620);

  /// 渲染文档内容包围盒 → PNG。空文档返回 null（列表用占位图）。
  static Future<Uint8List?> render(BoardDocument doc,
      {int maxSidePx = maxSide, double padPx = pad, ui.Color? bgPx}) async {
    final bg = bgPx ?? boardTone.value.base;
    final region = doc.contentBounds;
    if (region == null || region.isEmpty) return null;
    final r = region.inflate(padPx);
    final longSide = math.max(r.width, r.height);
    final s = longSide > maxSidePx ? maxSidePx / longSide : 1.0;
    final w = math.max(1, (r.width * s).round());
    final h = math.max(1, (r.height * s).round());

    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    // 铺背景（同时规避 CanvasKit 空 picture 坑，同 BoardCapture）
    c.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        ui.Paint()..color = bg);
    c.clipRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()));
    c.scale(w / r.width, h / r.height);
    c.translate(-r.left, -r.top);
    for (final st in doc.strokesIn(r)) {
      if (st.style.eraser) continue;
      StrokeRenderer.paintStroke(c, st, complete: true);
    }
    final img = rec.endRecording().toImageSync(w, h);
    try {
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } finally {
      img.dispose();
    }
  }
}
