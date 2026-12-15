import 'dart:convert';
import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;

import '../document/board_document.dart';
import '../engine/stroke_renderer.dart';

/// 黑板离屏截图（AI 的"眼睛"）。
///
/// 不截屏幕（RepaintBoundary）而从文档离屏渲染：
/// - 与视口无关——无限画布没平移到的笔画也能看到
/// - 不含工具浮层等 UI
/// - **包含 AI 自己上一轮的笔画**：让它能在自己画的基础上继续补充、美化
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

  /// 解码回原始 RGBA（本地 OCR 用；PNG 只是传输格式）。
  /// 渲染时背景不透明，rawRgba 的预乘 alpha 不影响识别。
  Future<Uint8List?> rawRgba() async {
    try {
      final bytes = base64Decode(base64Png);
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final desc = await ui.ImageDescriptor.encoded(buffer);
      final codec = await desc.instantiateCodec();
      final frame = await codec.getNextFrame();
      try {
        final bd =
            await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
        return bd?.buffer.asUint8List();
      } finally {
        frame.image.dispose();
        codec.dispose();
        desc.dispose();
        buffer.dispose();
      }
    } catch (_) {
      return null;
    }
  }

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

  /// 截取指定区域（世界坐标）——意图「局部放大重读」用。
  /// 与 [capture] 同样的约定：含 AI 自己上一轮的笔迹、排除橡皮、长边钳制。
  /// 区域过小则按最小 64px 放大，保证模型看得清。
  static Future<CapturedBoard?> captureRegion(
      BoardDocument doc, ui.Rect region) async {
    var r = region;
    if (r.width < 64 || r.height < 64) {
      r = ui.Rect.fromCenter(
        center: r.center,
        width: math.max(64.0, r.width),
        height: math.max(64.0, r.height),
      );
    }
    final longSide = math.max(r.width, r.height);
    // 局部图要尽量大：短边也保底 320px，否则放大没有意义。
    final s = longSide > maxSide
        ? maxSide / longSide
        : math.max(1.0, 320.0 / math.min(r.width, r.height));
    final w = math.max(1, (r.width * s).round());
    final h = math.max(1, (r.height * s).round());

    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    c.drawRect(
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..color = bg,
    );
    c.clipRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()));
    c.scale(w / r.width, h / r.height);
    c.translate(-r.left, -r.top);
    for (final st in doc.strokesIn(r)) {
      if (st.style.eraser) continue;
      StrokeRenderer.paintStroke(c, st, complete: true);
    }
    final pic = rec.endRecording();
    final ui.Image img;
    try {
      img = pic.toImageSync(w, h);
    } finally {
      pic.dispose();
    }
    try {
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      return CapturedBoard(
        base64Png: base64Encode(data.buffer.asUint8List()),
        worldRect: r,
        pxW: w,
        pxH: h,
      );
    } finally {
      img.dispose();
    }
  }

  /// 截取整块黑板内容（用户笔迹 + AI 自己上一轮的笔迹）。
  /// 返回 null = 板上没有可看的内容。
  static Future<CapturedBoard?> capture(BoardDocument doc) async {
    final hasInk = doc.strokes.any((s) => !s.style.eraser);
    if (!hasInk) return null;

    final region = doc.contentBounds?.inflate(32);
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
      StrokeRenderer.paintStroke(c, st, complete: true);
    }
    final pic = rec.endRecording();
    final ui.Image img;
    try {
      img = pic.toImageSync(w, h);
    } finally {
      pic.dispose();
    }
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
}
