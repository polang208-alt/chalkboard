import 'dart:async';
import 'dart:convert' show LineSplitter;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show debugPrint, kIsWeb, visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart' as ort;

import 'ocr_boxes.dart';
import 'ocr_language.dart';

/// 本地 OCR（PP-OCRv6 small det + rec，flutter_onnxruntime 原生推理）：
/// 照片 → 行检测（DBNet）→ 逐行裁剪 → 识别（CTC）→ [OcrLine]。
/// 纯离线，无网络依赖；web 返回 null（走远程兜底）。
/// 资产名带 v6 版本号：flutter_onnxruntime 按文件名缓存解压模型，
/// 换模型必须换文件名，否则老用户升级后仍加载旧 v3（实测踩坑）。
///
/// 算法与 RapidOCR 对齐（Python 原型验证：真实照片行检出与识别质量
/// 与原版相当）；后处理有意简化：连通域 + 轴对齐框 + 矩形 unclip
///（替代 pyclipper/shapely/透视变换），实测简版在手写照片上反而
/// 检出更完整。
class LocalOcr {
  LocalOcr._();
  static final LocalOcr instance = LocalOcr._();

  static const _detAsset = 'assets/ocr/ppocr_v6_det.onnx';
  static const _recAsset = 'assets/ocr/ppocr_v6_rec.onnx';
  static const _keysAsset = 'assets/ocr/ppocr_v6_keys.txt';
  static const _koRecAsset = 'assets/ocr/ppocr_v5_korean_rec.onnx';
  static const _koKeysAsset = 'assets/ocr/ppocr_v5_korean_keys.txt';

  final _ort = ort.OnnxRuntime();
  ort.OrtSession? _det;
  ort.OrtSession? _rec;
  ort.OrtSession? _recKo;
  List<String>? _charset; // [blank, ...18709 字符] = 18710 类（模型输出维度）
  List<String>? _charsetKo; // [blank, ...11945, ' '] = 11947 类
  ort.OrtSession? _activeRec;
  List<String>? _activeCharset;
  /// 上次失败的时间；冷却一段时间后允许重试（不再永久锁死）。
  DateTime? _failedAt;
  bool _busy = false;

  static const _failCooldown = Duration(seconds: 15);
  bool get _recentlyFailed {
    final t = _failedAt;
    return t != null && DateTime.now().difference(t) < _failCooldown;
  }

  /// 指定语言的模型是否已经加载好（用于决定 AI 请求要不要现等 OCR）。
  bool isLoadedFor(OcrLanguage lang) =>
      _det != null && (lang == OcrLanguage.korean ? _recKo : _rec) != null;

  /// 预加载模型（打开 AI 输入框时调用）：把首次推理的会话创建挪出请求路径。
  Future<void> warmUp({OcrLanguage lang = OcrLanguage.general}) async {
    if (kIsWeb || _recentlyFailed || _busy || isLoadedFor(lang)) return;
    _busy = true;
    try {
      await _ensureLoaded(lang);
      _failedAt = null;
    } catch (e) {
      debugPrint('[ocr] 预加载失败: $e');
      _failedAt = DateTime.now();
    } finally {
      _busy = false;
    }
  }

