import 'package:chalkboard_mvp/ai/chalk_palette.dart';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/intent_executor.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
import 'package:chalkboard_mvp/ai/ai_task.dart' show TransformKind;
import 'package:chalkboard_mvp/draw/doodle_library.dart';
import 'package:chalkboard_mvp/draw/doodle_router.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DoodleRouter router;
  late DoodleLibrary lib;

  setUpAll(() async {
    router = await DoodleRouter.load();
    lib =
        DoodleLibrary.fromBytes(await rootBundle.load(DoodleLibrary.assetPath));
  });

  Future<IntentExecution> run(IntentPlan plan, {bool allowQuickDraw = true}) =>
      IntentExecutor.resolve(
        plan: plan,
        router: router,
        library: lib,
        seed: 7,
        allowQuickDraw: allowQuickDraw,
      );

  test('draw：真实笔顺笔画，落在给定区域内，AI 青色', () async {
    final e = await run(const IntentPlan(
      goal: IntentGoal.drawObject,
      understanding: 'u',
      note: 'n',
      actions: [
        IntentAction(
          kind: IntentKind.draw,
          category: 'cat',
          rect: ui.Rect.fromLTWH(100, 100, 200, 200),
        ),
      ],
    ));
    expect(e.strokes, isNotEmpty);
    expect(e.summary, ['画：猫']);
    expect(e.warnings, isEmpty);
    for (final s in e.strokes) {
      expect(s.color, IntentExecutor.aiColor);
      for (final p in s.points) {
        expect(p.dx, inInclusiveRange(100, 300));
        expect(p.dy, inInclusiveRange(100, 300));
      }
    }
  });

  test('recentSamples：同一 seed 连跑两次会换样本', () async {
    const plan = IntentPlan(
      goal: IntentGoal.drawObject,
      understanding: 'u',
      note: 'n',
      actions: [
        IntentAction(
          kind: IntentKind.draw,
          category: 'cat',
          rect: ui.Rect.fromLTWH(100, 100, 200, 200),
        ),
      ],
    );
    final recent = <String, Set<int>>{};
    List<ui.Offset> flatten(IntentExecution e) =>
        [for (final s in e.strokes) for (final p in s.points) p];

    final a = await IntentExecutor.resolve(
        plan: plan,
        router: router,
        library: lib,
        seed: 7,
        recentSamples: recent,
        allowQuickDraw: true);
    final b = await IntentExecutor.resolve(
        plan: plan,
        router: router,
        library: lib,
        seed: 7,
        recentSamples: recent,
        allowQuickDraw: true);

    expect(a.strokes, isNotEmpty);
    expect(b.strokes, isNotEmpty);
    expect(recent['cat'], hasLength(2));
    expect(flatten(b), isNot(equals(flatten(a))));
  });

  test('write：文字写成真实字形笔画，不越出矩形', () async {
    final e = await run(const IntentPlan(
      goal: IntentGoal.writeText,
      understanding: 'u',
      note: 'n',
      actions: [
        IntentAction(
          kind: IntentKind.write,
          text: '你好 Hello',
          rect: ui.Rect.fromLTWH(50, 50, 400, 120),
        ),
      ],
    ));
    expect(e.strokes, isNotEmpty);
    expect(e.skippedChars, isEmpty);
    for (final s in e.strokes) {
      for (final p in s.points) {
        expect(p.dx, inInclusiveRange(50 - 1, 450 + 1));
        expect(p.dy, inInclusiveRange(50 - 1, 170 + 1));
      }
    }
  });

  test('未收录类别 → 告警并跳过，不静默丢', () async {
    final e = await run(const IntentPlan(
      goal: IntentGoal.drawObject,
      understanding: 'u',
      note: 'n',
      actions: [
        IntentAction(
          kind: IntentKind.draw,
          category: '龙猫',
          rect: ui.Rect.fromLTWH(0, 0, 100, 100),
        ),
      ],
    ));
    expect(e.strokes, isEmpty);
    expect(e.warnings.any((w) => w.contains('龙猫')), isTrue);
    expect(e.isEmpty, isTrue);
  });

  test('装饰与移动转成既有 TransformPlan（复用 BoardTransform）', () async {
    final e = await run(const IntentPlan(
      goal: IntentGoal.drawObject,
      understanding: 'u',
      note: 'n',
      actions: [
        IntentAction(
          kind: IntentKind.box,
          rect: ui.Rect.fromLTWH(0, 0, 100, 60),
          label: '重点',
        ),
        IntentAction(
          kind: IntentKind.move,
          rect: ui.Rect.fromLTWH(0, 0, 100, 60),
          to: ui.Offset(300, 300),
        ),
        IntentAction(kind: IntentKind.divide, at: 200),
      ],
    ));
    expect(e.strokes, isEmpty);
    expect(e.transform.actions.map((a) => a.kind), [
      TransformKind.box,
      TransformKind.move,
      TransformKind.divide,
    ]);
    expect(e.summary.length, 3);
  });

  test('write 遇到未收录字符 → 告警列出字符', () async {
    final e = await run(const IntentPlan(
      goal: IntentGoal.reorganize,
      understanding: 'u',
      note: 'n',
      actions: [
        IntentAction(
          kind: IntentKind.write,
          text: 'Привет',
          rect: ui.Rect.fromLTWH(0, 0, 300, 80),
        ),
      ],
    ));
    expect(e.strokes, isEmpty);
    expect(e.warnings.any((w) => w.contains('没有字形')), isTrue);
  });

  test('不同动作可以用不同颜色；缺省回退默认 AI 色', () async {
    final e = await run(IntentPlan(
      goal: IntentGoal.writeText,
      understanding: 'u',
      note: 'n',
      actions: [
        IntentAction(
          kind: IntentKind.write,
          text: '标题',
          rect: ui.Rect.fromLTWH(50, 50, 400, 120),
          color: ChalkPalette.defaults['黄'],
          colorName: '黄',
        ),
        IntentAction(
          kind: IntentKind.write,
          text: '正文',
          rect: ui.Rect.fromLTWH(50, 200, 400, 120),
        ),
      ],
    ));
    expect(e.strokes, isNotEmpty);
    expect(e.strokes.where((s) => s.color == ChalkPalette.defaults['黄']),
        isNotEmpty,
        reason: '带颜色的动作用那个颜色');
    expect(e.strokes.where((s) => s.color == IntentExecutor.aiColor),
        isNotEmpty,
        reason: '没带颜色的动作回退默认 AI 色');
    expect(e.summary.first, contains('黄'));

    final d = await run(IntentPlan(
      goal: IntentGoal.emphasize,
      understanding: 'u',
      note: 'n',
      actions: [
        IntentAction(
          kind: IntentKind.box,
          rect: ui.Rect.fromLTWH(0, 0, 100, 60),
          color: ChalkPalette.defaults['红'],
        ),
        IntentAction(kind: IntentKind.divide, at: 200),
      ],
    ));
    expect(d.transform.actions.first.color, ChalkPalette.defaults['红']);
    expect(d.transform.actions.last.color, isNull);
  });
}
