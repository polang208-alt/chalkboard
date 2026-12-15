import 'dart:ui' show Color, Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_task.dart' show TransformPlan;
import 'package:chalkboard_mvp/ai/intent_executor.dart';
import 'package:chalkboard_mvp/ai/intent_loop.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
import 'package:chalkboard_mvp/ai/intent_transport.dart' show IntentRejected;
import 'package:chalkboard_mvp/ai/stroke_library.dart' show AiStrokeSpec;

IntentOutcome _outcome(IntentGoal goal,
    {List<String> summary = const ['写：a'], bool nav = false}) {
  final exec = IntentExecution(
    strokes: nav
        ? const []
        : const [
            AiStrokeSpec(color: Color(0xFFF6F1E4), size: 3, points: [
              Offset.zero,
              Offset(10, 0),
            ]),
          ],
    transform: const TransformPlan(understanding: 'u', actions: [], note: 'n'),
    warnings: const [],
    summary: summary,
    navigation: nav ? const [IntentAction(kind: IntentKind.fitBoard)] : const [],
  );
  return IntentOutcome(
    goal: goal,
    understanding: '理解',
    note: 'n',
    summary: summary,
    warnings: const [],
    execution: exec,
  );
}

void main() {
  test('单步 done：不落笔，stopReason=done', () async {
    var commits = 0;
    final r = await runIntentLoop(
      plan: (step, fb) async => _outcome(IntentGoal.done),
      commit: (o) async {
        commits++;
        return StepCommit.none;
      },
      trace: (_, __) {},
      isCancelled: () => false,
    );
    expect(r.stopReason, 'done');
    expect(commits, 0);
    expect(r.steps, isEmpty);
  });

  test('多步：第 2 步拿到第 1 步的结果摘要', () async {
    final feedbacks = <String?>[];
    final r = await runIntentLoop(
      plan: (step, fb) async {
        feedbacks.add(fb);
        if (step == 1) {
          return _outcome(IntentGoal.writeText, summary: const ['写：你好']);
        }
        return _outcome(IntentGoal.done);
      },
      commit: (o) async => const StepCommit(strokes: 3, changed: true),
      trace: (_, __) {},
      isCancelled: () => false,
    );
    expect(r.stopReason, 'done');
    expect(feedbacks[0], isNull);
    expect(feedbacks[1], contains('第 1 步'));
    expect(feedbacks[1], contains('实际落笔 3 笔'));
    expect(feedbacks[1], contains('写：你好'));
  });

  test('maxSteps：一直给动作到上限就停', () async {
    var commits = 0;
    final r = await runIntentLoop(
      plan: (step, fb) async => _outcome(IntentGoal.writeText),
      commit: (o) async {
        commits++;
        return const StepCommit(strokes: 1, changed: true);
      },
      trace: (_, __) {},
      isCancelled: () => false,
      config: const IntentLoopConfig(maxSteps: 3),
    );
    expect(r.stopReason, 'maxSteps');
    expect(commits, 3);
    expect(r.steps.length, 3);
  });

  test('无进展：连续 2 步没落笔也没动视图 → 终止', () async {
    final r = await runIntentLoop(
      plan: (step, fb) async => _outcome(IntentGoal.enhance, summary: const []),
      commit: (o) async => StepCommit.none,
      trace: (_, __) {},
      isCancelled: () => false,
    );
    expect(r.stopReason, 'noProgress');
    expect(r.steps.length, 2);
  });

  test('视图动作算进展', () async {
    var n = 0;
    final r = await runIntentLoop(
      plan: (step, fb) async {
        n++;
        if (step < 3) {
          return _outcome(IntentGoal.navigate,
              summary: const ['切到第 2 块'], nav: true);
        }
        return _outcome(IntentGoal.done);
      },
      commit: (o) async => const StepCommit(changed: true, viewChanged: true),
      trace: (_, __) {},
      isCancelled: () => false,
    );
    expect(r.stopReason, 'done');
    expect(n, 3);
    expect(r.steps.length, 2);
    expect(r.steps.first.viewChanged, isTrue);
  });

  test('纯移动（无落笔但 changed=true）算进展，不误判 noProgress', () async {
    var n = 0;
    final r = await runIntentLoop(
      plan: (step, fb) async {
        n++;
        if (step < 4) {
          return _outcome(IntentGoal.reorganize, summary: const ['移动：标题']);
        }
        return _outcome(IntentGoal.done);
      },
      commit: (o) async => const StepCommit(strokes: 0, changed: true),
      trace: (_, __) {},
      isCancelled: () => false,
    );
    expect(r.stopReason, 'done');
    expect(n, 4);
    expect(r.steps.length, 3);
    expect(r.steps.first.strokesWritten, 0);
    expect(r.steps.first.viewChanged, isFalse);
  });

  test('被忽略的导航（changed=false）不算进展：连续两步 → noProgress', () async {
    final r = await runIntentLoop(
      plan: (step, fb) async =>
          _outcome(IntentGoal.navigate, summary: const ['聚焦'], nav: true),
      commit: (o) async => StepCommit.none,
      trace: (_, __) {},
      isCancelled: () => false,
    );
    expect(r.stopReason, 'noProgress');
    expect(r.steps.length, 2);
  });

  test('commit 抛异常：收住为 error + trace，不逃逸', () async {
    final traces = <String>[];
    final r = await runIntentLoop(
      plan: (step, fb) async => _outcome(IntentGoal.writeText),
      commit: (o) async => throw StateError('落笔炸了'),
      trace: (m, _) => traces.add(m),
      isCancelled: () => false,
    );
    expect(r.stopReason, 'error');
    expect(traces.any((t) => t.contains('落笔失败')), isTrue);
  });

  test('空结果带告警：显示真正原因（不吞成「AI 没给出可落笔的动作」）', () async {
    final traces = <String>[];
    const empty = IntentOutcome(
      goal: IntentGoal.drawObject,
      understanding: '画山',
      note: 'n',
      summary: [],
      warnings: ['「山」的 SVG 路径无法绘制，已跳过'],
      execution: IntentExecution(
        strokes: [],
        transform: TransformPlan(understanding: 'u', actions: [], note: 'n'),
        warnings: [],
        summary: [],
      ),
    );
    final r = await runIntentLoop(
      plan: (step, fb) async => empty,
      commit: (o) async => StepCommit.none,
      trace: (m, _) => traces.add(m),
      isCancelled: () => false,
    );
    expect(r.stopReason, 'empty');
    expect(traces.any((t) => t.contains('SVG 路径无法绘制')), isTrue);
  });

  test('空结果带 note（智能完善无需改动）：显示模型说明', () async {
    final traces = <String>[];
    const empty = IntentOutcome(
      goal: IntentGoal.enhance,
      understanding: '板面已完整',
      note: '黑板内容已经完整，无需改动',
      summary: [],
      warnings: [],
      execution: IntentExecution(
        strokes: [],
        transform: TransformPlan(understanding: 'u', actions: [], note: 'n'),
        warnings: [],
        summary: [],
      ),
    );
    final r = await runIntentLoop(
      plan: (step, fb) async => empty,
      commit: (o) async => StepCommit.none,
      trace: (m, _) => traces.add(m),
      isCancelled: () => false,
    );
    expect(r.stopReason, 'empty');
    expect(traces.any((t) => t.contains('无需改动')), isTrue);
  });

  test('取消：停止后续步骤', () async {
    final r = await runIntentLoop(
      plan: (step, fb) async => _outcome(IntentGoal.writeText),
      commit: (o) async => const StepCommit(strokes: 1, changed: true),
      trace: (_, __) {},
      isCancelled: () => true,
    );
    expect(r.stopReason, 'cancelled');
    expect(r.steps, isEmpty);
  });

  test('坏计划：IntentRejected 终止且不落笔', () async {
    final r = await runIntentLoop(
      plan: (step, fb) async => throw const IntentRejected('计划不自洽'),
      commit: (o) async => const StepCommit(strokes: 1, changed: true),
      trace: (_, __) {},
      isCancelled: () => false,
    );
    expect(r.stopReason, 'rejected');
  });

  test('总时长：超预算不再发起新步', () async {
    var t = DateTime(2026, 1, 1, 0, 0, 0);
    var n = 0;
    final r = await runIntentLoop(
      plan: (step, fb) async {
        n++;
        t = t.add(const Duration(seconds: 50)); // 每步耗时 50 秒
        return _outcome(IntentGoal.writeText);
      },
      commit: (o) async => const StepCommit(strokes: 1, changed: true),
      trace: (_, __) {},
      isCancelled: () => false,
      now: () => t,
      config: const IntentLoopConfig(maxDuration: Duration(seconds: 90)),
    );
    expect(r.stopReason, 'timeout');
    expect(n, 2); // 50s < 90s 继续；100s ≥ 90s 不再发起第 3 步
  });
}
