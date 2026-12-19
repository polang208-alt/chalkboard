import 'intent_executor.dart' show IntentOutcome;
import 'intent_plan.dart';
import 'intent_transport.dart'
    show IntentCancelled, IntentNeedsModel, IntentRejected;

/// 一步的摘要：回传给下一轮 prompt，也用于状态条/测试。
class StepReport {
  final int step;
  final IntentGoal goal;
  final String understanding;
  final List<String> summary;
  final List<String> warnings;

  /// 实际落笔数。
  final int strokesWritten;

  /// 是否切板 / 加板 / 动相机。
  final bool viewChanged;
  final bool cancelled;

  const StepReport({
    required this.step,
    required this.goal,
    required this.understanding,
    required this.summary,
    required this.warnings,
    required this.strokesWritten,
    required this.viewChanged,
    this.cancelled = false,
  });

  /// 一行摘要（送进下一轮 prompt）。
  String get promptLine {
    final parts = <String>[
      '第 $step 步：${goal.label}（${_clip(understanding, 60)}）',
      '动作：${summary.isEmpty ? '无' : _clip(summary.join('；'), 120)}',
      if (strokesWritten > 0) '实际落笔 $strokesWritten 笔',
      if (viewChanged) '视图已变化',
      if (warnings.isNotEmpty) '告警：${_clip(warnings.take(3).join('；'), 90)}',
    ];
    return parts.join('；');
  }
}

/// 一步提交的返回：实际落笔数 + 是否产生了有效进展。
///
/// 之前 commit 只返回落笔数，「纯移动 / 视图动作生效」都没法区分，
/// 循环只能靠 `navigation.isNotEmpty` 猜——板组被忽略的 focus/fit、越界切板
/// 会被误算成进展，纯 move 又被误算成无进展。改由 Home 如实报告。
class StepCommit {
  /// 实际落笔数。
  final int strokes;

  /// 是否产生了有效进展（落笔 / 移动已有内容 / 切板加板聚焦实际生效）。
  final bool changed;

  /// 是否发生了视图或板组变化（切板 / 加板 / 聚焦 / 适配画面生效）。
  final bool viewChanged;

  const StepCommit({
    this.strokes = 0,
    this.changed = false,
    this.viewChanged = false,
  });

  static const none = StepCommit();
}

/// 循环预算：步数、总时长、连续无进展步数。
class IntentLoopConfig {
  final int maxSteps;
  final Duration maxDuration;
  final int maxNoProgressSteps;

  const IntentLoopConfig({
    this.maxSteps = 6,
    this.maxDuration = const Duration(seconds: 90),
    this.maxNoProgressSteps = 2,
  });
}

class IntentLoopResult {
  final List<StepReport> steps;

  /// done | empty | unclear | maxSteps | timeout | noProgress | cancelled |
  /// rejected | needsModel | error | local
  final String stopReason;

  /// 终止时的模型结果（done/unclear/empty/local 等）；供 UI 生成回执和详情。
  final IntentOutcome? outcome;

  /// 规划/提交抛出的异常；供 UI 分类错误文案和诊断信息。
  final Object? error;

  const IntentLoopResult(this.steps, this.stopReason,
      {this.outcome, this.error});
}

