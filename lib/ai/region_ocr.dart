import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;

import '../trace/local_ocr.dart';
import '../trace/ocr_boxes.dart';
import '../trace/ocr_language.dart';
import 'board_annotations.dart';
import 'board_capture.dart';
import 'board_observation.dart';

/// 把本地 OCR 结果写成区域标注。
///
/// 定位：**只作提示，不作事实**。模型仍然看图，OCR 文本只是帮它避免把
/// 「3x+6=28」看成两个孤立的 2；冲突时以视觉与用户输入为准。
///
/// 做法刻意是「整板一次 OCR → 按行中心归属区域」，不是每个区域单独裁图：
/// - 一次推理覆盖所有区域，开销与区域数无关；
/// - 每个区域单独裁片会触发 det 的短边放大（宽高比大的区域被撑到几千像素）；
/// - OCR 行跨区域时能自然落给重叠最大的那个区域。
class RegionOcrProducer {
  RegionOcrProducer({
    OcrRecognizer? recognizer,
    RgbaReader? readRgba,
    this.minScore = 0.35,
    this.maxCharsPerRegion = 160,
    this.maxRegions = 8,
  })  : _recognize = recognizer ?? _defaultRecognize,
        _readRgba = readRgba ?? _defaultReadRgba;

  final OcrRecognizer _recognize;
  final RgbaReader _readRgba;
  final double minScore;
  final int maxCharsPerRegion;
  final int maxRegions;

  bool _running = false;
  int _doneRevision = -1;

  static Future<List<OcrLine>?> _defaultRecognize(
          Uint8List rgba, int w, int h) =>
      LocalOcr.instance.recognize(rgba, w, h, lang: loadOcrLanguage());

  static Future<Uint8List?> _defaultReadRgba(CapturedBoard image) =>
      image.rawRgba();

  /// 给 [snapshot] 的每个区域补 OCR 标注，返回写入的区域数。
  ///
  /// 同一修订号只跑一次（识别期间文档变了则结果不写入，下一轮重跑）；
  /// 模型未加载/识别超时/没有文字 → 返回 0，不影响 AI 主流程。
  Future<int> enrich({
    required CapturedBoard image,
    required BoardSnapshot snapshot,
    required BoardAnnotationCache cache,
    Duration budget = const Duration(seconds: 4),
  }) async {
    if (kIsWeb || _running) return 0;
    if (snapshot.revision == _doneRevision) return 0;
    cache.beginRevision(snapshot.revision);
    if (snapshot.regions.isEmpty) {
      _doneRevision = snapshot.revision;
      return 0;
    }

    _running = true;
    try {
      final rgba = await _readRgba(image);
      if (rgba == null) return 0;
      // 黑板是浅笔画深底，OCR 按深字浅底训练：反相后再识别。
      final inverted = _invert(rgba);
      final List<OcrLine>? lines;
      try {
        lines = await _recognize(inverted, image.pxW, image.pxH)
            .timeout(budget);
      } on TimeoutException {
        return 0; // 不记完成，下一轮再试
      }
      // null = 模型忙/不可用：同样不记完成。
      if (lines == null) return 0;

      final grouped = <String, List<OcrLine>>{};
      for (final line in lines) {
        final text = line.text.trim();
        if (text.length < 2 || line.score < minScore) continue;
        final world = ui.Rect.fromPoints(
          image.toWorld(line.rect.topLeft),
          image.toWorld(line.rect.bottomRight),
        );
        if (world.width <= 0 || world.height <= 0) continue;
        final region = snapshot.regionAt(world);
        if (region == null) continue;
        final hit = region.rect.intersect(world);
        if (hit.width <= 0 || hit.height <= 0) continue;
        // 只有大半落在该区域内才算它的文字（避免一行字沾到旁边图形）。
        final overlap = hit.width * hit.height;
        if (overlap < world.width * world.height * 0.3) continue;
        grouped.putIfAbsent(region.id, () => []).add(line);
      }

      final byId = {for (final r in snapshot.regions) r.id: r};
      final candidates = grouped.keys.toList()
        ..sort((a, b) {
          final ra = byId[a]!.rect, rb = byId[b]!.rect;
          return (rb.width * rb.height).compareTo(ra.width * ra.height);
        });

      var wrote = 0;
      for (final id in candidates.take(maxRegions)) {
        final region = byId[id]!;
        final items = grouped[id]!..sort((a, b) {
            final dy = a.rect.top.compareTo(b.rect.top);
            return dy != 0 ? dy : a.rect.left.compareTo(b.rect.left);
          });
        var text = items.map((e) => e.text.trim()).join(' ');
        if (text.length > maxCharsPerRegion) {
          text = '${text.substring(0, maxCharsPerRegion)}…';
        }
        final score =
            items.fold<double>(0, (s, e) => s + e.score) / items.length;
        cache.putIfCurrent(
          snapshot.revision,
          region,
          RegionAnnotation(
            text: text,
            kind: 'text',
            source: 'local_ocr',
            confidence: score,
          ),
        );
        wrote++;
      }
      _doneRevision = snapshot.revision;
      if (wrote > 0) {
        debugPrint('[ocr] 区域标注: $wrote 个（rev ${snapshot.revision}）');
      }
      return wrote;
    } catch (e) {
      debugPrint('[ocr] 区域标注失败（忽略）: $e');
      return 0;
    } finally {
      _running = false;
    }
  }

  /// 重置完成标记（测试/切换项目用）。
  void reset() => _doneRevision = -1;

  static Uint8List _invert(Uint8List rgba) {
    final out = Uint8List(rgba.length);
    for (var i = 0; i < rgba.length; i += 4) {
      out[i] = 255 - rgba[i];
      out[i + 1] = 255 - rgba[i + 1];
      out[i + 2] = 255 - rgba[i + 2];
      out[i + 3] = rgba[i + 3];
    }
    return out;
  }
}

typedef OcrRecognizer = Future<List<OcrLine>?> Function(
    Uint8List rgba, int w, int h);

typedef RgbaReader = Future<Uint8List?> Function(CapturedBoard image);
