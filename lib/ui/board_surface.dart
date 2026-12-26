import 'dart:math' as math;
import 'dart:ui' as ui;

import '../engine/textures.dart';
import 'board_tone.dart';

/// 在屏幕坐标绘制整块黑板表面：底色 → 程序纹理平铺 → 暗角/上光。
void paintBoardSurface(ui.Canvas canvas, ui.Size size, BoardTone tone) {
  if (size.isEmpty) return;
  final rect = ui.Offset.zero & size;
  canvas.drawRect(rect, ui.Paint()..color = tone.base);
  // 用 repeated ImageShader 一次铺满：引擎在采样阶段处理平铺边界，
  // 不会在 256 块交界处出现半像素拼缝，也省掉逐块 drawImageRect。
  final shader = ChalkTextures.boardShader(tone.base, seed: tone.textureSeed);
  canvas.drawRect(rect, ui.Paint()..shader = shader);
  paintBoardVignette(canvas, size, tone);
}

/// 屏幕空间的暗角 + 左上柔光：让平面底板有被灯照着的空间感。
///
/// 无限画布平移时纹理跟着世界走，这层光晕留在屏幕上不漂移。
void paintBoardVignette(ui.Canvas canvas, ui.Size size, BoardTone tone) {
  if (size.isEmpty) return;
  final rect = ui.Offset.zero & size;
  final center = ui.Offset(size.width / 2, size.height * 0.46);
  final radius = math.max(size.width, size.height) * 0.72;
  canvas.drawRect(
    rect,
    ui.Paint()
      ..shader = ui.Gradient.radial(
        center,
        radius,
        [
          tone.edge.withValues(alpha: 0),
          tone.edge.withValues(alpha: 0.12),
          tone.edge.withValues(alpha: 0.42),
        ],
        const [0.35, 0.7, 1.0],
      ),
  );
  canvas.drawRect(
    rect,
    ui.Paint()
      ..shader = ui.Gradient.radial(
        ui.Offset(size.width * 0.18, size.height * 0.12),
        math.max(size.width, size.height) * 0.72,
        [
          tone.highlight.withValues(alpha: 0.06),
          tone.highlight.withValues(alpha: 0),
        ],
      ),
  );
}
