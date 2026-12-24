import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';

import 'package:chalkboard_mvp/ai/chalk_palette.dart';
import 'package:chalkboard_mvp/ai/stroke_library.dart' show AiStrokeSpec;
import 'package:chalkboard_mvp/trace/hanzi_strokes.dart';
import 'package:chalkboard_mvp/trace/japanese_strokes.dart';
import 'package:chalkboard_mvp/trace/sketch_edges.dart';
import 'package:chalkboard_mvp/trace/sketch_pipeline.dart';

import 'sketch_scene.dart';

/// 效果对比工具（默认跳过）：同一张图过一遍线稿管线，输出三联图
/// 「原图 | 线条 | 素描」——画的是 app 里真实落笔的那份笔画（白粉笔落在黑板底色上）。
///
/// ```
/// SKETCH_COMPARE=1 flutter test test/sketch_compare_tool_test.dart
/// SKETCH_COMPARE=1 SKETCH_COMPARE_IN=photo.jpg SKETCH_COMPARE_OUT=out.png flutter test test/sketch_compare_tool_test.dart
/// SKETCH_COMPARE=1 SKETCH_COMPARE_IN=page.jpg SKETCH_COMPARE_TEXT=ocr.json SKETCH_COMPARE_OUT=out.png flutter test test/sketch_compare_tool_test.dart
/// SKETCH_COMPARE=1 SKETCH_COMPARE_MIXED=1 SKETCH_COMPARE_IN=page.jpg SKETCH_COMPARE_TEXT=ocr.json SKETCH_COMPARE_OUT=out.png flutter test test/sketch_compare_tool_test.dart
/// ```
///
/// 不给 `SKETCH_COMPARE_IN` 就用合成的风景（`test/sketch_scene.dart`，没有版权顾虑）。
/// 给了 `SKETCH_COMPARE_TEXT`（OCR 文字框）则输出「剔除文字框前后」的 2×3 对照：
/// 第一行 原图（叠文字框）| 线条·剔除前 | 线条·剔除后，第二行 原图 | 素描·剔除前 | 素描·剔除后。
/// 再加 `SKETCH_COMPARE_MIXED=1`（需 ocr.json 带文字）变成 2×4：第四列是「图文混排」——
/// 文字框原位重写成粉笔字（誊写字形），图片区仍走线条 / 素描。
/// 文字框文件支持 ppocrv6 CLI 的 ocr.json（width / height + results[].bbox / text），
/// 或简单列表 `[[x0, y0, x1, y1], ...]`（按输入图片的原始像素坐标，无文字不能混排）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;
  test('线稿 / 素描效果对比图', () async {
    final outPath = env['SKETCH_COMPARE_OUT'] ?? 'docs/sketch_styles.png';
    final inPath = env['SKETCH_COMPARE_IN'];
    final textPath = env['SKETCH_COMPARE_TEXT'];
    final Uint8List rgba;
    final int w, h, origW, origH;
    if (inPath != null && inPath.isNotEmpty) {
      (rgba, w, h, origW, origH) = await _decodePhoto(File(inPath).readAsBytesSync());
    } else {
      (rgba, w, h) = sketchScene();
      origW = w;
      origH = h;
    }
    final textLines = (textPath != null && textPath.isNotEmpty)
        ? _loadTextLines(File(textPath).readAsStringSync(), w, h, origW, origH)
        : const <(ui.Rect, String)>[];
    final boxes = [for (final l in textLines) l.$1];
    final mixed = boxes.isNotEmpty &&
        (env['SKETCH_COMPARE_MIXED'] ?? '').isNotEmpty;
    var hanziOk = false;
    var japaneseOk = false;
    if (mixed) {
      hanziOk = await HanziStrokes.ensureLoaded();
      final needJapanese = textLines
          .any((l) => l.$2.runes.any(JapaneseStrokes.isKana));
      japaneseOk = needJapanese && await JapaneseStrokes.ensureKanjiLoaded();
    }

    List<AiStrokeSpec> run(SketchStyle style,
        {List<ui.Rect> tb = const [], bool mix = false}) {
      final base = sketchStrokes(rgba, w, h,
          style: style,
          anchor: ui.Offset(w / 2, h / 2),
          maxW: w.toDouble(),
          maxH: h.toDouble(),
          textBoxes: tb);
      if (!mix) return base;
      final text = sketchTextStrokes(w, h, textLines,
          anchor: ui.Offset(w / 2, h / 2),
          maxW: w.toDouble(),
          maxH: h.toDouble(),
          hanziLoaded: hanziOk,
          japaneseLoaded: japaneseOk);
      return [...base, ...text.strokes];
    }
    final line = run(SketchStyle.line);
    final tone = run(SketchStyle.tone);

    const gap = 12.0;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(ChalkPalette.board, ui.BlendMode.src);
    final src = await _imageFromPixels(rgba, w, h);

    if (boxes.isEmpty) {
      // 三联：左原图，中线条，右素描。
      canvas.drawImage(src, const ui.Offset(gap, gap), ui.Paint());
      _drawStrokes(canvas, line, ui.Offset(gap * 2 + w, gap));
      _drawStrokes(canvas, tone, ui.Offset(gap * 3 + w * 2, gap));
    } else {
      // 剔除前后（+ 可选图文混排）：第一列原图（第一行叠文字框），第二列剔除前，
      // 第三列仅剔除，第四列（SKETCH_COMPARE_MIXED=1）图文混排。
      final lineT = run(SketchStyle.line, tb: boxes);
      final toneT = run(SketchStyle.tone, tb: boxes);
      canvas.drawImage(src, const ui.Offset(gap, gap), ui.Paint());
      _drawBoxes(canvas, boxes, const ui.Offset(gap, gap));
      _drawStrokes(canvas, line, ui.Offset(gap * 2 + w, gap));
      _drawStrokes(canvas, lineT, ui.Offset(gap * 3 + w * 2, gap));
      final y2 = gap * 2 + h;
      canvas.drawImage(src, ui.Offset(gap, y2), ui.Paint());
      _drawStrokes(canvas, tone, ui.Offset(gap * 2 + w, y2));
      _drawStrokes(canvas, toneT, ui.Offset(gap * 3 + w * 2, y2));
      var msg = '[sketch-compare] 文字框 ${boxes.length} 个：'
          '线条 ${line.length}→${lineT.length} 笔，素描 ${tone.length}→${toneT.length} 笔';
      if (mixed) {
        final lineM = run(SketchStyle.line, tb: boxes, mix: true);
        final toneM = run(SketchStyle.tone, tb: boxes, mix: true);
        _drawStrokes(canvas, lineM, ui.Offset(gap * 4 + w * 3, gap));
        _drawStrokes(canvas, toneM, ui.Offset(gap * 4 + w * 3, y2));
        msg += '；图文混排 线条 ${lineM.length} 笔、素描 ${toneM.length} 笔'
            '（文字笔画 +${lineM.length - lineT.length}/+${toneM.length - toneT.length}）';
      }
      debugPrint(msg);
    }

    final picture = recorder.endRecording();
    final rows = boxes.isEmpty ? 1 : 2;
    final cols = mixed ? 4 : 3;
    final image = await picture.toImage(
        (w * cols + gap * (cols + 1)).round(), (h * rows + gap * (rows + 1)).round());
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    picture.dispose();
    image.dispose();
    src.dispose();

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

/// 读文字行：ppocrv6 CLI 的 ocr.json（width / height + results[].bbox 多边形 / text），
/// 或简单列表 `[[x0, y0, x1, y1], ...]`（输入图片原始像素坐标，无文字）→ 解码后图片的像素坐标。
List<(ui.Rect, String)> _loadTextLines(
    String source, int w, int h, int origW, int origH) {
  final data = jsonDecode(source);
  final out = <(ui.Rect, String)>[];
  if (data is Map) {
    final jw = (data['width'] as num?)?.toDouble() ?? origW.toDouble();
    final jh = (data['height'] as num?)?.toDouble() ?? origH.toDouble();
    final sx = w / jw, sy = h / jh;
    for (final r in (data['results'] as List? ?? const [])) {
      final pts = ((r as Map)['bbox'] as List? ?? const []);
      if (pts.isEmpty) continue;
      var x0 = double.infinity, y0 = double.infinity;
      var x1 = -double.infinity, y1 = -double.infinity;
      for (final p in pts) {
        final px = ((p as List)[0] as num).toDouble() * sx;
        final py = (p[1] as num).toDouble() * sy;
        x0 = math.min(x0, px);
        x1 = math.max(x1, px);
        y0 = math.min(y0, py);
        y1 = math.max(y1, py);
      }
      final text = r['text'];
      out.add((ui.Rect.fromLTRB(x0, y0, x1, y1), text is String ? text : ''));
    }
  } else if (data is List) {
    final sx = w / origW, sy = h / origH;
    for (final b in data) {
      final l = (b as List).map((e) => (e as num).toDouble()).toList();
      if (l.length == 4) {
        out.add(
            (ui.Rect.fromLTRB(l[0] * sx, l[1] * sy, l[2] * sx, l[3] * sy), ''));
      }
    }
  }
  return out;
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

/// 在原图上叠出 OCR 文字框（红框，只用于看清剔除的是哪些区域）。
void _drawBoxes(ui.Canvas canvas, List<ui.Rect> boxes, ui.Offset origin) {
  final paint = ui.Paint()
    ..color = const ui.Color(0xFFFF5252)
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 2;
  for (final b in boxes) {
    canvas.drawRect(b.shift(origin), paint);
  }
}

/// 解码任意图片（png / jpg），缩到长边不超过 640：
/// 返回 (rgba, w, h, 原图宽, 原图高)。
Future<(Uint8List, int, int, int, int)> _decodePhoto(Uint8List bytes) async {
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
  final ow = src.width, oh = src.height;
  src.dispose();
  image.dispose();
  return (data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), w, h, ow, oh);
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
