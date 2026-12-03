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
}
