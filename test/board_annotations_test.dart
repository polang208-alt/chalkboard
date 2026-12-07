import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/board_annotations.dart';
import 'package:chalkboard_mvp/ai/board_observation.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';

void main() {
  const area = ui.Rect.fromLTWH(0, 0, 400, 600);
  final doc = BoardDocument()
    ..beginStroke(const ui.Offset(10, 10), .5,
        const StrokeStyle(color: ui.Color(0xFFFFFFFF), size: 4),
        simulatedPressure: false)
    ..extendStroke(const ui.Offset(60, 10), .5)
    ..endStroke();

  test('标注按 revision 缓存；文档一变立刻失效', () {
    final cache = BoardAnnotationCache();
    final obs = BoardObservation.build(doc: doc, area: area, annotations: cache);
    final r = obs.snapshot.regions.single;
    cache.put(r, const RegionAnnotation(text: '3x+6=28', source: 'local_ocr'));
    expect(cache[r]?.text, '3x+6=28');
    expect(cache.snapshot(doc.revision)[r.id]?.text, '3x+6=28');

    // 新 revision → 旧标注不能串到新区域。
    cache.beginRevision(doc.revision + 1);
    expect(cache[r], isNull);
  });

  test('快照 prompt 摘要包含标注文本', () {
    final cache = BoardAnnotationCache();
    final obs = BoardObservation.build(doc: doc, area: area, annotations: cache);
    final r = obs.snapshot.regions.single;
    cache.put(r, const RegionAnnotation(latex: '3x+6=28', source: 'vlm'));
    final again =
        BoardObservation.build(doc: doc, area: area, annotations: cache);
    expect(again.snapshot.annotationSummary.contains('3x+6=28'), isTrue);
  });

  test('regionAt 选交集最大的区域（裁剪用真实笔画区域）', () {
    final obs = BoardObservation.build(doc: doc, area: area);
    final r = obs.snapshot.regions.single;
    expect(obs.snapshot.regionAt(r.rect)?.id, r.id);
    expect(obs.snapshot.regionAt(const ui.Rect.fromLTWH(300, 300, 10, 10)), isNull);
  });

  test('annotationSummary 只输出当前快照里的区域（跨板缓存不串）', () {
    final obs = BoardObservation.build(doc: doc, area: area);
    final r = obs.snapshot.regions.single;
    final snap = BoardSnapshot(
      revision: obs.snapshot.revision,
      area: area,
      regions: obs.snapshot.regions,
      annotations: {
        r.id: const RegionAnnotation(text: '当前这块', source: 'local_ocr'),
        'r-stale': const RegionAnnotation(text: '上一块板', source: 'local_ocr'),
      },
    );
    expect(snap.annotationSummary.contains('当前这块'), isTrue);
    expect(snap.annotationSummary.contains('上一块板'), isFalse);
  });
}
