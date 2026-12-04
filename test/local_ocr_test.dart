import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/local_ocr.dart';

void main() {
  group('LocalOcr CTC 解码', () {
    test('跳过 blank 与连续重复，拼字符集', () {
      final ocr = LocalOcr.instance;
      ocr.debugSetCharset(['<blank>', '你', '好', '世', '界']);
      // T=6, classes=5：blank,你,你,blank,好,blank → "你好"
      final logits = <double>[
        0.9, 0.1, 0.0, 0.0, 0.0, // t0: blank
        0.1, 0.8, 0.1, 0.0, 0.0, // t1: 你
        0.1, 0.8, 0.1, 0.0, 0.0, // t2: 你（重复，跳过）
        0.9, 0.1, 0.0, 0.0, 0.0, // t3: blank
        0.0, 0.1, 0.8, 0.1, 0.0, // t4: 好
        0.9, 0.1, 0.0, 0.0, 0.0, // t5: blank
      ];
      final (text, conf) = ocr.ctcDecode(logits, 6, 5);
      expect(text, '你好');
      expect(conf, closeTo(0.8, 0.01));
    });

    test('同字符隔 blank 不丢（CTC 双写语义）', () {
      final ocr = LocalOcr.instance;
      ocr.debugSetCharset(['<blank>', 'a', 'b']);
      // a, blank, a → "aa"（blank 分隔的同字符保留两个）
      final logits = <double>[
        0.1, 0.8, 0.1, //
        0.8, 0.1, 0.1, //
        0.1, 0.8, 0.1, //
      ];
      final (text, _) = ocr.ctcDecode(logits, 3, 3);
      expect(text, 'aa');
    });

    test('全 blank → 空文本 0 分', () {
      final ocr = LocalOcr.instance;
      ocr.debugSetCharset(['<blank>', 'x']);
      final logits = <double>[0.9, 0.1, 0.9, 0.1];
      final (text, conf) = ocr.ctcDecode(logits, 2, 2);
      expect(text, isEmpty);
      expect(conf, 0.0);
    });
  });

  group('LocalOcr DB 检测后处理', () {
    test('合成文本行 blob → 单框（含 unclip 外扩）', () {
      // 64x32 的 prob 图，一个 40x10 的高分行（模拟一条文本）
      const rw = 64, rh = 32;
      final pred = Float32List(rw * rh);
      for (var y = 11; y < 21; y++) {
        for (var x = 10; x < 50; x++) {
          pred[y * rw + x] = 0.9;
        }
      }
      // 原图同尺寸（比例 1:1）
      final boxes = LocalOcr.debugDetectBoxes(pred, rw, rh, 128, 64);
      expect(boxes.length, 1);
      final b = boxes.single;
      // unclip: area=400, perim=100, d = 400*1.6/100 = 6.4 → 外扩后映射到 2x 原图
      expect(b.$1, lessThan(20)); // x0 < 10*2
      expect(b.$3, greaterThan(100)); // x1 > 50*2
      expect(b.$2, lessThan(23)); // y0 < 11*2
      expect(b.$4, greaterThan(41)); // y1 > 21*2
    });

    test('低于阈值的 blob 被丢弃', () {
      const rw = 64, rh = 32;
      final pred = Float32List(rw * rh);
      for (var y = 11; y < 21; y++) {
        for (var x = 10; x < 50; x++) {
          pred[y * rw + x] = 0.4; // 高于 0.2 二值化但均值 < 0.45 box_thresh
        }
      }
      final boxes = LocalOcr.debugDetectBoxes(pred, rw, rh, 128, 64);
      expect(boxes, isEmpty);
    });

    test('两个 blob → 两框按位置排序', () {
      const rw = 64, rh = 64;
      final pred = Float32List(rw * rh);
      for (var y = 40; y < 48; y++) {
        for (var x = 10; x < 50; x++) {
          pred[y * rw + x] = 0.9;
        }
      }
      for (var y = 8; y < 16; y++) {
        for (var x = 12; x < 52; x++) {
          pred[y * rw + x] = 0.9;
        }
      }
      final boxes = LocalOcr.debugDetectBoxes(pred, rw, rh, 64, 64);
      expect(boxes.length, 2);
      expect(boxes.first.$2, lessThan(boxes.last.$2)); // 上行在前
    });
  });
}
