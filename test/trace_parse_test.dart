import 'dart:convert';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/ocr_boxes.dart';

void main() {
  group('parseOcrBoxes', () {
    test('score 为 double / int / 缺失都不抛类型错', () {
      // 回归：旧实现 `(b['score'] ?? 0) as double` 遇到 JSON int（如 1）
      // 或缺失键会抛 TypeError，整个响应被外层 catch 吞掉 → OCR 静默不可用。
      final obj = jsonDecode('{"boxes": ['
          '{"points":[[0,0],[10,0],[10,10],[0,10]],"text":"你好","score":0.982},'
          '{"points":[[20,0],[30,0],[30,10],[20,10]],"text":"世界","score":1},'
          '{"points":[[40,0],[50,0],[50,10],[40,10]],"text":"无分"},'
          '{"points":[[60,0],[70,0],[70,10],[60,10]],"text":"整型","score":0}'
          ']}') as Map<String, dynamic>;
      final lines = parseOcrBoxes(obj);
      expect(lines.length, 4);
      expect(lines[0].score, 0.982);
      expect(lines[1].score, 1.0); // JSON int → 不炸
      expect(lines[2].score, 0.0); // 缺失 → 0
      expect(lines[3].score, 0.0); // JSON 整数 0 → 不炸
      expect(lines[0].text, '你好');
    });

    test('4 点框合成外接矩形；非 4 点跳过', () {
      final obj = jsonDecode('{"boxes": ['
          '{"points":[[5,3],[40,3],[40,20],[5,20]],"text":"a"},'
          '{"points":[[1,1],[2,2]],"text":"b"}'
          ']}') as Map<String, dynamic>;
      final lines = parseOcrBoxes(obj);
      expect(lines.length, 1);
      expect(lines[0].rect, const Rect.fromLTWH(5, 3, 35, 17));
    });

    test('非 List boxes / 非法元素 → 空结果', () {
      expect(parseOcrBoxes(<String, dynamic>{}), isEmpty);
      expect(parseOcrBoxes(<String, dynamic>{'boxes': null}), isEmpty);
      final obj = jsonDecode('{"boxes": [42, "x", {"points": "bad"}]}')
          as Map<String, dynamic>;
      expect(parseOcrBoxes(obj), isEmpty);
    });

    test('text 非字符串时按字符串兜底', () {
      final obj = jsonDecode(
          '{"boxes":[{"points":[[0,0],[1,0],[1,1],[0,1]],"text":123}]}')
          as Map<String, dynamic>;
      final lines = parseOcrBoxes(obj);
      expect(lines.single.text, '123');
    });
  });

  group('mergeOcrLines（同行相邻框合并）', () {
    test('重叠的同排框按左边界合并成一个词：N + E + EW → NEW', () {
      // 报纸+NEW 木块样张：三个框中心 y 略有高低、水平方向互相重叠。
      final merged = mergeOcrLines([
        OcrLine(const Rect.fromLTRB(81, 287, 227, 404), 'N', 1.0),
        OcrLine(const Rect.fromLTRB(209, 291, 379, 408), 'E', 0.993),
        OcrLine(const Rect.fromLTRB(329, 288, 549, 410), 'EW', 0.94),
      ]);
      expect(merged.length, 1, reason: '同一行应合成一行，不能留下重叠的第二行');
      expect(merged.single.text, 'NEW', reason: '重叠/紧挨的框是同一个词，不补空格');
      expect(merged.single.rect, const Rect.fromLTRB(81, 287, 549, 410));
      expect(merged.single.score, 0.94);
    });

    test('三个字母框互相搭边（N / E / W，W 框与已合并框没有重复字）→ NEW', () {
      final merged = mergeOcrLines([
        OcrLine(const Rect.fromLTRB(81, 287, 227, 404), 'N', 1.0),
        OcrLine(const Rect.fromLTRB(209, 291, 379, 408), 'E', 0.99),
        OcrLine(const Rect.fromLTRB(329, 288, 549, 410), 'W', 0.95),
      ]);
      expect(merged.length, 1);
      expect(merged.single.text, 'NEW', reason: 'W 框中心伸出了已合并框，是相邻的另一个字');
      expect(merged.single.rect, const Rect.fromLTRB(81, 287, 549, 410));
    });

    test('中心落在已合并框内的无重复字框当重复跳过', () {
      final merged = mergeOcrLines([
        OcrLine(const Rect.fromLTRB(0, 0, 300, 200), 'HELLO', 0.9),
        OcrLine(const Rect.fromLTRB(205, 5, 330, 195), 'HELIO', 0.7),
      ]);
      expect(merged.length, 1);
      expect(merged.single.text, 'HELLO');
    });

    test('隔开一段距离的英文框补空格，中文框不补', () {
      final en = mergeOcrLines([
        OcrLine(const Rect.fromLTRB(0, 0, 100, 40), 'Hello', 0.9),
        OcrLine(const Rect.fromLTRB(140, 2, 260, 42), 'world', 0.8),
      ]);
      expect(en.length, 1);
      expect(en.single.text, 'Hello world');
      expect(en.single.score, 0.8);

      final zh = mergeOcrLines([
        OcrLine(const Rect.fromLTRB(0, 0, 100, 40), '却写下', 0.9),
        OcrLine(const Rect.fromLTRB(140, 0, 220, 40), '了你', 0.9),
      ]);
      expect(zh.length, 1);
      expect(zh.single.text, '却写下了你');
    });

    test('紧挨着的字母框不补空格', () {
      final merged = mergeOcrLines([
        OcrLine(const Rect.fromLTRB(0, 0, 50, 40), 'N', 1.0),
        OcrLine(const Rect.fromLTRB(52, 0, 100, 40), 'EW', 0.9),
      ]);
      expect(merged.single.text, 'NEW');
    });

    test('不同行 / 间距过大不合并', () {
      final rows = mergeOcrLines([
        OcrLine(const Rect.fromLTRB(0, 0, 100, 40), '第一行', 0.9),
        OcrLine(const Rect.fromLTRB(0, 80, 100, 120), '第二行', 0.9),
        OcrLine(const Rect.fromLTRB(400, 2, 500, 40), '远处', 0.9),
      ]);
      expect(rows.map((l) => l.text).toList(), ['第一行', '远处', '第二行']);
    });
  });
}
