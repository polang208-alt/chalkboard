import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';

import 'package:chalkboard_mvp/ai/chalk_palette.dart';
import 'package:chalkboard_mvp/ai/stroke_library.dart' show AiStrokeSpec;
import 'package:chalkboard_mvp/trace/sketch_edges.dart';
import 'package:chalkboard_mvp/trace/sketch_pipeline.dart';

import 'sketch_scene.dart';

/// 效果对比工具（默认跳过）：同一张图过一遍线稿管线，输出三联图
/// 「原图 | 线条 | 素描」——画的是 app 里真实落笔的那份笔画（白粉笔落在黑板底色上）。
///
/// ```
/// SKETCH_COMPARE=1 flutter test test/sketch_compare_tool_test.dart
/// SKETCH_COMPARE=1 SKETCH_COMPARE_IN=photo.jpg SKETCH_COMPARE_OUT=out.png flutter test test/sketch_compare_tool_test.dart
/// ```
///
/// 不给 `SKETCH_COMPARE_IN` 就用合成的风景（`test/sketch_scene.dart`，没有版权顾虑）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;
  test('线稿 / 素描效果对比图', () async {
    final outPath = env['SKETCH_COMPARE_OUT'] ?? 'docs/sketch_styles.png';
    final inPath = env['SKETCH_COMPARE_IN'];
    final (rgba, w, h) = (inPath != null && inPath.isNotEmpty)
        ? await _decodePhoto(File(inPath).readAsBytesSync())
        : sketchScene();

    List<AiStrokeSpec> run(SketchStyle style) => sketchStrokes(rgba, w, h,
        style: style,
        anchor: ui.Offset(w / 2, h / 2),
        maxW: w.toDouble(),
        maxH: h.toDouble());
    final line = run(SketchStyle.line);
    final tone = run(SketchStyle.tone);

    // 三联：左原图，中线条，右素描。面板间距 12。
    const gap = 12.0;
    final totalW = (w * 3 + gap * 4).round();
    final totalH = (h + gap * 2).round();
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(ChalkPalette.board, ui.BlendMode.src);
    canvas.drawImage(await _imageFromPixels(rgba, w, h), const ui.Offset(gap, gap),
        ui.Paint());
    _drawStrokes(canvas, line, ui.Offset(gap * 2 + w, gap));
    _drawStrokes(canvas, tone, ui.Offset(gap * 3 + w * 2, gap));
    final picture = recorder.endRecording();
    final image = await picture.toImage(totalW, totalH);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    picture.dispose();
    image.dispose();

    final file = File(outPath);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
    debugPrint('[sketch-compare] $outPath（${w}x$h）：'
        '线条 ${line.length} 笔 / 素描 ${tone.length} 笔');
  },
      skip: env.containsKey('SKETCH_COMPARE')
          ? false
          : '设置 SKETCH_COMPARE=1 才运行（会写文件）');
}

/// 按世界坐标 1:1 画笔画（与画布渲染同一口径：圆头、圆角、线宽 = size）。
void _drawStrokes(ui.Canvas canvas, List<AiStrokeSpec> strokes, ui.Offset origin) {
  for (final s in strokes) {
    if (s.points.isEmpty) continue;
    final paint = ui.Paint()
      ..color = s.color
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = s.size
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round
      ..isAntiAlias = true;
    final path = ui.Path()
      ..moveTo(s.points.first.dx + origin.dx, s.points.first.dy + origin.dy);
    for (final p in s.points.skip(1)) {
      path.lineTo(p.dx + origin.dx, p.dy + origin.dy);
    }
    canvas.drawPath(path, paint);
  }
}

/// 解码任意图片（png / jpg），缩到长边不超过 640：返回 (rgba, w, h)。
Future<(Uint8List, int, int)> _decodePhoto(Uint8List bytes) async {
  final src = await _decode(bytes);
  final scale = math.min(1.0, 640 / math.max(src.width, src.height));
  final w = math.max(1, (src.width * scale).round());
  final h = math.max(1, (src.height * scale).round());
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawImageRect(
    src,
    ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  src.dispose();
  image.dispose();
  return (data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), w, h);
}

Future<ui.Image> _decode(Uint8List bytes) {
  final c = Completer<ui.Image>();
  ui.decodeImageFromList(bytes, c.complete);
  return c.future;
}

Future<ui.Image> _imageFromPixels(Uint8List rgba, int w, int h) {
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(rgba, w, h, ui.PixelFormat.rgba8888, c.complete);
  return c.future;
}