  /// [rgba]/[w]/[h] 为主图（≤1600，誊写流程的反相/原图均可）。
  /// 返回行列表（坐标在输入图坐标系）；失败/不可用返回 null。
  Future<List<OcrLine>?> recognize(Uint8List rgba, int w, int h,
      {OcrLanguage lang = OcrLanguage.general}) async {
    if (kIsWeb) return null;
    // 另一轮识别正在进行：等它结束（最多 ~10 秒），不要把「忙」当成「不可用」
    // 让调用方静默降级成临摹。
    var waited = 0;
    while (_busy && waited < 200) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      waited++;
    }
    if (_busy || _recentlyFailed) return null;
    _busy = true;
    try {
      await _ensureLoaded(lang);
      _failedAt = null;
      final boxes = await _detectLines(rgba, w, h);
      if (boxes.isEmpty) return const [];
      final lines = <OcrLine>[];
      for (final b in boxes) {
        final (text, score) = await _recognizeBox(rgba, w, h, b, lang);
        if (text.trim().isEmpty) continue;
        lines.add(OcrLine(
          ui.Rect.fromLTRB(b.$1, b.$2, b.$3, b.$4),
          text,
          score,
        ));
      }
      final preview = lines.map((l) => l.text).join(' / ');
      debugPrint('[ocr] 本地: ${lines.length} 行 '
          '${preview.length > 80 ? preview.substring(0, 80) : preview}');
      return lines;
    } catch (e) {
      debugPrint('[ocr] 本地不可用: $e');
      _failedAt = DateTime.now();
      return null;
    } finally {
      _busy = false;
    }
  }

  Future<void> _ensureLoaded(OcrLanguage lang) async {
    // 与 LocalOnnx 同口径：限制推理线程数降低 arena 内存峰值，避免
    // iOS 上 det+rec 双会话叠加触发 jetsam（闪退）。
    final opts = ort.OrtSessionOptions(
      intraOpNumThreads: 2,
      interOpNumThreads: 1,
    );
    _det ??= await _ort.createSessionFromAsset(_detAsset, options: opts);
    if (lang == OcrLanguage.korean) {
      _recKo ??= await _ort.createSessionFromAsset(_koRecAsset, options: opts);
      _activeRec = _recKo;
      if (_charsetKo == null) {
        final s = await rootBundle.loadString(_koKeysAsset);
        final parts = const LineSplitter()
            .convert(s)
            .where((e) => e.isNotEmpty)
            .toList();
        // PP-OCRv5 多语言字典：11945 字 + blank + space = 11947 类。
        _charsetKo = ['<blank>', ...parts, ' '];
      }
      _activeCharset = _charsetKo;
      return;
    }
    _rec ??= await _ort.createSessionFromAsset(_recAsset, options: opts);
    _activeRec = _rec;
    if (_charset == null) {
      final s = await rootBundle.loadString(_keysAsset);
      final parts = s.split('\n').map((e) => e.endsWith('\r') ? e.substring(0, e.length - 1) : e).toList();
      // 字典文件末尾有换行 → split 多出一个空串；类数须恰好 18709+blank
      if (parts.isNotEmpty && parts.last.isEmpty) parts.removeLast();
      _charset = ['<blank>', ...parts];
    }
    _activeCharset = _charset;
  }

  // ---------------- 检测（DBNet） ----------------

  /// 返回 (x0,y0,x1,y1) 列表，按 上→下、左→右 排序。
  Future<List<(double, double, double, double)>> _detectLines(
      Uint8List rgba, int w, int h) async {
    // det 预处理：min 边 ≥736（不足则放大），round 到 32 倍数；
    // normalize (x/255 - mean)/std，CHW
    final ratio = math.min(h, w) < 736 ? 736.0 / math.min(h, w) : 1.0;
    final rh = (h * ratio / 32).round() * 32;
    final rw = (w * ratio / 32).round() * 32;
    final resized = await _resizeRgba(rgba, w, h, rw, rh);
    final x = Float32List(3 * rw * rh);
    for (var y = 0; y < rh; y++) {
      for (var xx = 0; xx < rw; xx++) {
        final i = (y * rw + xx) * 4;
        final p = y * rw + xx;
        // PaddleOCR 口径 BGR：RGBA 的 B=i, G=i+1, R=i+2 → CHW 的 B/G/R
        x[p] = (resized[i + 2] / 255.0 - 0.485) / 0.229;
        x[rw * rh + p] = (resized[i + 1] / 255.0 - 0.456) / 0.224;
        x[2 * rw * rh + p] = (resized[i] / 255.0 - 0.406) / 0.225;
      }
    }
    final input = await ort.OrtValue.fromList(x, [1, 3, rh, rw]);
    final outputs = await _det!
        .run({_det!.inputNames.first: input})
        .timeout(const Duration(seconds: 60));
    final out = outputs.values.first;
    final flat = await out.asFlattenedList();
    final pred = Float32List(flat.length);
    for (var i = 0; i < flat.length; i++) {
      pred[i] = (flat[i] as num).toDouble();
    }

    // DB 后处理（简版，语义对齐 RapidOCR）：
    // v6 口径：阈值 0.2 → 2×2 膨胀 → 连通域 bbox → 掩码均值 ≥0.45 →
    // unclip(area×1.4/perimeter) → 映射回原图
    final bitmap = _thresholdDilate(pred, rw, rh);
    final components = _connectedComponents(bitmap, rw, rh);
    final boxes = <(double, double, double, double)>[];
    for (final c in components) {
      final score = _boxScore(pred, bitmap, c, rw);
      if (score < 0.45) continue;
      final d = c.area * 1.4 / (2.0 * (c.w + c.h));
      final x0 = math.max(0.0, (c.x - d) / (rw / w));
      final y0 = math.max(0.0, (c.y - d) / (rh / h));
      final x1 = math.min(w.toDouble(), (c.x + c.w + d) / (rw / w));
      final y1 = math.min(h.toDouble(), (c.y + c.h + d) / (rh / h));
      if (x1 - x0 < 4 || y1 - y0 < 4) continue;
      boxes.add((x0, y0, x1, y1));
    }
    boxes.sort((a, b) {
      final dy = a.$2.compareTo(b.$2);
      return dy != 0 ? dy : a.$1.compareTo(b.$1);
    });
    return boxes;
  }

  /// 阈值 0.2 + 2×2 膨胀（返回 bool 图）。
  static Uint8List _thresholdDilate(Float32List pred, int w, int h) {
    final bin = Uint8List(w * h);
    for (var i = 0; i < bin.length; i++) {
      bin[i] = pred[i] > 0.2 ? 1 : 0;
    }
    // 2x2 膨胀：任一邻域(含自身, 2x2 窗)为 1 则 1
    final out = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = y * w + x;
        if (bin[i] == 1 ||
            (x + 1 < w && bin[i + 1] == 1) ||
            (y + 1 < h && bin[i + w] == 1) ||
            (x + 1 < w && y + 1 < h && bin[i + w + 1] == 1)) {
          out[i] = 1;
        }
      }
    }
    return out;
  }

  /// 8 连通域（BFS），返回非平凡组件。
  static List<_Comp> _connectedComponents(Uint8List bin, int w, int h) {
    final visited = Uint8List(w * h);
    final comps = <_Comp>[];
    final queue = <int>[];
    for (var start = 0; start < bin.length; start++) {
      if (bin[start] == 0 || visited[start] == 1) continue;
      var minX = w, minY = h, maxX = 0, maxY = 0, area = 0;
      visited[start] = 1;
      queue.clear();
      queue.add(start);
      var head = 0;
      while (head < queue.length) {
        final i = queue[head++];
        area++;
        final x = i % w, y = i ~/ w;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            final nx = x + dx, ny = y + dy;
            if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
            final ni = ny * w + nx;
            if (bin[ni] == 1 && visited[ni] == 0) {
              visited[ni] = 1;
              queue.add(ni);
            }
          }
        }
      }
      if (math.min(maxX - minX + 1, maxY - minY + 1) < 3) continue; // min_size
      comps.add(_Comp(minX, minY, maxX - minX + 1, maxY - minY + 1, area));
    }
    return comps;
  }

  /// 组件 bbox 内、二值掩码像素上的 pred 均值（对齐 RapidOCR
  /// box_score_fast 的"多边形内均值"语义）。
  /// 不能用整个 bbox 矩形均值：文字只占 bbox 一小部分，矩形均值实测
  /// 仅 0.30–0.35，会全部低于 box_thresh 0.45 被丢弃（真机 0 行的元凶）。
  static double _boxScore(
      Float32List pred, Uint8List bin, _Comp c, int w) {
    var sum = 0.0;
    var n = 0;
    for (var y = c.y; y < c.y + c.h; y++) {
      for (var x = c.x; x < c.x + c.w; x++) {
        final i = y * w + x;
        if (bin[i] == 1) {
          sum += pred[i];
          n++;
        }
      }
    }
    return n == 0 ? 0 : sum / n;
  }

  // ---------------- 识别（CTC） ----------------

  Future<(String, double)> _recognizeBox(
      Uint8List rgba,
      int w,
      int h,
      (double, double, double, double) b,
      OcrLanguage lang) async {
    final (x0, y0, x1, y1) = b;
    final cw = (x1 - x0).round(), ch = (y1 - y0).round();
    if (cw < 2 || ch < 2) return ('', 0.0);
    // 裁剪 + resize 到 48 高（宽 = ceil(48×宽高比)，双线性）。
    // 宽度封顶 1600：病态扁宽误检框（如 1600×4）会按宽高比把宽度撑到
    // 上万像素（单张张量 ~11MB）；正常整行文本（宽高比 ≤ 33）不受影响。
    final imgW = math.min(1600, math.max(1, (48.0 * cw / ch).ceil()));
    final crop = await _cropResizeRgba(rgba, w, h, x0, y0, x1, y1, imgW, 48);
    // normalize (x/255 - 0.5)/0.5, CHW（注意与 det 的 ImageNet 归一化不同）
    final x = Float32List(3 * 48 * imgW);
    for (var y = 0; y < 48; y++) {
      for (var xx = 0; xx < imgW; xx++) {
        final i = (y * imgW + xx) * 4;
        final p = y * imgW + xx;
        // 同 det：BGR 输入
        x[p] = (crop[i + 2] / 255.0 - 0.5) / 0.5;
        x[48 * imgW + p] = (crop[i + 1] / 255.0 - 0.5) / 0.5;
        x[2 * 48 * imgW + p] = (crop[i] / 255.0 - 0.5) / 0.5;
      }
    }
    final input = await ort.OrtValue.fromList(x, [1, 3, 48, imgW]);
    final rec = _activeRec ?? _rec!;
    final outputs = await rec
        .run({rec.inputNames.first: input})
        .timeout(const Duration(seconds: 30));
    final out = outputs.values.first;
    final shape = out.shape; // [1, T, C]（C 应等于 charset 长度 = 18710）
    final flat = await out.asFlattenedList();
    // 类数兑底从 charset 派生（此前硬编码 6625 是 v3 残留，仅 shape
    // 异常时才走到）；t 的兑底依赖 classes，先算 classes。
    final classes = shape.length >= 3
        ? shape[2]
        : (_activeCharset?.length ?? 18710);
    final t =
        shape.length >= 2 ? shape[1] : flat.length ~/ math.max(1, classes);
    return _ctcDecode(flat, t, classes, _activeCharset);
  }

  /// CTC 贪心解码：argmax → 跳过 blank(0) 与连续重复 → 字符集查表。
  @visibleForTesting
  (String, double) ctcDecode(List<dynamic> flat, int t, int classes,
      [List<String>? charset]) {
    charset ??= _charset;
    if (charset == null) return ('', 0);
    final text = StringBuffer();
    var confSum = 0.0;
    var confN = 0;
    var prev = -1;
    for (var ti = 0; ti < t; ti++) {
      var best = 0;
      var bestV = -1.0;
      final base = ti * classes;
      for (var ci = 0; ci < classes; ci++) {
        final v = (flat[base + ci] as num).toDouble();
        if (v > bestV) {
          bestV = v;
          best = ci;
        }
      }
      if (best != 0 && best != prev && best < charset.length) {
        text.write(charset[best]);
        confSum += bestV;
        confN++;
      }
      prev = best;
    }
    return (text.toString(), confN == 0 ? 0 : confSum / confN);
  }

  (String, double) _ctcDecode(List<dynamic> flat, int t, int classes,
      [List<String>? charset]) {
    return ctcDecode(flat, t, classes, charset);
  }

  /// 测试注入：直接设定字符集（避开 asset 加载）。
  @visibleForTesting
  void debugSetCharset(List<String> cs) {
    _charset = cs;
    _activeCharset = cs;
  }

  /// 测试入口：DB 后处理（阈值→膨胀→连通域→分数→unclip→映射）。
  @visibleForTesting
  static List<(double, double, double, double)> debugDetectBoxes(
      Float32List pred, int rw, int rh, int srcW, int srcH) {
    final bitmap = _thresholdDilate(pred, rw, rh);
    final components = _connectedComponents(bitmap, rw, rh);
    final boxes = <(double, double, double, double)>[];
    for (final c in components) {
      final score = _boxScore(pred, bitmap, c, rw);
      if (score < 0.45) continue;
      final d = c.area * 1.4 / (2.0 * (c.w + c.h));
      final x0 = math.max(0.0, (c.x - d) / (rw / srcW));
      final y0 = math.max(0.0, (c.y - d) / (rh / srcH));
      final x1 = math.min(srcW.toDouble(), (c.x + c.w + d) / (rw / srcW));
      final y1 = math.min(srcH.toDouble(), (c.y + c.h + d) / (rh / srcH));
      if (x1 - x0 < 4 || y1 - y0 < 4) continue;
      boxes.add((x0, y0, x1, y1));
    }
    boxes.sort((a, b) {
      final dy = a.$2.compareTo(b.$2);
      return dy != 0 ? dy : a.$1.compareTo(b.$1);
    });
    return boxes;
  }

  // ---------------- 图像工具（dart:ui canvas 双线性） ----------------

  Future<Uint8List> _resizeRgba(Uint8List rgba, int w, int h, int nw, int nh) {
    return _transformRgba(rgba, w, h, 0, 0, w.toDouble(), h.toDouble(), nw, nh);
  }

  Future<Uint8List> _cropResizeRgba(Uint8List rgba, int w, int h, double x0,
      double y0, double x1, double y1, int nw, int nh) {
    return _transformRgba(rgba, w, h, x0, y0, x1, y1, nw, nh);
  }

  static Future<Uint8List> _transformRgba(Uint8List rgba, int w, int h,
      double sx0, double sy0, double sx1, double sy1, int nw, int nh) async {
    final src = await _imageFromRgba(rgba, w, h);
    ui.Image? dst;
    try {
      final rec = ui.PictureRecorder();
      final cv = ui.Canvas(rec);
      cv.drawImageRect(
        src,
        ui.Rect.fromLTRB(sx0, sy0, sx1, sy1),
        ui.Rect.fromLTWH(0, 0, nw.toDouble(), nh.toDouble()),
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
      final pic = rec.endRecording();
      try {
        dst = await pic.toImage(nw, nh);
      } finally {
        pic.dispose();
      }
      final bd = await dst.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bd == null) throw StateError('toByteData 返回空');
      return bd.buffer.asUint8List();
    } finally {
      src.dispose();
      dst?.dispose();
    }
  }

  static Future<ui.Image> _imageFromRgba(Uint8List rgba, int w, int h) async {
    final buf = await ui.ImmutableBuffer.fromUint8List(rgba);
    ui.ImageDescriptor? desc;
    ui.Codec? codec;
    try {
      desc = ui.ImageDescriptor.raw(buf,
          width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
      codec = await desc.instantiateCodec();
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      // 原生句柄逐级释放：每次识别都会调用多次，不释放会逐行累计。
      codec?.dispose();
      desc?.dispose();
      buf.dispose();
    }
  }
}

class _Comp {
  final int x, y, w, h, area;
  const _Comp(this.x, this.y, this.w, this.h, this.area);
}
