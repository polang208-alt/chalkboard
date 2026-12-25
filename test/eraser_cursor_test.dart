import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/engine/board_engine.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/infinite/infinite_engine.dart';
import 'package:chalkboard_mvp/infinite/infinite_view.dart';
import 'package:chalkboard_mvp/ui/board_painter.dart';
import 'package:chalkboard_mvp/ui/eraser_cursor.dart';

Future<Uint8List> _render(
  void Function(ui.Canvas canvas) draw, {
  int w = 140,
  int h = 140,
}) async {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.drawRect(const ui.Rect.fromLTWH(0, 0, 1, 1),
      ui.Paint()..color = const ui.Color(0x00000000));
  draw(c);
  final img = rec.endRecording().toImageSync(w, h);
  final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  final out = data!.buffer.asUint8List();
  img.dispose();
  return out;
}

void main() {
  test('实物板擦光标：绘制出粉色毡面与不透明实体，而不是透明圆圈', () async {
    final px = await _render(
      (c) => paintEraserCursor(c, const ui.Offset(70, 70), 22),
    );

    var opaque = 0;
    var pink = 0;
    var gray = 0;
    for (var i = 0; i < px.length; i += 4) {
      final r = px[i];
      final g = px[i + 1];
      final b = px[i + 2];
      final a = px[i + 3];
      if (a > 200) opaque++;
      if (a > 200 && r > 150 && r > g + 12 && b > 110 && r > b) pink++;
      if (a > 200 && (r - g).abs() < 18 && (g - b).abs() < 25 && r < 190) {
        gray++;
      }
    }

    expect(opaque, greaterThan(250), reason: '板擦是实体，不透明度远高于旧透明圆');
    expect(pink, greaterThan(80), reason: '应有粉色毛毡面');
    expect(gray, greaterThan(60), reason: '应有灰色背板');
  });

  test('板擦光标：半径为 0 跳过；小/大半径与无限画布缩放不抛异常', () async {
    await _render((c) => paintEraserCursor(c, const ui.Offset(70, 70), 0));
    await _render((c) => paintEraserCursor(c, const ui.Offset(70, 70), 6));
    await _render((c) => paintEraserCursor(c, const ui.Offset(70, 70), 60));
    final small = await _render(
      (c) => paintEraserCursor(c, const ui.Offset(70, 70), 8),
    );
    expect(small.any((b) => b > 0), isTrue);
  });

  test('分页 BoardPainter：板擦手势期间绘制实物板擦光标', () async {
    final engine = BoardEngine(id: 0, useRaster: false);
    addTearDown(engine.dispose);
    engine.beginStroke(
      const ui.Offset(70, 70),
      0.5,
      const StrokeStyle.eraser(),
      simulatedPressure: true,
    );
    expect(engine.eraserCursor, const ui.Offset(70, 70));

    final px = await _render((c) {
      BoardPainter(engine).paint(c, const ui.Size(140, 140));
    });
    expect(px.any((b) => b > 0), isTrue);
  });

  test('无限画布 InfiniteContentPainter：板擦光标随相机缩放绘制', () async {
    final engine = InfiniteEngine();
    addTearDown(engine.dispose);
    engine.camera.zoomAt(const ui.Offset(70, 70), 1.0);
    engine.doc.beginStroke(
      const ui.Offset(70, 70),
      0.5,
      const StrokeStyle.eraser(),
      simulatedPressure: true,
    );

    final px = await _render((c) {
      InfiniteContentPainter(engine).paint(c, const ui.Size(140, 140));
    });
    expect(px.any((b) => b > 0), isTrue);
  });
}
