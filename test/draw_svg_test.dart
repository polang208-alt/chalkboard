import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/intent_executor.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
import 'package:chalkboard_mvp/draw/doodle_library.dart';
import 'package:chalkboard_mvp/draw/doodle_router.dart';
import 'package:chalkboard_mvp/trace/svg_sketch.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DoodleRouter router;
  late DoodleLibrary lib;

  setUpAll(() async {
    router = await DoodleRouter.load();
    lib =
        DoodleLibrary.fromBytes(await rootBundle.load(DoodleLibrary.assetPath));
  });

  group('SvgSketch', () {
    test('简单折线 + 闭合：落在目标框内，压感与点数等长', () {
      final r = SvgSketch.toSpecs(
        'M 0 100 L 50 0 L 100 100 Z',
        target: const ui.Rect.fromLTWH(100, 100, 200, 200),
        color: const ui.Color(0xFFEBD65A),
        strokeSize: 3,
      );
      expect(r.isEmpty, isFalse);
      expect(r.strokes, isNotEmpty);
      expect(r.bounds.left, greaterThanOrEqualTo(100 - 0.01));
      expect(r.bounds.right, lessThanOrEqualTo(300 + 0.01));
      expect(r.bounds.top, greaterThanOrEqualTo(100 - 0.01));
      expect(r.bounds.bottom, lessThanOrEqualTo(300 + 0.01));
      for (final s in r.strokes) {
        expect(s.color, const ui.Color(0xFFEBD65A));
        expect(s.size, 3);
        expect(s.pressures!.length, s.points.length);
        expect(s.pressures!.every((p) => p >= 0.05 && p <= 1.0), isTrue);
      }
    });

    test('等比适配：宽矩形目标不拉伸，内容居中', () {
      final r = SvgSketch.toSpecs(
        'M 0 0 L 100 0 L 100 50 L 0 50 Z',
        target: const ui.Rect.fromLTWH(0, 0, 300, 300),
        color: const ui.Color(0xFFFFFFFF),
        strokeSize: 2.5,
      );
      // 源 100x50 → 等比缩放到 300x150 居中（top=75, bottom=225）。
      expect(r.bounds.width, closeTo(300, 0.5));
      expect(r.bounds.height, closeTo(150, 0.5));
      expect(r.bounds.center.dy, closeTo(150, 0.5));
    });

    test('坏语法 / 空串：返回空 + 警告，不抛异常', () {
      final a = SvgSketch.toSpecs(
        '',
        target: const ui.Rect.fromLTWH(0, 0, 100, 100),
        color: const ui.Color(0xFF000000),
        strokeSize: 3,
      );
      expect(a.isEmpty, isTrue);
      expect(a.warnings, isNotEmpty);

      final b = SvgSketch.toSpecs(
        'M ...',
        target: const ui.Rect.fromLTWH(0, 0, 100, 100),
        color: const ui.Color(0xFF000000),
        strokeSize: 3,
      );
      expect(b.isEmpty, isTrue);
      expect(b.warnings, isNotEmpty);
    });

    test('完整 <svg> 片段也能取出 d', () {
      final r = SvgSketch.toSpecs(
        '<svg><path d="M 0 0 L 100 100"/></svg>',
        target: const ui.Rect.fromLTWH(0, 0, 100, 100),
        color: const ui.Color(0xFF000000),
        strokeSize: 3,
      );
      expect(r.isEmpty, isFalse);
    });

    test('超长路径拒绝并告警', () {
      final long = 'M 0 0 L 100 100 ${'L 50 50 ' * 2000}';
      final r = SvgSketch.toSpecs(
        long,
        target: const ui.Rect.fromLTWH(0, 0, 100, 100),
        color: const ui.Color(0xFF000000),
        strokeSize: 3,
      );
      expect(r.warnings.any((w) => w.contains('拒绝')), isTrue);
    });
  });

  group('IntentPlan draw_svg', () {
    test('解析 draw_svg：保留 svg / rect / label / color', () {
      final plan = parseIntentPlan('''
          {"goal":"draw_object","understanding":"画山",
           "actions":[{"type":"draw_svg","svg":"M 0 100 L 50 0 L 100 100 Z",
                       "rect":[10,20,200,200],"label":"山","color":"黄"}],
           "note":"n"}''', null);
      expect(plan.goal, IntentGoal.drawObject);
      expect(plan.actions.single.kind, IntentKind.drawSvg);
      expect(plan.actions.single.svg, contains('M 0 100'));
      expect(plan.actions.single.label, '山');
      expect(plan.actions.single.rect, const ui.Rect.fromLTWH(10, 20, 200, 200));
    });

    test('缺少 svg 路径：跳过并告警', () {
      final plan = parseIntentPlan('''
          {"goal":"draw_object","understanding":"u","note":"n",
           "actions":[{"type":"draw_svg","rect":[10,20,200,200]}]}''', null);
      expect(plan.actions, isEmpty);
      expect(plan.warnings.any((w) => w.contains('svg')), isTrue);
    });
  });

  group('IntentExecutor draw_svg', () {
    test('画出来：笔画落在目标区域内，用指定颜色', () async {
      final e = await IntentExecutor.resolve(
        plan: const IntentPlan(
          goal: IntentGoal.drawObject,
          understanding: 'u',
          note: 'n',
          actions: [
            IntentAction(
              kind: IntentKind.drawSvg,
              rect: ui.Rect.fromLTWH(100, 100, 200, 200),
              svg: 'M 0 100 L 50 0 L 100 100 Z',
              label: '山',
              color: ui.Color(0xFFEBD65A),
            ),
          ],
        ),
        router: router,
        library: lib,
        seed: 7,
      );
      expect(e.strokes, isNotEmpty);
      expect(e.summary, ['画：山']);
      expect(e.warnings, isEmpty);
      for (final s in e.strokes) {
        expect(s.color, const ui.Color(0xFFEBD65A));
        for (final p in s.points) {
          expect(p.dx, inInclusiveRange(100, 300));
          expect(p.dy, inInclusiveRange(100, 300));
        }
      }
    });

    test('模型输出 draw（Quick Draw）：AI 主路径跳过并告警', () async {
      final e = await IntentExecutor.resolve(
        plan: const IntentPlan(
          goal: IntentGoal.drawObject,
          understanding: 'u',
          note: 'n',
          actions: [
            IntentAction(
              kind: IntentKind.draw,
              category: 'cat',
              rect: ui.Rect.fromLTWH(0, 0, 200, 200),
            ),
          ],
        ),
        router: router,
        library: lib,
        seed: 7,
      );
      expect(e.strokes, isEmpty);
      expect(e.warnings.any((w) => w.contains('Quick Draw')), isTrue);
    });

    test('本地兜底 allowQuickDraw: true 仍可画', () async {
      final e = await IntentExecutor.resolve(
        plan: const IntentPlan(
          goal: IntentGoal.drawObject,
          understanding: 'u',
          note: 'n',
          actions: [
            IntentAction(
              kind: IntentKind.draw,
              category: 'cat',
              rect: ui.Rect.fromLTWH(0, 0, 200, 200),
            ),
          ],
        ),
        router: router,
        library: lib,
        seed: 7,
        allowQuickDraw: true,
      );
      expect(e.strokes, isNotEmpty);
    });
  });
}
