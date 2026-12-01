import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import '../document/board_document.dart';
import '../engine/stroke.dart';
import '../engine/stroke_renderer.dart';
import 'mark_gesture.dart';

/// 黑板离屏截图（AI 的"眼睛"）。
///
/// 不截屏幕（RepaintBoundary）而从文档离屏渲染：
/// - 与视口无关——无限画布没平移到的笔画也能看到
/// - 不含工具浮层等 UI
/// - **排除 AI 自己上一轮的笔画**（防自指回路）
///
/// 渲染复用 StrokeRenderer 纯函数（核心共享层，与真实绘制同一条代码路径）。
class CapturedBoard {
  final String base64Png;
  final ui.Rect worldRect; // 截图覆盖的世界矩形
  final int pxW;
  final int pxH;

  const CapturedBoard({
    required this.base64Png,
    required this.worldRect,
    required this.pxW,
    required this.pxH,
  });

  /// 图片像素坐标 → 世界坐标。
  ui.Offset toWorld(ui.Offset px) => ui.Offset(
        worldRect.left + px.dx * worldRect.width / pxW,
        worldRect.top + px.dy * worldRect.height / pxH,
      );

  /// 世界坐标 → 图片像素坐标。
  ui.Offset toPx(ui.Offset world) => ui.Offset(
        (world.dx - worldRect.left) * pxW / worldRect.width,
        (world.dy - worldRect.top) * pxH / worldRect.height,
      );
}

/// 离屏截图器：人类笔画 → PNG（base64）+ 坐标映射。
class BoardCapture {
  /// 多模态模型常用最优分辨率档（长边钳制）。
  static const int maxSide = 1568;

  static const ui.Color bg = ui.Color(0xFF26382F);

  /// 截取黑板内容（仅人类笔画）。返回 null = 板上没有可看的内容。
  ///
  /// [mark] 非空时以标记为中心截上下文（箭头额外沿指向预留"下文"空间）；
  /// 为空时截全部内容包围盒。
  static Future<CapturedBoard?> capture(
    BoardDocument doc, {
    MarkGesture? mark,
  }) async {
    final hasHuman = doc.strokes
        .any((s) => s.author == StrokeAuthor.human && !s.style.eraser);
    if (!hasHuman) return null;

    final region = _regionFor(doc, mark);
    if (region == null) return null;

    final longSide = math.max(region.width, region.height);
    final s = longSide > maxSide ? maxSide / longSide : 1.0;
    final w = math.max(1, (region.width * s).round());
    final h = math.max(1, (region.height * s).round());

    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    // 铺背景（同时规避 CanvasKit 空 picture 坑）
    c.drawRect(
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..color = bg,
    );
    c.clipRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()));
    c.scale(w / region.width, h / region.height);
    c.translate(-region.left, -region.top);
    for (final st in doc.strokesIn(region)) {
      if (st.style.eraser) continue;
      if (st.author == StrokeAuthor.ai) continue; // 防自指
      StrokeRenderer.paintStroke(c, st, complete: true);
    }
    final img = rec.endRecording().toImageSync(w, h);
    try {
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      return CapturedBoard(
        base64Png: base64Encode(data.buffer.asUint8List()),
        worldRect: region,
        pxW: w,
        pxH: h,
      );
    } finally {
      img.dispose();
    }
  }

  static ui.Rect? _regionFor(BoardDocument doc, MarkGesture? mark) {
    if (mark != null) {
      var r = mark.region.inflate(170); // 标记附近的内容上下文
      if (mark.kind == MarkKind.arrow && mark.direction != null) {
        // 箭头：沿指向预留"下文"空间（AI 要在那儿续写）
        final d = mark.direction!;
        r = r.expandToInclude(
            ui.Rect.fromCircle(center: mark.anchor + d * 190, radius: 180));
      }
      return r;
    }
    return doc.contentBounds?.inflate(32);
  }
}
