import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';

/// 粉笔质感纹理：128x128 可平铺颗粒图 + ImageShader。
/// 每个颜色一份缓存，beginStroke（事件上下文）里预热，画布上零生成成本。
class ChalkTextures {
  static final Map<int, ui.Image> _speckles = {};
  static final Map<int, ui.ImageShader> _shaders = {};

  /// 颜色 shader 缓存上限：HSL 滑条每拖出一个唯一颜色就会生成一张
  /// 128×128 纹理 + ImageShader，不设上限会永久累积原生内存。
  static const int _maxColorCache = 32;

  /// 测试用：当前缓存的颜色 shader 数量。
  static int get debugCachedColorCount => _shaders.length;
  static ui.Image? _bgNoise;
  static final Map<int, ui.Image> _boardTiles = {};
  static final Map<int, ui.ImageShader> _boardShaders = {};
  static ui.Image? _tooth;
  static ui.ImageShader? _toothShader;

  /// 黑板表面纹理块边长（逻辑 px，可无缝平铺）。
  static const int boardTileSize = 256;
  static const double boardTileExtent = 256.0;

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

  /// 每个颜色只建一个 ImageShader（LRU 上限 [_maxColorCache]，超出淘汰最久未用的）。
  /// 活跃笔画每帧都会走 paintStroke，重复创建 shader 在真机/CanvasKit 上
  /// 都是白白的原生对象分配；颜色是有限预设，缓存不会膨胀。
  static ui.ImageShader shaderFor(ui.Color color) {
    final argb = color.toARGB32();
    final hit = _shaders.remove(argb);
    if (hit != null) {
      _shaders[argb] = hit; // 触碰 LRU：挪到队尾
      return hit;
    }
    final shader = ui.ImageShader(
      speckleFor(color),
      ui.TileMode.repeated,
      ui.TileMode.repeated,
      Float64List.fromList(
        [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1],
      ),
    );
    _shaders[argb] = shader;
    while (_shaders.length > _maxColorCache) {
      final oldest = _shaders.keys.first;
      final oldShader = _shaders.remove(oldest);
      final oldSpeckle = _speckles.remove(oldest);
      _disposeLater(() {
        oldShader?.dispose();
        oldSpeckle?.dispose();
      });
    }
    return shader;
  }

