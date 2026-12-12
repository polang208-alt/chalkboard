import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/board_capture.dart';
import 'package:chalkboard_mvp/ai/board_observation.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';

void main() {
  const area = ui.Rect.fromLTWH(0, 0, 400, 600);

  BoardDocument docWith(List<List<ui.Offset>> strokes,
      {StrokeAuthor author = StrokeAuthor.human}) {
    final doc = BoardDocument();
    for (final pts in strokes) {
      doc.beginStroke(pts.first, 0.5,
          const StrokeStyle(color: ui.Color(0xFFFFFFFF), size: 3),
          simulatedPressure: false, author: author);
      for (final p in pts.skip(1)) {
        doc.extendStroke(p, 0.5);
      }
      doc.endStroke();
    }
    return doc;
  }

  test('空板：摘要说明是空的', () {
    final obs = BoardObservation.build(doc: BoardDocument(), area: area);
    expect(obs.summary.contains('空的'), isTrue);
    expect(obs.area, area);
  });

  test('相近笔画归为一簇，写出笔数与作者', () {
    final doc = docWith([
      [const ui.Offset(10, 10), const ui.Offset(60, 10)],
      [const ui.Offset(12, 14), const ui.Offset(58, 16)],
      [const ui.Offset(300, 500), const ui.Offset(350, 520)],
    ]);
    final obs = BoardObservation.build(doc: doc, area: area);
    expect(obs.summary.contains('内容簇 1'), isTrue);
    expect(obs.summary.contains('内容簇 2'), isTrue);
    expect(obs.summary.contains('2 笔'), isTrue);
    expect(obs.summary.contains('1 笔'), isTrue);
    expect(obs.summary.contains('用户'), isTrue);
  });

  test('AI 自己的笔迹进摘要并标成「你上一轮画的」（再次长按能在其上继续画）', () {
    final doc = docWith([
      [const ui.Offset(10, 10), const ui.Offset(60, 10)],
    ], author: StrokeAuthor.ai);
    final obs = BoardObservation.build(doc: doc, area: area);
    expect(obs.summary.contains('内容簇 1'), isTrue);
    expect(obs.summary.contains('你上一轮画的'), isTrue);
    expect(obs.summary.contains('空的'), isFalse);
    expect(obs.snapshot.regions.single.hasAi, isTrue);
    expect(obs.snapshot.regions.single.hasHuman, isFalse);
    expect(obs.snapshot.toJson()['regions'][0]['author'], 'ai');
  });

  test('用户与 AI 的笔迹混在一簇：标成「用户 + 你上一轮画的」', () {
    final doc = docWith([
      [const ui.Offset(10, 10), const ui.Offset(60, 10)],
    ]);
    doc.beginStroke(const ui.Offset(12, 14), 0.5,
        const StrokeStyle(color: ui.Color(0xFFFFFFFF), size: 3),
        simulatedPressure: false, author: StrokeAuthor.ai);
    doc.extendStroke(const ui.Offset(58, 16), 0.5);
    doc.endStroke();
    final obs = BoardObservation.build(doc: doc, area: area);
    expect(obs.snapshot.regions, hasLength(1));
    expect(obs.summary.contains('用户 + 你上一轮画的'), isTrue);
    expect(obs.snapshot.toJson()['regions'][0]['author'], 'mixed');
  });

  test('擦除轨迹单列为「已擦除区域」，并提醒不要复原', () {
    final doc = docWith([
      [const ui.Offset(10, 10), const ui.Offset(60, 10)],
    ]);
    doc.beginStroke(const ui.Offset(35, -40), 0.5,
        const StrokeStyle(color: ui.Color(0x00000000), size: 20, eraser: true),
        simulatedPressure: false);
    doc.extendStroke(const ui.Offset(35, 60), 0.5);
    doc.endStroke();

    final obs = BoardObservation.build(doc: doc, area: area);
    expect(obs.summary.contains('已擦除'), isTrue);
    expect(obs.summary.contains('不要主动复原'), isTrue);
    // 擦掉后内容簇为空，但摘要仍然不能只说"空"
    expect(obs.summary.contains('空的'), isTrue);
    expect(obs.summary.contains('已擦除'), isTrue);
  });

  test('区域 id 稳定：同一组笔画重建不变；成员变化才变', () {
    final doc = docWith([
      [const ui.Offset(10, 10), const ui.Offset(60, 10)],
      [const ui.Offset(12, 14), const ui.Offset(58, 16)],
    ]);
    final a = BoardObservation.build(doc: doc, area: area);
    final b = BoardObservation.build(doc: doc, area: area);
    expect(a.snapshot.regions, hasLength(1));
    expect(a.snapshot.regions.single.id, b.snapshot.regions.single.id);
    expect(a.summary.contains(a.snapshot.regions.single.id), isTrue);

    // 新增一笔归入同一簇 → 成员集合变了，id 必须变（缓存不会串）。
    doc.beginStroke(const ui.Offset(14, 20), 0.5,
        const StrokeStyle(color: ui.Color(0xFFFFFFFF), size: 3),
        simulatedPressure: false);
    doc.extendStroke(const ui.Offset(56, 22), 0.5);
    doc.endStroke();
    final c = BoardObservation.build(doc: doc, area: area);
    expect(c.snapshot.regions.single.id,
        isNot(a.snapshot.regions.single.id));
  });

  test('快照带修订号，且与文档一致', () {
    final doc = docWith([
      [const ui.Offset(10, 10), const ui.Offset(60, 10)],
    ]);
    final obs = BoardObservation.build(doc: doc, area: area);
    expect(obs.snapshot.revision, doc.revision);
    expect(obs.snapshot.regions.single.strokeIds, isNotEmpty);
    expect(obs.snapshot.toJson()['rev'], doc.revision);
  });

  test('有截图时摘要坐标换成截图像素坐标', () {
    final doc = docWith([
      [const ui.Offset(0, 0), const ui.Offset(200, 100)],
    ]);
    const img = CapturedBoard(
      base64Png: '',
      worldRect: ui.Rect.fromLTWH(0, 0, 400, 600),
      pxW: 800,
      pxH: 1200,
    );
    final obs = BoardObservation.build(doc: doc, area: area, image: img);
    expect(obs.summary.contains('截图像素'), isTrue);
    // 世界宽约 200 → 像素约 400（2 倍）；用正则取宽高做区间断言。
    final m = RegExp(r'\[(\d+),(\d+),(\d+),(\d+)\]').firstMatch(obs.summary);
    expect(m, isNotNull);
    expect(int.parse(m!.group(3)!), inInclusiveRange(380, 430));
  });

  test('簇数超上限会截断并说明', () {
    final strokes = <List<ui.Offset>>[
      for (var i = 0; i < 30; i++)
        [
          ui.Offset(10.0 + (i % 6) * 60, 10.0 + (i ~/ 6) * 100),
          ui.Offset(14.0 + (i % 6) * 60, 14.0 + (i ~/ 6) * 100),
        ],
    ];
    final obs = BoardObservation.build(
        doc: docWith(strokes), area: area, maxClusters: 5);
    expect(obs.summary.contains('未列出'), isTrue);
  });

  test('摘要与落笔区域是同一个矩形（坐标系统一）', () {
    final obs = BoardObservation.build(doc: BoardDocument(), area: area);
    expect(obs.area, area);
    expect(obs.image, isNull);
  });
}