/// 有界循环：观察 → 计划 → 落笔 → 回传，最多 [IntentLoopConfig.maxSteps] 步、
/// 总时长 [IntentLoopConfig.maxDuration]。
///
/// [plan] 收到上一轮（及之前各步）的摘要作为 [feedback]；模型输出
/// `goal = done`（或空动作）时收工。每步独立提交（每步一个撤销单元）。
Future<IntentLoopResult> runIntentLoop({
  required Future<IntentOutcome> Function(int step, String? feedback) plan,
  required Future<StepCommit> Function(IntentOutcome outcome) commit,
  required void Function(String message, int holdSeconds) trace,
  required bool Function() isCancelled,
  IntentLoopConfig config = const IntentLoopConfig(),
  DateTime Function() now = DateTime.now,
}) async {
  final start = now();
  final steps = <StepReport>[];
  String? feedback;
  var noProgress = 0;
  IntentOutcome? lastOutcome;

  for (var step = 1; step <= config.maxSteps; step++) {
    if (isCancelled()) return IntentLoopResult(steps, 'cancelled');
    if (now().difference(start) >= config.maxDuration) {
      return IntentLoopResult(steps, 'timeout', outcome: lastOutcome);
    }
    trace(
      step == 1 ? 'AI 正在看板面…（点此取消）' : 'AI 第 $step 步：正在看板面…（点此取消）',
      60,
    );

    IntentOutcome outcome;
    try {
      outcome = await plan(step, feedback);
    } on IntentCancelled {
      return IntentLoopResult(steps, 'cancelled');
    } on IntentRejected catch (e) {
      trace('${e.reason}，未落笔；可以再说一次或换个说法', 8);
      return IntentLoopResult(steps, 'rejected', error: e);
    } on IntentNeedsModel catch (e) {
      trace('「${e.goalLabel}」需要模型读板面，本地做不了', 8);
      return IntentLoopResult(steps, 'needsModel', error: e);
    } catch (e) {
      trace('AI 失败：$e', 6);
      return IntentLoopResult(steps, 'error', error: e);
    }
    lastOutcome = outcome;
    if (isCancelled()) {
      return IntentLoopResult(steps, 'cancelled', outcome: outcome);
    }

    if (outcome.goal == IntentGoal.done) {
      trace('AI 完成：${outcome.understanding}', 6);
      return IntentLoopResult(steps, 'done', outcome: outcome);
    }
    if (outcome.goal == IntentGoal.unclear) {
      trace(
        'AI 读不清板面：${outcome.question ?? '能指出是哪一块吗？'}'
        '（也可以直接说「写 …」或「画 …」）',
        10,
      );
      return IntentLoopResult(steps, 'unclear', outcome: outcome);
    }
    if (outcome.isEmpty) {
      trace(
        emptyOutcomeDetail(outcome) ??
            (outcome.fromLocal ? 'AI 不可用，本地规则也没认出可画的东西' : 'AI 没给出可落笔的动作'),
        6,
      );
      return IntentLoopResult(steps, 'empty', outcome: outcome);
    }

    StepCommit committed;
    try {
      committed = await commit(outcome);
    } catch (e) {
      // Home 用 unawaited 调 runLoop：commit 异常必须在这里收住并给出 trace，
      // 不能变成未处理异步异常（状态条卡在「落笔中」）。
      trace('落笔失败：$e', 8);
      return IntentLoopResult(steps, 'error', error: e, outcome: outcome);
    }
    final stepCancelled = isCancelled();
    final report = StepReport(
      step: step,
      goal: outcome.goal,
      understanding: outcome.understanding,
      summary: outcome.summary,
      warnings: outcome.warnings,
      strokesWritten: committed.strokes,
      viewChanged: committed.viewChanged,
      cancelled: stepCancelled,
    );
    steps.add(report);
    if (stepCancelled) {
      return IntentLoopResult(steps, 'cancelled', outcome: outcome);
    }
    // 本地兜底（AI 不可用）：只跑这一轮，不再请求下一步。
    if (outcome.fromLocal) {
      return IntentLoopResult(steps, 'local', outcome: outcome);
    }

    final progress = committed.changed || committed.strokes > 0;
    noProgress = progress ? 0 : noProgress + 1;
    if (noProgress >= config.maxNoProgressSteps) {
      return IntentLoopResult(steps, 'noProgress', outcome: outcome);
    }
    if (step == config.maxSteps) break;
    feedback = steps.map((s) => s.promptLine).join('\n');
  }
  return IntentLoopResult(steps, 'maxSteps', outcome: lastOutcome);
}

String _clip(String s, int max) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > max ? '${t.substring(0, max)}…' : t;
}

/// 空结果（execution.isEmpty）时给用户看的那句话：
/// 若模型给了告警（动作都被本地跳过，如 SVG 无法绘制/字形缺失）或 note 说明
/// （例如「智能完善」认为无需改动），显示真正原因，不要只吞成一句
/// 「AI 没给出可落笔的动作」。返回 null = 没有更多信息，由调用方用默认文案。
String? emptyOutcomeDetail(IntentOutcome outcome) {
  final w = outcome.warnings.where((s) => s.trim().isNotEmpty).toList();
  if (w.isNotEmpty) {
    return 'AI 没给出可落笔的动作：${_clip(w.take(3).join('；'), 120)}';
  }
  final n = outcome.note.trim();
  if (n.isNotEmpty && n != '（模型未说明操作）') return 'AI：${_clip(n, 120)}';
  return null;
}