  /// 延后一帧释放：当前帧的 picture 可能仍引用旧 shader/纹理。
  static void _disposeLater(void Function() fn) {
    try {
      SchedulerBinding.instance.addPostFrameCallback((_) => fn());
    } catch (_) {
      fn();
    }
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

  /// 整块黑板表面：底色 + 大块磨砂云斑 + 粉笔灰擦痕 + 细尘颗粒，256×256 无缝平铺。
  ///
  /// 纹理只加「手感」不加噪点：最亮/最暗叠层都在 4%–10% 左右，
  /// 粉笔字与界面小字始终压在底纹之上。按底色 ARGB 缓存（四种传统板色各一份）。
  static ui.Image boardTexture(ui.Color base, {int seed = 0}) {
    final argb = base.toARGB32();
    final key = (argb ^ (seed * 0x1F123BB5)) & 0x7FFFFFFF;
    return _boardTiles.putIfAbsent(key, () {
      const s = boardTileSize;
      final rec = ui.PictureRecorder();
      final c = ui.Canvas(rec);
      final rect =
          ui.Rect.fromLTWH(0, 0, s.toDouble(), s.toDouble());
      c.drawRect(rect, ui.Paint()..color = base);
      final rand = math.Random(seed ^ argb);
      final light = ui.Color.lerp(base, const ui.Color(0xFFFFFFFF), 0.2)!;
      final dark = ui.Color.lerp(base, const ui.Color(0xFF000000), 0.4)!;
      final chalk = ui.Color.lerp(base, const ui.Color(0xFFFFF8E7), 0.55)!;

      void wrapped(double cx, double cy, double reach,
          void Function(double x, double y) draw) {
        for (final ox in const <double>[-256.0, 0.0, 256.0]) {
          for (final oy in const <double>[-256.0, 0.0, 256.0]) {
            final x = cx + ox;
            final y = cy + oy;
            if (x + reach < 0 ||
                x - reach > s ||
                y + reach < 0 ||
                y - reach > s) {
              continue;
            }
            draw(x, y);
          }
        }
      }

      void blob(double cx, double cy, double radius, ui.Color color,
          double alpha) {
        wrapped(cx, cy, radius, (x, y) {
          final center = ui.Offset(x, y);
          c.drawCircle(
            center,
            radius,
            ui.Paint()
              ..shader = ui.Gradient.radial(center, radius, [
                color.withValues(alpha: alpha),
                color.withValues(alpha: 0),
              ]),
          );
        });
      }

      // 1) 大块磨砂云斑：让底板有旧漆/石板的不均匀感，而不是一张纯色卡片。
      for (var i = 0; i < 10; i++) {
        blob(rand.nextDouble() * s, rand.nextDouble() * s,
            42 + rand.nextDouble() * 66, light, 0.045 + rand.nextDouble() * 0.05);
      }
      for (var i = 0; i < 10; i++) {
        blob(rand.nextDouble() * s, rand.nextDouble() * s,
            46 + rand.nextDouble() * 72, dark, 0.055 + rand.nextDouble() * 0.06);
      }

      // 2) 板擦抹过的粉笔灰痕：横向拉长的低对比云雾。
      for (var i = 0; i < 6; i++) {
        final cx = rand.nextDouble() * s;
        final cy = rand.nextDouble() * s;
        final radius = 36 + rand.nextDouble() * 44;
        final stretch = 1.7 + rand.nextDouble() * 0.9;
        final angle = (rand.nextDouble() - 0.5) * 0.9;
        final alpha = 0.042 + rand.nextDouble() * 0.038;
        wrapped(cx, cy, radius * stretch + 4, (x, y) {
          c.save();
          c.translate(x, y);
          c.rotate(angle);
          c.scale(stretch, 1.0);
          c.drawCircle(
            ui.Offset.zero,
            radius,
            ui.Paint()
              ..shader = ui.Gradient.radial(ui.Offset.zero, radius, [
                chalk.withValues(alpha: alpha),
                chalk.withValues(alpha: 0),
              ]),
          );
          c.restore();
        });
      }

      // 3) 细尘颗粒：明暗交替的微小石粒与粉笔灰，跨边缘补画保证平铺无缝。
      void dot(double x, double y, double r, ui.Paint paint) {
        for (final ox in const <double>[-256.0, 0.0, 256.0]) {
          for (final oy in const <double>[-256.0, 0.0, 256.0]) {
            final px = x + ox;
            final py = y + oy;
            if (px < -1 || px > s + 1 || py < -1 || py > s + 1) continue;
            c.drawCircle(ui.Offset(px, py), r, paint);
          }
        }
      }

      final speck = ui.Paint();
      for (var i = 0; i < 2900; i++) {
        final bright = rand.nextBool();
        final alpha = (bright ? 9 : 12) + rand.nextInt(8);
        speck.color = (bright ? light : dark).withValues(alpha: alpha / 255);
        dot(rand.nextDouble() * s, rand.nextDouble() * s,
            0.22 + rand.nextDouble() * 0.44, speck);
      }
      for (var i = 0; i < 170; i++) {
        speck.color = chalk.withValues(alpha: (18 + rand.nextInt(17)) / 255);
        dot(rand.nextDouble() * s, rand.nextDouble() * s,
            0.24 + rand.nextDouble() * 0.46, speck);
      }

      return rec.endRecording().toImageSync(s, s);
    });
  }

  /// 黑板纹理的无缝平铺 shader：TileMode.repeated 交给引擎在采样阶段连续
  /// 包装，避免把 256 块逐块 drawImageRect 时在缩放/半像素平移下露出的拼缝。
  /// 坐标按「纹理像素 = 绘制坐标」映射，调用方用 canvas 变换决定世界尺度。
  static ui.ImageShader boardShader(ui.Color base, {int seed = 0}) {
    final argb = base.toARGB32();
    final key = (argb ^ (seed * 0x1F123BB5)) & 0x7FFFFFFF;
    return _boardShaders.putIfAbsent(key, () {
      return ui.ImageShader(
        boardTexture(base, seed: seed),
        ui.TileMode.repeated,
        ui.TileMode.repeated,
        Float64List.fromList(
          [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1],
        ),
      );
    });
  }

  /// 石板孔隙贴图（粉笔感笔刷用）：白 + 变化的 alpha，128x128 无缝。
  ///
  /// 与 [speckleFor] 的区别：那张是「在实色上叠颗粒」，这张是
  /// 「用孔隙本身当填充」——配合 `ColorFilter.mode(color, srcIn)` 着色后，
  /// 笔画大部分区域接近实色，留出细碎空隙（干介质擦过粗糙石板的感觉）。
  /// 贴图与颜色无关（着色在画的时候做），所以全局只有一份。
  static ui.Image tooth() {
    final cached = _tooth;
    if (cached != null) return cached;
    const size = 128;
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    final rand = math.Random(20261211);

    // 底：半透明一层，让孔隙处是「淡」而不是「黑」。
    c.drawRect(
      ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
      ui.Paint()..color = const ui.Color(0x80FFFFFF),
    );

    // 环面包裹：越过边界的点在对侧再画一次，保证无缝平铺。
    void dot(double x, double y, double radius, int alpha) {
      final paint = ui.Paint()
        ..color = ui.Color.fromARGB(alpha, 255, 255, 255);
      for (final ox in const <double>[-128.0, 0.0, 128.0]) {
        for (final oy in const <double>[-128.0, 0.0, 128.0]) {
          final px = x + ox;
          final py = y + oy;
          if (px < -radius ||
              px > size + radius ||
              py < -radius ||
              py > size + radius) {
            continue;
          }
          c.drawCircle(ui.Offset(px, py), radius, paint);
        }
      }
    }

    void fiber(double x, double y, double angle, double len, double width,
        int alpha) {
      final dx = math.cos(angle) * len;
      final dy = math.sin(angle) * len;
      final paint = ui.Paint()
        ..color = ui.Color.fromARGB(alpha, 255, 255, 255)
        ..strokeWidth = width
        ..strokeCap = ui.StrokeCap.round;
      for (final ox in const <double>[-128.0, 0.0, 128.0]) {
        for (final oy in const <double>[-128.0, 0.0, 128.0]) {
          final px = x + ox;
          final py = y + oy;
          if (px < -8 || px > size + 8 || py < -8 || py > size + 8) continue;
          c.drawLine(ui.Offset(px, py), ui.Offset(px + dx, py + dy), paint);
        }
      }
    }

    // 1) 粗颗粒团：铺满大部分面积
    for (var i = 0; i < 900; i++) {
      dot(rand.nextDouble() * size, rand.nextDouble() * size,
          1.2 + rand.nextDouble() * 1.4, 200 + rand.nextInt(56));
    }
    // 2) 短纤维（石板表面的细微划痕）
    for (var i = 0; i < 1400; i++) {
      fiber(rand.nextDouble() * size, rand.nextDouble() * size,
          rand.nextDouble() * math.pi * 2, 2.0 + rand.nextDouble() * 4.5,
          0.8 + rand.nextDouble() * 0.7, 200 + rand.nextInt(56));
    }
    // 3) 齿峰：粉笔粉真正挂住的地方
    for (var i = 0; i < 2600; i++) {
      dot(rand.nextDouble() * size, rand.nextDouble() * size,
          0.6 + rand.nextDouble() * 0.7, 220 + rand.nextInt(36));
    }
    // 4) 细点
    for (var i = 0; i < 600; i++) {
      dot(rand.nextDouble() * size, rand.nextDouble() * size, 0.5, 255);
    }

    final img = rec.endRecording().toImageSync(size, size);
    _tooth = img;
    return img;
  }

  /// 孔隙贴图的世界坐标重复 shader（粉笔感笔刷每帧都用，全局一份）。
  static ui.ImageShader toothShader() {
    return _toothShader ??= ui.ImageShader(
      tooth(),
      ui.TileMode.repeated,
      ui.TileMode.repeated,
      Float64List.fromList(
        [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1],
      ),
    );
  }
}
