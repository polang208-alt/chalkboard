import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_task.dart' show TransformPlan;
import 'package:chalkboard_mvp/ai/intent_executor.dart';
import 'package:chalkboard_mvp/ai/intent_loop.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
import 'package:chalkboard_mvp/ui/controllers/ai_intent_controller.dart';

IntentOutcome _outcome() => const IntentOutcome(
      goal: IntentGoal.navigate,
      understanding: '切视图',
      note: 'n',
      summary: ['适配画面'],
      warnings: [],
      execution: IntentExecution(
        strokes: [],
        transform: TransformPlan(understanding: 'u', actions: [], note: 'n'),
        warnings: [],
        summary: [],
        navigation: [IntentAction(kind: IntentKind.fitBoard)],
      ),
    );

IntentOutcome _done() => const IntentOutcome(
      goal: IntentGoal.done,
      understanding: '完成',
      note: 'n',
      summary: [],
      warnings: [],
      execution: IntentExecution(
        strokes: [],
        transform: TransformPlan(understanding: 'u', actions: [], note: 'n'),
        warnings: [],
        summary: [],
      ),
    );

void main() {
  test('规划/落笔/取消状态转移', () {
    final c = AiIntentController();
    expect(c.busy, isFalse);
    c.beginPlanning();
    expect(c.busy, isTrue);
    expect(c.cancelRequested, isFalse);
    c.requestCancel();
    expect(c.cancelRequested, isTrue);
    c.endPlanning();
    expect(c.planning, isFalse);

    c.beginWriting();
    expect(c.busy, isTrue);
    c.endWriting();
    expect(c.busy, isFalse);
    c.clear();
    // clear = 强制终止：先 requestCancel，不能把取消位复位（运行中的循环会继续）
    expect(c.cancelRequested, isTrue);
    // 下一轮开场才清掉
    c.beginPlanning();
    expect(c.cancelRequested, isFalse);
  });

  test('新一轮规划会清掉上一轮取消标记', () {
    final c = AiIntentController()..requestCancel();
    expect(c.cancelRequested, isTrue);
    c.beginPlanning();
    expect(c.cancelRequested, isFalse);
  });

  test('clear() 运行中：正在 await 的规划结果被丢弃，不落笔且不复位忙状态', () async {
    final c = AiIntentController();
    final gate = Completer<IntentOutcome>();
    var committed = 0;
    final f = c.run(
      '画猫',
      plan: (_) => gate.future,
      commit: (_) async => committed++,
      trace: (_, __) {},
    );
    await Future<void>.delayed(Duration.zero);
    expect(c.busy, isTrue);
    c.clear();
    expect(c.busy, isFalse);
    expect(c.cancelRequested, isTrue, reason: 'clear 后取消位保持');
    gate.complete(_outcome());
    await f;
    expect(committed, 0, reason: 'clear 之后迟到的规划结果不得落笔');
    expect(c.busy, isFalse);
    expect(c.cancelRequested, isTrue);
  });

  test('clear() 后旧循环不再继续规划/提交，新 run 可正常开始', () async {
    final c = AiIntentController();
    final gate = Completer<IntentOutcome>();
    var plans = 0;
    final f1 = c.runLoop(
      '整理',
      plan: (step, fb) async {
        plans++;
        return gate.future;
      },
      commit: (o) async => const StepCommit(strokes: 1, changed: true),
      trace: (_, __) {},
    );
    await Future<void>.delayed(Duration.zero);
    c.clear(); // 让旧 run 作废（busy 变 false）
    gate.complete(_outcome());
    await f1;
    expect(plans, 1);
    expect(c.busy, isFalse);

    // 新 run 正常执行（取消位在开场复位）
    var committed = 0;
    await c.runLoop(
      '画猫',
      plan: (step, fb) async => step == 1 ? _outcome() : _done(),
      commit: (o) async {
        committed++;
        return const StepCommit(strokes: 2, changed: true);
      },
      trace: (_, __) {},
      config: const IntentLoopConfig(maxSteps: 2),
    );
    expect(committed, 1);
    expect(c.busy, isFalse);
  });
}
