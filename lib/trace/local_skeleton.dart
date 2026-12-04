import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart' as ort;

import '../ai/stroke_library.dart' show AiStrokeSpec;
import 'endpoints.dart';
import 'skeleton.dart' as skel;

/// 模型输入侧长边上限。768 是闪退误诊期的产物（当时以为推理内存是根因，
/// 实为返回链 bug 掉进 1600 Otsu 骨架化）；真实根因修复后 1024 完全安全，
/// 且细笔画召回显著更好（真实照片实测：@1024 召回 0.98 / @768 仅 0.83，
/// 细字掩码碎裂）。ORT arena 峰值 ~364MB，6GB 设备无压力。
const int kLocalModelSide = 1024;

/// 本地墨迹分割（flutter_onnxruntime，全平台原生推理）：
/// 原图 bytes → [kLocalModelSide] 内解码 → RGBA 预处理为 CHW float
///（Dart，可单测）→ 插件跑 INT8 模型 → 概率图 → 掩码（>0.5）→
/// 直接在掩码分辨率（≤768，与服务端工作分辨率同量级）复用
/// [skel.SkeletonTrace] 完整骨架化管线（inkMask 参数）。
/// 骨架化不再升采样回主图分辨率：纯 Dart 细化耗时/内存随像素数增长，
/// 在主图（≤1600）跑曾导致明显卡顿。
///
/// 返回 null = 本地推理不可用（web 有意走远程：24MB wasm 下载 + wasm
/// 推理过慢 / asset 加载失败 / 推理异常），调用方降级远程端点。
Future<List<AiStrokeSpec>?> traceLocal(
  Uint8List imgBytes, {
  required ui.Offset anchor,
  required double maxW,
  required double maxH,
}) async {
  if (kIsWeb) return null; // web 保持远程描摹（见类注释）
  final img = await _decodeCapped(imgBytes, kLocalModelSide);
  if (img == null) return null;
  final (rgba, mw, mh) = img;
  final prob = await LocalOnnx.instance.run(rgba, mw, mh);
  if (prob == null) return null;
  final mask = _maskFromProb(prob.prob, prob.width, prob.height);
  final strokes = skel.SkeletonTrace.trace(
    rgba,
    mw,
    mh,
    anchor: anchor,
    maxW: maxW,
    maxH: maxH,
    inkMask: mask,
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

/// RGBA(HWC uint8) → RGB/255 CHW float32，边缘复制补齐到 32 倍数。
/// 与服务端预处理语义一致（cv2.copyMakeBorder BORDER_REPLICATE）。
/// 纯函数（单测覆盖：test/onnx_preprocess_test.dart）。
(Float32List chw, int paddedW, int paddedH) buildModelTensor(
    Uint8List rgba, int width, int height) {
  final ph = (32 - height % 32) % 32;
  final pw = (32 - width % 32) % 32;
  final hh = height + ph;
  final ww = width + pw;
  final plane = hh * ww;
  final chw = Float32List(3 * plane);
  final planeF = Float32List.sublistView(chw, 0, plane);
  final planeF2 = Float32List.sublistView(chw, plane, 2 * plane);
  final planeF3 = Float32List.sublistView(chw, 2 * plane);

  // 逐行填充 + 行尾复制（右边缘 replicate）
  for (var y = 0; y < height; y++) {
    final srcRow = y * width * 4;
    var dst = y * ww;
    for (var x = 0; x < width; x++) {
      final si = srcRow + x * 4;
      planeF[dst] = rgba[si] / 255.0;
      planeF2[dst] = rgba[si + 1] / 255.0;
      planeF3[dst] = rgba[si + 2] / 255.0;
      dst++;
    }
    // 右侧补齐：复制该行最后一个像素
    final r = planeF[dst - 1], g = planeF2[dst - 1], b = planeF3[dst - 1];
    for (var x = width; x < ww; x++) {
      planeF[dst] = r;
      planeF2[dst] = g;
      planeF3[dst] = b;
      dst++;
    }
  }
  // 底部补齐：复制最后一行
  final lastRow = (height - 1) * ww;
  for (var y = height; y < hh; y++) {
    final dst = y * ww;
    for (var x = 0; x < ww; x++) {
      planeF[dst + x] = planeF[lastRow + x];
      planeF2[dst + x] = planeF2[lastRow + x];
      planeF3[dst + x] = planeF3[lastRow + x];
    }
  }
  return (chw, ww, hh);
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

/// flutter_onnxruntime 封装：懒加载随包模型（createSessionFromAsset），
/// run(RGBA) → 概率图。任何失败返回 null，失败状态本会话内缓存避免重试。
class LocalOnnx {
  LocalOnnx._();
  static final LocalOnnx instance = LocalOnnx._();

  final _ort = ort.OnnxRuntime();
  ort.OrtSession? _session;
  bool? _failed; // null=未试过，true=已知失败（本会话不再尝试）
  bool _busy = false;

  Future<_ProbMap?> run(Uint8List rgba, int width, int height) async {
    if (_failed == true || _busy) return null;
    _busy = true;
    try {
      _session ??= await _ort.createSessionFromAsset(
        kLocalModelAsset,
        // 与服务端同口径：限制推理线程数，降低并发 arena 内存峰值
        //（默认全核曾在 1024 输入下单次推理峰达 ~364MB，触发 iOS jetsam）。
        options: ort.OrtSessionOptions(
          intraOpNumThreads: 2,
          interOpNumThreads: 1,
        ),
      );
      final inputName = _session!.inputNames.first;
      final (chw, ww, hh) = buildModelTensor(rgba, width, height);
      final input = await ort.OrtValue.fromList(chw, [1, 3, hh, ww]);
      final outputs = await _session!
          .run({inputName: input})
          .timeout(const Duration(seconds: 60));
      final out = outputs.values.first;
      final flat = await out.asFlattenedList();
      final n = ww * hh;
      if (flat.length < n) throw 'short prob (${flat.length} < $n)';
      final prob = Float32List(flat.length);
      for (var i = 0; i < flat.length; i++) {
        prob[i] = (flat[i] as num).toDouble();
      }
      _failed = false;
      return _ProbMap(prob, ww, hh);
    } catch (e) {
      debugPrint('[trace] 本地推理不可用: $e');
      _failed = true;
      return null;
    } finally {
      _busy = false;
    }
  }
}

class _ProbMap {
  final Float32List prob;
  final int width;
  final int height;
  const _ProbMap(this.prob, this.width, this.height);
}
