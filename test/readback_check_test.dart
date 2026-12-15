import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/board_annotations.dart';
import 'package:chalkboard_mvp/ai/board_observation.dart';
import 'package:chalkboard_mvp/ai/readback_check.dart';

BoardSnapshot _snap(Map<String, String> ocr,
    {Map<String, String> sources = const {}}) {
  final regions = <BoardRegion>[];
  final ann = <String, RegionAnnotation>{};
  var i = 0;
  for (final e in ocr.entries) {
    regions.add(BoardRegion(
      id: e.key,
      rect: Rect.fromLTWH(i * 100.0, 0, 80, 30),
      strokeIds: ['s$i'],
      strokeCount: 1,
      hasAi: false,
      order: i,
    ));
    ann[e.key] = RegionAnnotation(
      text: e.value,
      kind: 'text',
      source: sources[e.key] ?? 'local_ocr',
      confidence: 0.9,
    );
    i++;
  }
  return BoardSnapshot(
    revision: 1,
    area: const Rect.fromLTWH(0, 0, 400, 400),
    regions: regions,
    annotations: ann,
  );
}

void main() {
  test('一致：空白/标点/大小写差异不算不一致', () {
    final r = checkReadback(
      readback: '3x + 6 = 28',
      snapshot: _snap({'r1': '3x+6=28'}),
    );
    expect(r.compared, isTrue);
    expect(r.matched, isTrue);
    expect(r.warning, isNull);
  });

  test('不一致：OCR 读到算式、模型读成数字描述 → 告警', () {
    final r = checkReadback(
      readback: '两个2，2+2=4',
      snapshot: _snap({'r1': '3x+6=28'}),
    );
    expect(r.compared, isTrue);
    expect(r.matched, isFalse);
    expect(r.warning, contains('不一致'));
    expect(r.warning, contains('3x+6=28'));
  });

  test('没有 OCR 标注：静默跳过', () {
    final r = checkReadback(
      readback: '猫和房子',
      snapshot: const BoardSnapshot(
          revision: 1,
          area: Rect.fromLTWH(0, 0, 100, 100),
          regions: []),
    );
    expect(r.compared, isFalse);
    expect(r.matched, isTrue);
    expect(r.warning, isNull);
  });

  test('readback 为空：跳过（由 validateIntentPlan 处理必填）', () {
    final r = checkReadback(readback: null, snapshot: _snap({'r1': '你好'}));
    expect(r.compared, isFalse);
  });

  test('vlm_readback 标注不参与对比（自己跟自己不算）', () {
    final r = checkReadback(
      readback: '别的内容',
      snapshot: _snap({'r1': '你好'}, sources: {'r1': 'vlm_readback'}),
    );
    expect(r.compared, isFalse);
  });

  test('targets 限定对比范围：只核对目标区域', () {
    final snap = _snap({'r1': '3x+6=28', 'r2': '完全不同的另一段'});
    final r = checkReadback(
      readback: '3x + 6 = 28',
      snapshot: snap,
      targets: [const Rect.fromLTWH(0, 0, 80, 30)], // 只框 r1
    );
    expect(r.matched, isTrue);
  });

  test('中文覆盖：部分漏读低于阈值则告警', () {
    final r = checkReadback(
      readback: '今天天气',
      snapshot: _snap({'r1': '今天天气很好适合出去玩'}),
    );
    expect(r.matched, isFalse);
    expect(r.warning, contains('不一致'));
  });
}
