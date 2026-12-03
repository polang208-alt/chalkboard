import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';

import '../ai/stroke_library.dart' show AiStrokeSpec;
import 'endpoints.dart';
import 'skeleton.dart' as skel;

/// 模型输入侧长边上限（与服务端 MODEL_SIDE 一致）。
const int kLocalModelSide = 1024;

/// 本地墨迹分割（iOS 端 ONNX）：原图 bytes → 1024 内解码 → MethodChannel
/// 调原生 onnxruntime → 概率图 → 掩码（>0.5）上采样回主图坐标 →
/// 复用 [skel.SkeletonTrace] 完整骨架化管线。
///
/// 返回 null = 本地推理不可用（web 无原生通道 / 模型缺失 / 加载失败），
/// 调用方降级远程端点。无需平台条件导入：web 上 invokeMethod 抛
/// MissingPluginException，被捕获后本会话内不再重试。
Future<List<AiStrokeSpec>?> traceLocal(
  Uint8List imgBytes, {
  required ui.Offset anchor,
  required double maxW,
  required double maxH,
  Uint8List? mainRgba,
  int mainW = 0,
  int mainH = 0,
}) async {
  final img = await _decodeCapped(imgBytes, kLocalModelSide);
  if (img == null) return null;
  final (rgba, mw, mh) = img;
  final prob = await OnnxRuntime.instance.run(rgba, mw, mh);
  if (prob == null) return null;
  final mask = _maskFromProb(prob, mw, mh);

  // 主图（≤1600 坐标空间）与掩码（≤1024）不一致时最近邻上采样对齐
  Uint8List maskAligned = mask;
  int aw = mw, ah = mh;
  if (mainRgba != null && mainW > 0 && (mainW != mw || mainH != mh)) {
    maskAligned = _upsampleMask(mask, mw, mh, mainW, mainH);
    aw = mainW;
    ah = mainH;
  }
  final strokes = skel.SkeletonTrace.trace(
    mainRgba ?? rgba,
    aw,
    ah,
    anchor: anchor,
    maxW: maxW,
    maxH: maxH,
    inkMask: maskAligned,
  );
  debugPrint('[trace] 本地推理: 掩码 ${mw}x$mh → 笔画 ${strokes.length}');
  return strokes;
}

/// RGBA + 阈值 → 0/255 掩码。
Uint8List _maskFromProb(Float32List prob, int w, int h) {
  final mask = Uint8List(w * h);
  for (var i = 0; i < mask.length && i < prob.length; i++) {
    mask[i] = prob[i] > 0.5 ? 255 : 0;
  }
  return mask;
}

/// 最近邻上采样掩码（1024 空间 → 主图空间）。
Uint8List _upsampleMask(Uint8List mask, int sw, int sh, int dw, int dh) {
  final out = Uint8List(dw * dh);
  for (var y = 0; y < dh; y++) {
    final sy = math.min(sh - 1, y * sh ~/ dh);
    final row = sy * sw;
    final orow = y * dw;
    for (var x = 0; x < dw; x++) {
      out[orow + x] = mask[row + math.min(sw - 1, x * sw ~/ dw)];
    }
  }
  return out;
}

Future<(Uint8List, int, int)?> _decodeCapped(
    Uint8List bytes, int maxSide) async {
  final ui.Image src;
  try {
    final c = Completer<ui.Image>();
    ui.decodeImageFromList(bytes, (im) {
      if (!c.isCompleted) c.complete(im);
    });
    src = await c.future.timeout(const Duration(seconds: 8));
  } catch (_) {
    return null;
  }
  final long = math.max(src.width, src.height);
  final s = long > maxSide ? maxSide / long : 1.0;
  final w = (src.width * s).round();
  final h = (src.height * s).round();
  if (w == src.width && h == src.height) {
    final bd = await src.toByteData(format: ui.ImageByteFormat.rawRgba);
    return (bd!.buffer.asUint8List(), w, h);
  }
  final rec = ui.PictureRecorder();
  final cv = ui.Canvas(rec);
  cv.drawImageRect(
    src,
    ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );
  final scaled = await rec.endRecording().toImage(w, h);
  final bd = await scaled.toByteData(format: ui.ImageByteFormat.rawRgba);
  return (bd!.buffer.asUint8List(), w, h);
}

/// 原生 onnxruntime 封装：懒加载模型（字节经通道传给原生，原生落盘）→
/// run(rgba) → Float32List 概率图。任何失败返回 null，失败状态本会话
/// 内缓存避免重复重试。
class OnnxRuntime {
  OnnxRuntime._();
  static final OnnxRuntime instance = OnnxRuntime._();

  static const _channel = MethodChannel('chalkboard/onnx');
  bool? _failed; // null=未试过，true=已知失败（本会话不再尝试）
  bool _busy = false;

  Future<Float32List?> run(Uint8List rgba, int width, int height) async {
    if (_failed == true || _busy) return null;
    _busy = true;
    try {
      if (_failed == null) {
        // 模型随包为 Flutter asset；原生无法直接读 bundle，把字节传过去
        // 由原生落盘（NSTemporaryDirectory）再建会话。仅首次调用发生。
        final bd = await rootBundle.load(kLocalModelAsset);
        final ok = await _channel.invokeMethod<bool>('load', {
          'model': bd.buffer.asUint8List(),
        }).timeout(const Duration(seconds: 60));
        if (ok != true) throw 'native load failed';
      }
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('run', {
        'rgba': rgba,
        'width': width,
        'height': height,
      }).timeout(const Duration(seconds: 30));
      if (res == null) throw 'null result';
      // StandardMessageCodec：原生 FlutterStandardTypedData(float32) 直接映射为
      // Dart Float32List，无需手拆 typed data。
      final floats = res['prob'] as Float32List;
      final pw = (res['width'] as num).toInt();
      final ph = (res['height'] as num).toInt();
      final n = pw * ph;
      if (floats.length < n) throw 'short prob';
      _failed = false;
      return floats.length == n ? floats : Float32List.sublistView(floats, 0, n);
    } catch (e) {
      debugPrint('[trace] 本地推理不可用: $e');
      _failed = true;
      return null;
    } finally {
      _busy = false;
    }
  }
}
