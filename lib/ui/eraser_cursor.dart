import 'dart:math' as math;
import 'dart:ui' as ui;

/// 画板擦光标：一块按在黑板上的毡面板擦（粉色毡面 + 灰色背板 + 投影）。
///
/// [radius] 是擦除半径（与 `StrokeStyle.eraser().size / 2` 一致），
/// 分页与无限画布共用同一套外形，随缩放同步大小。
void paintEraserCursor(ui.Canvas canvas, ui.Offset center, double radius) {
  if (radius <= 0) return;
  final w = radius * 1.9;
  final h = w * 0.64;
  final corner = h * 0.18;
  final rect = ui.Rect.fromCenter(
    center: ui.Offset.zero,
    width: w,
    height: h,
  );
  final rr = ui.RRect.fromRectAndRadius(rect, ui.Radius.circular(corner));

  canvas.save();
  canvas.translate(center.dx, center.dy);
  canvas.rotate(-0.24);

  // 落在黑板上的柔和投影：让板擦有「压在板上」的实体感。
  canvas.drawRRect(
    rr.shift(ui.Offset(w * 0.025, h * 0.2)),
    ui.Paint()
      ..color = const ui.Color(0x990B120E)
      ..maskFilter = ui.MaskFilter.blur(
        ui.BlurStyle.normal,
        math.max(1.8, radius * 0.22),
      ),
  );

  // 板擦厚度：背板下层（比正面略深，稍向下错开）。
  canvas.drawRRect(
    rr.shift(ui.Offset(0, h * 0.075)),
    ui.Paint()..color = const ui.Color(0xFF4C4438),
  );

  canvas.save();
  canvas.clipRRect(rr);

  // 灰色背板（与粉笔盒里的 EraserGlyph 同一配色）。
  canvas.drawRect(
    rect,
    ui.Paint()
      ..shader = ui.Gradient.linear(
        ui.Offset(0, -h / 2),
        ui.Offset(0, h / 2),
        const [ui.Color(0xFF978D7D), ui.Color(0xFF6E6659)],
      ),
  );

  // 粉色毡面：占正面约 3/4，顶亮底暗带一点绒面层次。
  final seamY = rect.top + h * 0.76;
  final feltRect = ui.Rect.fromLTRB(rect.left, rect.top, rect.right, seamY);
  canvas.drawRect(
    feltRect,
    ui.Paint()
      ..shader = ui.Gradient.linear(
        ui.Offset(0, rect.top),
        ui.Offset(0, seamY),
        const [
          ui.Color(0xFFD2B7BC),
          ui.Color(0xFFC1A3A9),
          ui.Color(0xFFAE8D95),
        ],
        const [0.0, 0.55, 1.0],
      ),
  );

  // 毡面竖向纹路：浅深相间，避免变成一块平涂的粉色。
  final step = math.max(2.4, w * 0.062);
  final darkStripe = ui.Paint()
    ..color = const ui.Color(0x2468484F)
    ..strokeWidth = math.max(0.8, w * 0.017)
    ..strokeCap = ui.StrokeCap.round;
  final lightStripe = ui.Paint()
    ..color = const ui.Color(0x2AFFF4ED)
    ..strokeWidth = darkStripe.strokeWidth
    ..strokeCap = ui.StrokeCap.round;
  var i = 0;
  for (var x = rect.left + step * 0.5; x < rect.right; x += step) {
    canvas.drawLine(
      ui.Offset(x, rect.top + h * 0.07),
      ui.Offset(x, seamY - h * 0.05),
      i.isEven ? darkStripe : lightStripe,
    );
    i++;
  }

  // 顶部高光。
  canvas.drawRRect(
    ui.RRect.fromRectAndRadius(
      ui.Rect.fromLTWH(
        rect.left + w * 0.08,
        rect.top + h * 0.08,
        w * 0.84,
        h * 0.1,
      ),
      ui.Radius.circular(h * 0.05),
    ),
    ui.Paint()..color = const ui.Color(0x38FFFFFF),
  );

  // 毡面与背板的接缝。
  canvas.drawRect(
    ui.Rect.fromLTWH(rect.left, seamY - h * 0.025, w, h * 0.05),
    ui.Paint()..color = const ui.Color(0xAA5C4B38),
  );

  // 背板底部压深，做出厚度。
  canvas.drawRect(
    ui.Rect.fromLTWH(rect.left, rect.bottom - h * 0.1, w, h * 0.1),
    ui.Paint()..color = const ui.Color(0x3D50473B),
  );
  canvas.restore();

  // 外沿细亮边：深色黑板上也能看清轮廓。
  canvas.drawRRect(
    rr,
    ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = math.max(0.9, w * 0.018)
      ..color = const ui.Color(0x66F6F1E4),
  );
  canvas.restore();
}
