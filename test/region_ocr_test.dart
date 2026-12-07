import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/board_annotations.dart';
import 'package:chalkboard_mvp/ai/board_capture.dart';
import 'package:chalkboard_mvp/ai/board_observation.dart';
import 'package:chalkboard_mvp/ai/region_ocr.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/trace/ocr_boxes.dart';

const _area = ui.Rect.fromLTWH(0, 0, 400, 600);
const _style = StrokeStyle(color: ui.Color(0xFFFFFFFF), size: 4);

BoardDocument _doc() => BoardDocument()
  ..beginStroke(const ui.Offset(20, 20), .5, _style, simulatedPressure: false)
  ..extendStroke(const ui.Offset(100, 20), .5)
  ..endStroke()
  ..beginStroke(const ui.Offset(22, 26), .5, _style, simulatedPressure: false)
  ..extendStroke(const ui.Offset(98, 26), .5)
  ..endStroke();

CapturedBoard _image({int w = 400, int h = 600}) => CapturedBoard(
      base64Png: '',
      worldRect: const ui.Rect.fromLTWH(0, 0, 400, 600),
      pxW: w,
      pxH: h,
    );

void main() {
  test('OCR 行按区域归属写成标注（提示，不是事实）', () async {
    final doc = _doc();
    final obs = BoardObservation.build(doc: doc, area: _area);
    final region = obs.snapshot.regions.single;
    final cache = BoardAnnotationCache();

    final producer = RegionOcrProducer(
      readRgba: (_) async => Uint8List(400 * 600 * 4),
      recognizer: (rgba, w, h) async =>
          [OcrLine(region.rect, ' 3x+6=28 ', 0.9)],
    );
    final added = await producer.enrich(
        image: _image(), snapshot: obs.snapshot, cache: cache);

    expect(added, 1);
    final ann = cache[region]!;
    expect(ann.text, '3x+6=28');
    expect(ann.kind, 'text');
    expect(ann.source, 'local_ocr');
    expect(ann.confidence, closeTo(0.9, 1e-9));
  });

  test('识别前反相：浅笔画深底 → 深字浅底', () async {
    final doc = _doc();
    final obs = BoardObservation.build(doc: doc, area: _area);
    final rgba = Uint8List(400 * 600 * 4);
    for (var i = 0; i < rgba.length; i += 4) {
      rgba[i] = 10;
      rgba[i + 1] = 20;
      rgba[i + 2] = 30;
      rgba[i + 3] = 255;
    }
    Uint8List? seen;
    final producer = RegionOcrProducer(
      readRgba: (_) async => rgba,
      recognizer: (input, w, h) async {
        seen = input;
        return const [];
      },
    );
    await producer.enrich(
        image: _image(), snapshot: obs.snapshot, cache: BoardAnnotationCache());
    expect(seen![0], 245);
    expect(seen![1], 235);
    expect(seen![2], 225);
    expect(seen![3], 255);
  });

  test('低置信度/过短文本/区域外文字都不标注', () async {
    final doc = _doc();
    final obs = BoardObservation.build(doc: doc, area: _area);
    final region = obs.snapshot.regions.single;
    final cache = BoardAnnotationCache();

    final producer = RegionOcrProducer(
      readRgba: (_) async => Uint8List(400 * 600 * 4),
      recognizer: (rgba, w, h) async => [
        OcrLine(region.rect, '3x+6=28', 0.1), // 分数太低
        OcrLine(region.rect, 'x', 0.99), // 单字符不可靠
        OcrLine(const ui.Rect.fromLTWH(300, 300, 50, 20), 'hello', 0.9),
      ],
    );
    final added = await producer.enrich(
        image: _image(), snapshot: obs.snapshot, cache: cache);
    expect(added, 0);
    expect(cache[region], isNull);
  });

  test('同一修订号只跑一次；旧修订号结果不污染新快照', () async {
    final doc = _doc();
    final obs = BoardObservation.build(doc: doc, area: _area);
    final region = obs.snapshot.regions.single;
    final cache = BoardAnnotationCache();
    var calls = 0;

    final producer = RegionOcrProducer(
      readRgba: (_) async => Uint8List(400 * 600 * 4),
      recognizer: (rgba, w, h) async {
        calls++;
        return [OcrLine(region.rect, '3x+6=28', 0.9)];
      },
    );
    await producer.enrich(
        image: _image(), snapshot: obs.snapshot, cache: cache);
    await producer.enrich(
        image: _image(), snapshot: obs.snapshot, cache: cache);
    expect(calls, 1);

    // 直接验证写入守卫：旧 revision 的结果被丢弃。
    final other = BoardObservation.build(doc: doc, area: _area);
    cache.beginRevision(other.snapshot.revision + 1);
    final stale = RegionAnnotation(text: '旧内容', source: 'local_ocr');
    cache.putIfCurrent(other.snapshot.revision, region, stale);
    expect(cache[region], isNull);
  });

  test('超时不标记完成，下一轮还能再试', () async {
    final doc = _doc();
    final obs = BoardObservation.build(doc: doc, area: _area);
    final region = obs.snapshot.regions.single;
    final cache = BoardAnnotationCache();
    var calls = 0;

    final producer = RegionOcrProducer(
      readRgba: (_) async => Uint8List(400 * 600 * 4),
      recognizer: (rgba, w, h) async {
        calls++;
        if (calls == 1) return Completer<List<OcrLine>?>().future; // 挂住
        return [OcrLine(region.rect, '3x+6=28', 0.9)];
      },
    );
    final first = await producer.enrich(
      image: _image(),
      snapshot: obs.snapshot,
      cache: cache,
      budget: const Duration(milliseconds: 40),
    );
    expect(first, 0);
    expect(cache[region], isNull);

    final second = await producer.enrich(
      image: _image(),
      snapshot: obs.snapshot,
      cache: cache,
      budget: const Duration(seconds: 1),
    );
    expect(second, 1);
    expect(cache[region]!.text, '3x+6=28');
    expect(calls, 2);
  });

  test('CapturedBoard.rawRgba 能解码出与渲染尺寸一致的缓冲区', () async {
    final img = await BoardCapture.captureRegion(_doc(), _area);
    expect(img, isNotNull);
    final rgba = await img!.rawRgba();
    expect(rgba, isNotNull);
    expect(rgba!.length, img.pxW * img.pxH * 4);
  });
}
