// 质量验证台（开发工具，不入正式测试集）：真实照片 → 掩码 →
// SkeletonTrace（本地路径）→ 渲染笔画 → 保存 PNG 供人工/结构化检查。
// 运行：flutter test test/trace_quality_harness_test.dart
// 数据：test/data/ref1024.png + ref1024_mask.png（服务器生成）。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/skeleton.dart' as skel;

void main() {
  test('local trace quality harness', () async {
    final dataDir = 'test/data';
    if (!File('$dataDir/ref1024.png').existsSync()) {
      // 测试数据不入库（用户照片）；仅在手动放置后运行的质量验证台。
      // ignore: avoid_print
      print('HARNESS: skip（无测试数据）');
      return;
    }
    final rgbaBytes = File('$dataDir/ref1024.png').readAsBytesSync();
    final maskBytes = File('$dataDir/ref1024_mask.png').readAsBytesSync();
    final rgba = await _decode(rgbaBytes);
    var maskImg = await _decode(maskBytes);
    if (maskImg.width != rgba.width || maskImg.height != rgba.height) {
      maskImg = _resizeSync(maskImg, rgba.width, rgba.height);
    }
    final maskRgba = await _toRgbaAsync(maskImg);
    final mask = Uint8List(rgba.width * rgba.height);
    for (var i = 0; i < mask.length; i++) {
      mask[i] = maskRgba[i * 4] > 127 ? 255 : 0;
    }
    final src = await _toRgbaAsync(rgba);

    // 用户可见几何：内容框 ~359×658（390×844 手机），掩码 fit 进去
    const worldW = 359.0, worldH = 658.0;
    final anchor = const ui.Offset(worldW / 2, worldH / 2);
    final sw = Stopwatch()..start();
    final strokes = skel.SkeletonTrace.trace(
      src,
      rgba.width,
      rgba.height,
      anchor: anchor,
      maxW: worldW,
      maxH: worldH,
      inkMask: mask,
    );
    sw.stop();
    // ignore: avoid_print
    print('HARNESS: ${strokes.length} 笔, ${sw.elapsedMilliseconds}ms');
    // 世界长度（相邻点距离和）
    final worldLens = <double>[];
    for (final s in strokes) {
      var L = 0.0;
      for (var i = 1; i < s.points.length; i++) {
        L += (s.points[i] - s.points[i - 1]).distance;
      }
      worldLens.add(L);
    }
    worldLens.sort();
    // ignore: avoid_print
    print('HARNESS 世界长度: 中位 ${worldLens[worldLens.length ~/ 2].toStringAsFixed(1)} | '
        'p90 ${worldLens[(worldLens.length * 0.9).floor()].toStringAsFixed(1)} | '
        'max ${worldLens.last.toStringAsFixed(1)} | '
        'pts分布 ${strokes.where((s) => s.points.length <= 2).length}笔≤2pt, '
        '${strokes.where((s) => s.points.length >= 5).length}笔≥5pt');

    // 渲染（2x 抗锯齿，粉笔宽度=spec.size）
    const scaleOut = 2.0;
    final rec = ui.PictureRecorder();
    final cv = ui.Canvas(rec)..scale(scaleOut);
    cv.drawRect(
      const ui.Rect.fromLTWH(0, 0, worldW, worldH),
      ui.Paint()..color = const ui.Color(0xFF26382F),
    );
    final paint = ui.Paint()
      ..color = const ui.Color(0xFFF6F1E4)
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round
      ..style = ui.PaintingStyle.stroke;
    var totalPts = 0;
    for (final s in strokes) {
      paint.strokeWidth = s.size;
      final path = ui.Path();
      if (s.points.isEmpty) continue;
      path.moveTo(s.points.first.dx, s.points.first.dy);
      for (final p in s.points.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      totalPts += s.points.length;
      cv.drawPath(path, paint);
    }
    final pic = rec.endRecording();
    final img = pic.toImageSync(
        (worldW * scaleOut).round(), (worldH * scaleOut).round());
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$dataDir/out_local.png').writeAsBytesSync(png!.buffer.asUint8List());
    // ignore: avoid_print
    print('HARNESS: total pts $totalPts, saved out_local.png');
  }, timeout: const Timeout(Duration(minutes: 5)));
}

Future<ui.Image> _decode(Uint8List bytes) {
  final c = Completer<ui.Image>();
  ui.decodeImageFromList(bytes, c.complete);
  return c.future;
}

ui.Image _resizeSync(ui.Image src, int w, int h) {
  final rec = ui.PictureRecorder();
  final cv = ui.Canvas(rec);
  cv.drawImageRect(
      src,
      ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium);
  return rec.endRecording().toImageSync(w, h);
}

Future<Uint8List> _toRgbaAsync(ui.Image img) async {
  return (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!
      .buffer
      .asUint8List();
}
