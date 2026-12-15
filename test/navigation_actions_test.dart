import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/intent_executor.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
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

  test('解析视图动作：switch_board / add_board / focus_region / fit_board', () {
    final plan = parseIntentPlan('''
      {"goal":"navigate","understanding":"切到第 2 块并聚焦",
       "note":"n",
       "actions":[
         {"type":"switch_board","index":1},
         {"type":"add_board"},
         {"type":"focus_region","rect":[10,20,300,200]},
         {"type":"fit_board"}
       ]}''', null);
    expect(plan.goal, IntentGoal.navigate);
    expect(plan.actions.map((a) => a.kind).toList(), [
      IntentKind.switchBoard,
      IntentKind.addBoard,
      IntentKind.focusRegion,
      IntentKind.fitBoard,
    ]);
    expect(plan.actions[0].board, 1);
    expect(plan.actions[2].rect, const ui.Rect.fromLTWH(10, 20, 300, 200));
  });

  test('navigate 目标不允许 write 动作', () {
    final plan = parseIntentPlan('''
      {"goal":"navigate","understanding":"u","note":"n",
       "actions":[{"type":"write","text":"hi","rect":[0,0,100,50]}]}''', null);
    expect(validateIntentPlan(plan), isNotNull);
  });

  test('switch_board 缺 index：跳过并告警', () {
    final plan = parseIntentPlan('''
      {"goal":"navigate","understanding":"u","note":"n",
       "actions":[{"type":"switch_board"}]}''', null);
    expect(plan.actions, isEmpty);
    expect(plan.warnings.any((w) => w.contains('index')), isTrue);
  });

  test('focus_region 缺有效区域：跳过并告警', () {
    final plan = parseIntentPlan('''
      {"goal":"navigate","understanding":"u","note":"n",
       "actions":[{"type":"focus_region","rect":[0,0,2,2]}]}''', null);
    expect(plan.actions, isEmpty);
    expect(plan.warnings.any((w) => w.contains('聚焦')), isTrue);
  });

  test('IntentExecutor 把视图动作放入 navigation 并保留顺序', () async {
    final e = await IntentExecutor.resolve(
      plan: const IntentPlan(
        goal: IntentGoal.navigate,
        understanding: 'u',
        note: 'n',
        actions: [
          IntentAction(kind: IntentKind.switchBoard, board: 1),
          IntentAction(kind: IntentKind.fitBoard),
        ],
      ),
      router: router,
      library: lib,
      seed: 7,
    );
    expect(e.strokes, isEmpty);
    expect(e.navigation.map((a) => a.kind).toList(),
        [IntentKind.switchBoard, IntentKind.fitBoard]);
    expect(e.summary, ['切到第 2 块', '适配画面']);
    expect(e.isEmpty, isFalse);
  });

  test('增强目标允许视图动作', () {
    final plan = parseIntentPlan('''
      {"goal":"enhance","readback":"x","understanding":"u","note":"n",
       "actions":[{"type":"switch_board","index":0}]}''', null);
    expect(validateIntentPlan(plan), isNull);
  });

  test('switch_board 也接受字符串 index（模型常把数字写成字符串）', () {
    final plan = parseIntentPlan('''
      {"goal":"navigate","understanding":"u","note":"n",
       "actions":[{"type":"switch_board","index":"1"}]}''', null);
    expect(plan.actions.single.kind, IntentKind.switchBoard);
    expect(plan.actions.single.board, 1);
  });

  test('提示词包含视图导航与 draw_svg 说明（此前漏掉过）', () {
    final p = intentSystemPrompt(
      userText: '切到第 2 块板',
      categories: const [('cat', '猫')],
    );
    expect(p, contains('navigate'));
    expect(p, contains('switch_board'));
    expect(p, contains('focus_region'));
    expect(p, contains('done'));
    expect(p, contains('index 从 0 开始'));
    expect(p, contains('draw_svg'));
    expect(p, contains('A/a 弧线已支持'));
    expect(p, contains('actions 字段始终是数组'));
    expect(p, contains('绝对不要**用 write / draw_svg 去代替'));
  });

  test('本地粗分类：切板/聚焦类话术猜为 navigate', () {
    expect(localGoalGuess('切到第 2 块板'), IntentGoal.navigate);
    expect(localGoalGuess('放大画面'), IntentGoal.navigate);
    expect(localGoalGuess('新建一块板'), IntentGoal.navigate);
  });
}
