import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/hanzi_strokes.dart';

void main() {
  // 手工构造一份二进制：单字符 U+4E8C「二」，2 笔，每笔 3 点。
  // 格式：b'HZM1' + n u32 + 索引(cp,off,len) + 记录(strokes u8 + 每笔 npts u16 + 坐标 i16)
  ByteData build() {
    const cp = 0x4E8C;
    const recLen = 1 + 2 * (2 + 3 * 4); // ns + 2 笔 × (npts + 3 点×4 字节)
    final b = ByteData(8 + 12 + recLen);
    b.setUint8(0, 0x48);
    b.setUint8(1, 0x5A);
    b.setUint8(2, 0x4D);
    b.setUint8(3, 0x31);
    b.setUint32(4, 1, Endian.little);
    b.setUint32(8, cp, Endian.little);
    b.setUint32(12, 0, Endian.little);
    b.setUint32(16, recLen, Endian.little);
    var p = 20;
    b.setUint8(p, 2); // ns
    p += 1;
    const strokes = [
      [10, 100, 500, 10, 990, 50], // 笔 1：3 个 (x,y)
      [50, 400, 512, 100, 900, 400], // 笔 2
    ];
    for (final s in strokes) {
      b.setUint16(p, s.length ~/ 2, Endian.little);
      p += 2;
      for (var i = 0; i + 1 < s.length; i += 2) {
        b.setInt16(p, s[i], Endian.little);
        b.setInt16(p + 2, s[i + 1], Endian.little);
        p += 4;
      }
    }
    expect(p, 20 + recLen); // 写满，无越界
    return b;
  }

  group('HanziStrokes', () {
    test('命中：返回每笔点列（保序）', () {
      HanziStrokes.debugLoad(build());
      final out = HanziStrokes.strokes(0x4E8C);
      expect(out, isNotNull);
      expect(out!.length, 2);
      expect(out[0], [
        const ui.Offset(10, 100),
        const ui.Offset(500, 10),
        const ui.Offset(990, 50),
      ]);
      expect(out[1].length, 3);
      expect(out[1].first, const ui.Offset(50, 400));
      expect(out[1].last, const ui.Offset(900, 400));
    });

    test('未命中（收录外码点）返回 null', () {
      HanziStrokes.debugLoad(build());
      expect(HanziStrokes.strokes(0x41), isNull); // 'A'
      expect(HanziStrokes.strokes(0x4E8D), isNull); // 相邻未收录
    });

    test('坏 magic / 越界索引抛异常（_load 捕获后降级）', () {
      final bad = ByteData(8);
      bad.setUint8(0, 0x48);
      bad.setUint8(1, 0x5A);
      bad.setUint8(2, 0x4D);
      bad.setUint8(3, 0x32); // 错版本号
      expect(() => HanziStrokes.debugLoad(bad), throwsA(anything));

      final short = ByteData(9); // n 声称很大但索引越界
      short.setUint8(0, 0x48);
      short.setUint8(1, 0x5A);
      short.setUint8(2, 0x4D);
      short.setUint8(3, 0x31);
      short.setUint32(4, 100000, Endian.little);
      expect(() => HanziStrokes.debugLoad(short), throwsA(anything));
    });
  });
}
