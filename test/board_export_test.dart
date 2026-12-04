import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/export/board_export.dart';

BoardDocument docWithStroke(double x0, double y0) {
  final d = BoardDocument();
  d.beginStroke(ui.Offset(x0, y0), .5,
      const StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7),
      simulatedPressure: true);
  d.extendStroke(ui.Offset(x0 + 300, y0 + 120), .6);
  d.extendStroke(ui.Offset(x0 + 600, y0), .4);
  d.endStroke();
  return d;
}

void main() {
  test('renderDoc：非空板 → PNG（magic 头 + 尺寸钳制）', () async {
    final png = await BoardExport.renderDoc(docWithStroke(10, 10));
    expect(png, isNotNull);
    // PNG 魔数
    expect(png!.length, greaterThan(100));
    expect(png[0], 0x89);
    expect(png[1], 0x50); // 'P'
    expect(png[2], 0x4E); // 'N'
    // 解析 IHDR 拿宽高（字节 16-23）
    final w = ByteData.sublistView(png, 16, 20).getUint32(0);
    final h = ByteData.sublistView(png, 20, 24).getUint32(0);
    expect(w, lessThanOrEqualTo(BoardExport.exportMaxSide));
    expect(h, lessThanOrEqualTo(BoardExport.exportMaxSide));
    expect(w, greaterThan(0));
  });

  test('renderDoc：含 AI 笔画（誊写内容一并导出）', () async {
    final d = BoardDocument();
    d.beginStroke(const ui.Offset(50, 50), .5,
        const StrokeStyle(color: ui.Color(0xFF9FD8E8), size: 6),
        simulatedPressure: true, author: StrokeAuthor.ai);
    d.extendStroke(const ui.Offset(300, 80), .5);
    d.endStroke();
    final png = await BoardExport.renderDoc(d);
    expect(png, isNotNull);
    expect(png!.length, greaterThan(500));
  });

  test('renderDoc：空板 → null', () async {
    expect(await BoardExport.renderDoc(BoardDocument()), isNull);
  });

  test('renderBoards：跳过空板，保留顺序', () async {
    final docs = [
      BoardDocument(), // 空
      docWithStroke(0, 0),
      BoardDocument(), // 空
      docWithStroke(100, 100),
    ];
    final pngs = await BoardExport.renderBoards(docs);
    expect(pngs.length, 2);
    for (final p in pngs) {
      expect(p[0], 0x89); // 都是 PNG
    }
  });

  test('shareImages：空列表直接 false（不触插件）', () async {
    expect(await BoardExport.shareImages(const [], const []), isFalse);
  });
}
