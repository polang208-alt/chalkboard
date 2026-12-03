import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/local_skeleton.dart' show buildModelTensor;

void main() {
  group('buildModelTensor（RGBA → CHW float，边缘复制补齐 32 倍数）', () {
    test('CHW 布局正确：通道分离、/255', () {
      const w = 2, h = 2;
      final rgba = Uint8List.fromList([
        255, 0, 0, 255, // (0,0) 红
        0, 255, 0, 255, // (1,0) 绿
        0, 0, 255, 255, // (0,1) 蓝
        128, 64, 32, 255, // (1,1) 灰
      ]);
      final (chw, ww, hh) = buildModelTensor(rgba, w, h);
      expect(ww, 32);
      expect(hh, 32);
      final plane = ww * hh;
      // R 平面 (0,0)=255/255=1.0, (1,0)=0
      expect(chw[0], 1.0);
      expect(chw[1], 0.0);
      // G 平面 (0,0)=0, (1,0)=1.0
      expect(chw[plane], 0.0);
      expect(chw[plane + 1], 1.0);
      // B 平面 (0,1)=1.0
      expect(chw[2 * plane + ww], closeTo(1.0, 1e-6));
      // 灰像素 (1,1)：128/255
      expect(chw[planeF(0, ww, 1, 1)], closeTo(128 / 255, 1e-6));
      expect(chw[planeF(1, ww, 1, 1)], closeTo(64 / 255, 1e-6));
      expect(chw[planeF(2, ww, 1, 1)], closeTo(32 / 255, 1e-6));
    });

    test('右边缘复制（replicate）：行尾像素向外复制', () {
      const w = 3, h = 1;
      final rgba = Uint8List.fromList([10, 0, 0, 255, 20, 0, 0, 255, 30, 0, 0, 255]);
      final (chw, ww, hh) = buildModelTensor(rgba, w, h);
      expect(ww, 32);
      expect(hh, 32);
      // R 平面行 0：x0=10/255, x1=20/255, x2=30/255, x3..31=30/255（复制 x2）
      expect(chw[0], closeTo(10 / 255, 1e-6));
      expect(chw[1], closeTo(20 / 255, 1e-6));
      expect(chw[2], closeTo(30 / 255, 1e-6));
      expect(chw[3], closeTo(30 / 255, 1e-6));
      expect(chw[31], closeTo(30 / 255, 1e-6));
    });

    test('底边缘复制：最后一行向外复制', () {
      const w = 1, h = 2;
      final rgba = Uint8List.fromList([10, 0, 0, 255, 90, 0, 0, 255]);
      final (chw, ww, hh) = buildModelTensor(rgba, w, h);
      expect(ww, 32);
      expect(hh, 32);
      // R 平面：y0=10/255, y1=90/255, y2..31=90/255（复制 y1）
      expect(chw[0], closeTo(10 / 255, 1e-6));
      expect(chw[ww], closeTo(90 / 255, 1e-6));
      expect(chw[2 * ww], closeTo(90 / 255, 1e-6));
      expect(chw[(hh - 1) * ww], closeTo(90 / 255, 1e-6));
    });

    test('已是 32 倍数的尺寸不补齐', () {
      const w = 32, h = 32;
      final rgba = Uint8List(32 * 32 * 4);
      final (chw, ww, hh) = buildModelTensor(rgba, w, h);
      expect(ww, 32);
      expect(hh, 32);
      expect(chw.length, 3 * 32 * 32);
    });
  });
}

int planeF(int c, int ww, int x, int y) => c * 32 * 32 + y * ww + x;
