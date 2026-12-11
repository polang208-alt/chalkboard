import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/engine/stroke_renderer.dart';

// 注意：这里用 test() 而不是 testWidgets()——toImageSync / toByteData 是引擎的
// 真实异步，在 testWidgets 的假异步里会让测试收不了尾。

Stroke _line({
  BrushKind brush = BrushKind.chalk,
  double pressure = 0.6,
  double size = 10,
  bool simulated = false,
}) {
  final pts = <StrokePoint>[
    for (var i = 0; i <= 40; i++)
      StrokePoint(
        ui.Offset(20 + i * 5.0, 60 + 12 * math.sin(i / 6)),
        pressure,
      ),
  ];
  return Stroke(
    StrokeStyle(color: const ui.Color(0xFFF6F1E4), size: size, brush: brush),
    pts,
    simulated,
  );
}

Future<Uint8List> _bytes(ui.Image img) async {
  final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  final out = data!.buffer.asUint8List();
  img.dispose();
  return out;
}

/// 用真实渲染管线把一条笔画画进 240x120 的位图，返回 RGBA 字节。
Future<Uint8List> _render(Stroke s,
    {bool complete = true, int w = 240, int h = 120}) async {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  // 空 picture 在部分后端会抛「not recording」，补一个透明 no-op。
  c.drawRect(const ui.Rect.fromLTWH(0, 0, 1, 1),
      ui.Paint()..color = const ui.Color(0x00000000));
  StrokeRenderer.paintStroke(c, s, complete: complete);
  return _bytes(rec.endRecording().toImageSync(w, h));
}

/// alpha 通道之和（越实越大）。
int _alphaSum(Uint8List px) {
  var sum = 0;
  for (var i = 3; i < px.length; i += 4) {
    sum += px[i];
  }
  return sum;
}

/// 有内容的像素数（alpha > 0）。
int _opaqueCount(Uint8List px) {
  var n = 0;
  for (var i = 3; i < px.length; i += 4) {
    if (px[i] > 0) n++;
  }
  return n;
}

/// 两张图不同的字节数（0 = 像素完全一致）。
int _diffCount(Uint8List a, Uint8List b) {
  var n = 0;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) n++;
  }
  return n;
}

void main() {
  group('粉笔感渲染器', () {
    test('与经典粉笔都画得出内容，且两者不同', () async {
      final classic = await _render(_line());
      final dry = await _render(_line(brush: BrushKind.chalkDry));
      expect(_opaqueCount(classic), greaterThan(500));
      expect(_opaqueCount(dry), greaterThan(500));
      expect(_diffCount(classic, dry), greaterThan(0));
    });

    test('同一条笔画画两次像素完全一致（纯函数、无隐藏状态）', () async {
      final a = await _render(_line(brush: BrushKind.chalkDry));
      final b = await _render(_line(brush: BrushKind.chalkDry));
      expect(_diffCount(a, b), 0);
    });

    test('重压比轻压更实', () async {
      final light =
          await _render(_line(brush: BrushKind.chalkDry, pressure: 0.15));
      final heavy =
          await _render(_line(brush: BrushKind.chalkDry, pressure: 0.95));
      expect(_alphaSum(heavy), greaterThan(_alphaSum(light)));
    });

    test('书写中（未完成）也能画', () async {
      final live =
          await _render(_line(brush: BrushKind.chalkDry), complete: false);
      expect(_opaqueCount(live), greaterThan(500));
    });

    test('模拟压感（手指 / 鼠标）也能画', () async {
      final px =
          await _render(_line(brush: BrushKind.chalkDry, simulated: true));
      expect(_opaqueCount(px), greaterThan(500));
    });

    test('单点：两种笔刷都画出一个点', () async {
      for (final b in BrushKind.values) {
        final s = Stroke(
          StrokeStyle(color: const ui.Color(0xFFF6F1E4), size: 12, brush: b),
          [const StrokePoint(ui.Offset(60, 60), 0.5)],
          false,
        );
        expect(_opaqueCount(await _render(s)), greaterThan(20), reason: b.id);
      }
    });

    test('板擦不画任何东西', () async {
      final s = Stroke(
        const StrokeStyle.eraser(),
        [
          const StrokePoint(ui.Offset(20, 60), 0.5),
          const StrokePoint(ui.Offset(200, 60), 0.5),
        ],
        false,
      );
      expect(_opaqueCount(await _render(s)), 0);
    });

    test('孔隙贴图按世界坐标平铺：画布平移后内容跟着世界走', () async {
      final s = _line(brush: BrushKind.chalkDry, size: 8);
      final a = await _render(s);

      final rec = ui.PictureRecorder();
      final c = ui.Canvas(rec);
      c.drawRect(const ui.Rect.fromLTWH(0, 0, 1, 1),
          ui.Paint()..color = const ui.Color(0x00000000));
      c.translate(16, 0);
      StrokeRenderer.paintStroke(c, s, complete: true);
      final b = await _bytes(rec.endRecording().toImageSync(240, 120));

      // 第二张图第 y 行、x≥16 的像素应等于第一张图同一行 x-16 的像素。
      var compared = 0;
      var diff = 0;
      for (var y = 0; y < 120; y++) {
        for (var x = 16; x < 240; x++) {
          final i = (y * 240 + x) * 4;
          final j = (y * 240 + (x - 16)) * 4;
          compared++;
          if (a[j] != b[i] ||
              a[j + 1] != b[i + 1] ||
              a[j + 2] != b[i + 2] ||
              a[j + 3] != b[i + 3]) {
            diff++;
          }
        }
      }
      expect(compared, greaterThan(1000));
      // 允许极少量边缘抗锯齿差异（两条曲线的光栅化不保证逐位一致）；
      // 如果纹理跟着画布滑动，孔隙位置会整体错开，差异会是成千上万像素。
      expect(diff, lessThan(compared ~/ 200),
          reason: '纹理不随画布平移而滑动（模式1/2 像素一致的前提）');
    });
  });

  group('笔刷种类', () {
    test('id 解析：缺省 / 未知 → 经典粉笔', () {
      expect(BrushKind.fromId(null), BrushKind.chalk);
      expect(BrushKind.fromId('nope'), BrushKind.chalk);
      expect(BrushKind.fromId('chalk'), BrushKind.chalk);
      expect(BrushKind.fromId('chalk_dry'), BrushKind.chalkDry);
    });

    test('默认笔刷是经典粉笔（旧数据口径）', () {
      const s = StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7);
      expect(s.brush, BrushKind.chalk);
      expect(const StrokeStyle.eraser().brush, BrushKind.chalk);
    });
  });
}
