import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/camera.dart';

void main() {
  group('CanvasCamera', () {
    test('世界↔屏幕往返一致', () {
      final c = CanvasCamera();
      c.panBy(const Offset(100, 50));
      c.zoomAt(const Offset(200, 300), 2.0);
      final w = const Offset(123, 456);
      final s = c.toScreen(w);
      expect((c.toWorld(s) - w).distance, lessThan(0.001));
    });

    test('zoomAt 锚点下的世界坐标不动', () {
      final c = CanvasCamera();
      final anchor = const Offset(200, 300);
      final before = c.toWorld(anchor);
      c.zoomAt(anchor, 3.2);
      expect((c.toWorld(anchor) - before).distance, lessThan(0.001));
    });

    test('缩放钳制在 [0.15, 6]', () {
      final c = CanvasCamera();
      c.zoomAt(Offset.zero, 100);
      expect(c.scale, 6.0);
      c.zoomAt(Offset.zero, 0.001);
      expect(c.scale, 0.15);
    });

    test('fit 把内容居中到视口', () {
      final c = CanvasCamera();
      c.fit(const Rect.fromLTWH(-200, -100, 400, 300), const Size(393, 852));
      final center = c.toWorld(const Offset(196.5, 426));
      expect((center - const Offset(0, 50)).distance, lessThan(1.5));
    });

    test('visibleWorld 与往返一致', () {
      final c = CanvasCamera();
      c.panBy(const Offset(-80, 120));
      c.zoomAt(const Offset(50, 50), 0.5);
      final vw = c.visibleWorld(const Size(393, 852));
      expect(vw.topLeft, c.toWorld(const Offset(0, 0)));
      expect(vw.bottomRight, c.toWorld(const Offset(393, 852)));
    });

    test('restore：恢复持久化相机（scale 钓制，pan 不动）', () {
      final c = CanvasCamera();
      c.restore(const Offset(-1234.5, 678.9), 0.375);
      expect(c.pan, const Offset(-1234.5, 678.9));
      expect(c.scale, 0.375);

      // 超域 scale 钓到边界
      c.restore(Offset.zero, 99);
      expect(c.scale, CanvasCamera.maxScale);
      c.restore(Offset.zero, 0.001);
      expect(c.scale, CanvasCamera.minScale);

      // 恢复后往返映射仍成立
      final w = c.toWorld(const Offset(196.5, 426));
      expect(c.toScreen(w), const Offset(196.5, 426));
    });
  });
}
