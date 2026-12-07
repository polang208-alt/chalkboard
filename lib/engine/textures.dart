import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// 粉笔质感纹理：128x128 可平铺颗粒图 + ImageShader。
/// 每个颜色一份缓存，beginStroke（事件上下文）里预热，画布上零生成成本。
class ChalkTextures {
  static final Map<int, ui.Image> _speckles = {};
  static final Map<int, ui.ImageShader> _shaders = {};
  static ui.Image? _bgNoise;

  static ui.Image speckleFor(ui.Color color) {
    final argb = color.toARGB32();
    return _speckles.putIfAbsent(argb, () {
      final r0 = (argb >> 16) & 0xFF;
      final g0 = (argb >> 8) & 0xFF;
      final b0 = argb & 0xFF;
      final rec = ui.PictureRecorder();
      final c = ui.Canvas(rec);
      final rand = math.Random(argb);
      final paint = ui.Paint();
      for (var i = 0; i < 780; i++) {
        final x = rand.nextDouble() * 128;
        final y = rand.nextDouble() * 128;
        final radius = 0.3 + rand.nextDouble() * 0.9;
        final a = 40 + rand.nextInt(60);
        paint.color = ui.Color.fromARGB(a, r0, g0, b0);
        c.drawCircle(ui.Offset(x, y), radius, paint);
      }
      return rec.endRecording().toImageSync(128, 128);
    });
  }

  /// 每个颜色只建一个 ImageShader。
  /// 活跃笔画每帧都会走 paintStroke，重复创建 shader 在真机/CanvasKit 上
  /// 都是白白的原生对象分配；颜色是有限预设，缓存不会膨胀。
  static ui.ImageShader shaderFor(ui.Color color) {
    return _shaders.putIfAbsent(
      color.toARGB32(),
      () => ui.ImageShader(
        speckleFor(color),
        ui.TileMode.repeated,
        ui.TileMode.repeated,
        Float64List.fromList(
          [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1],
        ),
      ),
    );
  }

  /// 黑板底噪（磨砂石板感）：明暗微尘，只生成一次。
  /// 颗粒要「细、低对比」——高密度大半径噪点会变成电视雪花，
  /// 压过粉笔字和小字号界面。
  static ui.Image bgNoise() {
    if (_bgNoise != null) return _bgNoise!;
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    final rand = math.Random(42);
    for (var i = 0; i < 2200; i++) {
      final x = rand.nextDouble() * 128;
      final y = rand.nextDouble() * 128;
      final r = 0.2 + rand.nextDouble() * 0.4;
      final light = rand.nextBool();
      c.drawCircle(
        ui.Offset(x, y),
        r,
        ui.Paint()
          ..color =
              light ? const ui.Color(0x06FFFFFF) : const ui.Color(0x0C000000),
      );
    }
    _bgNoise = rec.endRecording().toImageSync(128, 128);
    return _bgNoise!;
  }
}
