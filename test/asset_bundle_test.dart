import 'dart:convert' show LineSplitter;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';

/// 资产打包冒烟：声明过的每个 asset 都必须真的能被 rootBundle 读到。
/// 这一步是防止「文件在磁盘上但没进包」——web 构建不会替你报错，
/// 只有原生端真正 load 时才炸。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const textAssets = <String, int>{
    'assets/hanzi/NOTICE.txt': 100,
    'assets/hanzi/ARPHIC-1999.txt': 100,
    'assets/hershey/NOTICE.txt': 100,
    'assets/hershey/LICENSE-MIT.txt': 100,
    'assets/japanese/NOTICE.txt': 100,
    'assets/japanese/KANJIVG-CC-BY-SA-3.0.txt': 1000,
    'assets/japanese/kanjivg_joyo.txt': 1000000,
    'assets/hangul/NOTICE.txt': 100,
    'assets/hangul/LICENSE-MIT.txt': 100,
    'assets/ocr/KOREAN-NOTICE.txt': 100,
    'assets/ocr/APACHE-2.0.txt': 1000,
    'assets/ocr/ppocr_v5_korean_keys.txt': 10000,
    'assets/ocr/ppocr_v6_keys.txt': 10000,
    'assets/doodles/index.json': 10000,
    'assets/doodles/NOTICE.txt': 100,
  };

  const binaryAssets = <String, int>{
    'assets/hanzi/medians.bin': 1000,
    'assets/models/lshdib_int8.onnx': 1000000,
    'assets/ocr/ppocr_v6_det.onnx': 1000000,
    'assets/ocr/ppocr_v6_rec.onnx': 1000000,
    'assets/ocr/ppocr_v5_korean_rec.onnx': 1000000,
    'assets/doodles/library.bin': 500000, // top12：345 类 × 12 张 ≈ 0.76MB
  };

  test('所有文本资产可加载且非空', () async {
    for (final e in textAssets.entries) {
      final s = await rootBundle.loadString(e.key);
      expect(s.length, greaterThan(e.value), reason: '${e.key} 内容异常偏小');
    }
  });

  test('所有二进制资产可加载且非空', () async {
    for (final e in binaryAssets.entries) {
      final ByteData bd = await rootBundle.load(e.key);
      expect(bd.lengthInBytes, greaterThan(e.value), reason: '${e.key} 内容异常偏小');
    }
  });

  test('字典行数与模型类数一致（韩文 11947 / 中文 18710）', () async {
    final ko =
        await rootBundle.loadString('assets/ocr/ppocr_v5_korean_keys.txt');
    final koLines = const LineSplitter().convert(ko).where((e) => e.isNotEmpty);
    expect(koLines.length, 11945);
    final zh = await rootBundle.loadString('assets/ocr/ppocr_v6_keys.txt');
    final zhLines = const LineSplitter().convert(zh).where((e) => e.isNotEmpty);
    expect(zhLines.length, 18709);
  });
}
