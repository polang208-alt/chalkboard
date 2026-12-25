import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/engine/board_engine.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/infinite/infinite_engine.dart';
import 'package:chalkboard_mvp/infinite/infinite_view.dart';
import 'package:chalkboard_mvp/ui/board_page.dart';
import 'package:chalkboard_mvp/ui/chalk_dust.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoApp;

const _chalkStyle =
    StrokeStyle(color: Color(0xFFF6F1E4), size: 7.0, brush: BrushKind.chalk);

Stroke _stroke({StrokeStyle style = _chalkStyle, StrokeAuthor? author}) =>
    Stroke(style, [const StrokePoint(Offset(10, 10), 0.5)], true,
        author: author ?? StrokeAuthor.human);

void _extendTo(Stroke s, List<Offset> pts) {
  for (final p in pts) {
    s.points.add(StrokePoint(p, 0.5));
  }
}

Future<Uint8List> _bytes(ui.Image img) async {
  final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  final out = data!.buffer.asUint8List();
  img.dispose();
  return out;
}

void main() {
  group('粉笔屑粒子场', () {
    test('真人粉笔滑动才生成；随时间下落并淡出清理', () {
      final field = ChalkDustField(random: math.Random(3));
      final s = _stroke();
      field.sync(s, (p) => p);
      expect(field.particles, isEmpty, reason: '刚落笔还没滑动，不急着掉屑');

      _extendTo(s, [
        for (var i = 1; i <= 40; i++) Offset(10 + i * 4.0, 20),
      ]);
      field.sync(s, (p) => p);
      expect(field.particles, isNotEmpty);
      expect(field.particles.length, lessThanOrEqualTo(160));
      for (final p in field.particles) {
        expect(p.pos.dx, inInclusiveRange(5, 190));
        expect(p.pos.dy, inInclusiveRange(10, 40));
        expect(p.life, greaterThan(0.4));
        expect(p.alpha, greaterThan(0));
      }

      final first = field.particles.first;
      final y0 = first.pos.dy;
      final vy0 = first.vel.dy;
      field.update(0.05);
      expect(first.pos.dy, greaterThan(y0), reason: '粉笔屑受重力下落');
      expect(first.vel.dy, greaterThan(vy0));

      var ticks = 0;
      while (field.particles.isNotEmpty && ticks < 80) {
        field.update(0.05);
        ticks++;
      }
      expect(field.particles, isEmpty, reason: '超过寿命后自动清理');
      expect(ticks, lessThan(30), reason: '寿命约 0.45–1.0 秒');
    });

    test('板擦与 AI 执笔不产生粉笔屑', () {
      final field = ChalkDustField(random: math.Random(5));

      final eraser = Stroke(const StrokeStyle.eraser(), [
        const StrokePoint(Offset(0, 0), 0.5),
      ], true);
      field.sync(eraser, (p) => p);
      _extendTo(eraser, [for (var i = 1; i <= 20; i++) Offset(i * 6.0, 0)]);
      field.sync(eraser, (p) => p);
      expect(field.particles, isEmpty);

      final ai = _stroke(author: StrokeAuthor.ai);
      field.sync(ai, (p) => p);
      _extendTo(ai, [for (var i = 1; i <= 20; i++) Offset(i * 6.0, 0)]);
      field.sync(ai, (p) => p);
      expect(field.particles, isEmpty);

      final human = _stroke();
      field.sync(human, (p) => p);
      _extendTo(human, [
        for (var i = 1; i <= 20; i++) Offset(10 + i * 5.0, 30),
      ]);
      field.sync(human, (p) => p);
      expect(field.particles, isNotEmpty);
      final count = field.particles.length;

      // 抬笔：活跃笔画清空，但已经掉落的粉笔屑继续下落淡出。
      field.sync(null, (p) => p);
      expect(field.particles.length, count);
      expect(field.update(0.05), isTrue);
      expect(field.particles, isNotEmpty);
    });

    test('无限画布：生成位置按相机世界→屏幕映射', () {
      final field = ChalkDustField(random: math.Random(7));
      final s = _stroke();
      Offset toScreen(Offset world) => world * 2 + const Offset(100, 50);
      field.sync(s, toScreen);
      _extendTo(s, [
        for (var i = 1; i <= 30; i++) Offset(i * 3.0, 0),
      ]);
      field.sync(s, toScreen);
      expect(field.particles, isNotEmpty);
      for (final p in field.particles) {
        expect(p.pos.dx, inInclusiveRange(90, 300));
        expect(p.pos.dy, inInclusiveRange(35, 75));
      }
    });

    test('粒子数有上限，长时间快速划线不会无限累积', () {
      final field = ChalkDustField(random: math.Random(9), maxParticles: 40);
      final s = _stroke();
      field.sync(s, (p) => p);
      var x = 10.0;
      for (var round = 0; round < 30; round++) {
        _extendTo(s, [for (var i = 0; i < 10; i++) Offset(x++, 20)]);
        field.sync(s, (p) => p);
      }
      expect(field.particles.length, lessThanOrEqualTo(40));
    });
  });

  test('粉笔屑绘制器：画出可见颗粒，按寿命逐渐变淡', () async {
    final field = ChalkDustField(random: math.Random(13));
    final s = _stroke();
    field.sync(s, (p) => p);
    _extendTo(s, [
      for (var i = 1; i <= 20; i++) Offset(20 + i * 5.0, 40),
    ]);
    field.sync(s, (p) => p);
    expect(field.particles, isNotEmpty);

    Future<int> alphaSum() async {
      final rec = ui.PictureRecorder();
      final c = ui.Canvas(rec);
      c.drawRect(const ui.Rect.fromLTWH(0, 0, 1, 1),
          ui.Paint()..color = const ui.Color(0x00000000));
      final notifier = ValueNotifier<int>(0);
      ChalkDustPainter(particles: field.particles, repaint: notifier)
          .paint(c, const ui.Size(260, 160));
      final img = rec.endRecording().toImageSync(260, 160);
      final px = await _bytes(img);
      notifier.dispose();
      var sum = 0;
      for (var i = 3; i < px.length; i += 4) {
        sum += px[i];
      }
      return sum;
    }

    final before = await alphaSum();
    expect(before, greaterThan(0), reason: '粉笔屑应绘制在画布上');
    for (var i = 0; i < 8; i++) {
      field.update(0.05);
    }
    final later = await alphaSum();
    expect(later, lessThan(before), reason: '随时间淡出，不透明度之和下降');
  });

  testWidgets('分页画布：挂载粉笔屑层，书写事件驱动动画且不抛异常', (tester) async {
    final engine = BoardEngine(id: 0, useRaster: false);
    addTearDown(engine.dispose);
    await tester.pumpWidget(CupertinoApp(home: BoardPage(engine: engine)));
    await tester.pump();
    expect(find.byType(ChalkDustOverlay), findsOneWidget);

    engine.beginStroke(const Offset(60, 200), 0.5, _chalkStyle,
        simulatedPressure: true);
    await tester.pump();
    engine.extendStroke(const Offset(130, 206), 0.5);
    await tester.pump(const Duration(milliseconds: 16));
    engine.extendStroke(const Offset(190, 202), 0.5);
    await tester.pump(const Duration(milliseconds: 16));
    engine.endStroke();
    expect(engine.doc.strokes, hasLength(1));

    for (var i = 0; i < 26; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('无限画布：挂载粉笔屑层并跟随活跃笔画', (tester) async {
    final engine = InfiniteEngine();
    addTearDown(engine.dispose);
    await tester.pumpWidget(CupertinoApp(
      home: SizedBox(
        width: 320,
        height: 320,
        child: InfiniteView(engine: engine, style: _chalkStyle),
      ),
    ));
    await tester.pump();
    final overlay = tester.widget<ChalkDustOverlay>(
        find.byType(ChalkDustOverlay));
    expect(identical(overlay.engine, engine), isTrue);

    engine.doc.beginStroke(const Offset(50, 50), 0.5, _chalkStyle,
        simulatedPressure: true);
    await tester.pump();
    engine.doc.extendStroke(const Offset(120, 55), 0.5);
    await tester.pump(const Duration(milliseconds: 16));
    engine.doc.endStroke();

    for (var i = 0; i < 26; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('减弱动态效果：不启动粉笔屑动画', (tester) async {
    final engine = BoardEngine(id: 0, useRaster: false);
    addTearDown(engine.dispose);
    await tester.pumpWidget(CupertinoApp(
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: BoardPage(engine: engine),
      ),
    ));
    await tester.pump();
    engine.beginStroke(const Offset(60, 200), 0.5, _chalkStyle,
        simulatedPressure: true);
    await tester.pump();
    engine.extendStroke(const Offset(180, 206), 0.5);
    await tester.pump(const Duration(milliseconds: 16));
    engine.endStroke();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
