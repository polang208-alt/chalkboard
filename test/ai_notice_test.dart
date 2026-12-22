import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_task.dart' show TransformPlan;
import 'package:chalkboard_mvp/ai/http_ai_transport.dart' show AiHttpException;
import 'package:chalkboard_mvp/ai/intent_executor.dart';
import 'package:chalkboard_mvp/ai/intent_loop.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
import 'package:chalkboard_mvp/ai/intent_transport.dart'
    show IntentNeedsModel, IntentRejected;
import 'package:chalkboard_mvp/ui/controllers/ai_notice.dart';

IntentOutcome _outcome(IntentGoal goal,
        {List<String> summary = const [], List<String> warnings = const []}) =>
    IntentOutcome(
      goal: goal,
      understanding: '理解',
      note: 'n',
      summary: summary,
      warnings: warnings,
      execution: const IntentExecution(
        strokes: [],
        transform: TransformPlan(understanding: 'u', actions: [], note: 'n'),
        warnings: [],
        summary: [],
      ),
    );

void main() {
  test('A 文案：准备 / 继续 / 重试 / 落笔 / 停止', () {
    expect(workingTitle(AiWorkPhase.preparing), 'AI 正在看画布…');
    expect(workingTitle(AiWorkPhase.continuing), 'AI 正在继续处理…');
    expect(workingTitle(AiWorkPhase.retrying), 'AI 正在重试…');
    expect(workingTitle(AiWorkPhase.writing), 'AI 正在落笔…');
    expect(workingTitle(AiWorkPhase.stopping), '正在停止…');
    expect(workingActionLabel(AiWorkPhase.preparing), '停止');
    expect(workingActionLabel(AiWorkPhase.writing), '停止');
    expect(workingActionLabel(AiWorkPhase.stopping), isNull);
  });

  test('B 成功：按 goal 生成一句回执，详情入口固定', () {
    final draw = noticeFromTerminal(AiRunTerminal(
      kind: AiTerminalKind.success,
      outcome:
          _outcome(IntentGoal.drawObject, summary: const ['画：猫 · 白', '画：房子']),
    ));
    expect(draw.isResult, isTrue);
    expect(draw.title, '已画好：猫、房子');
    expect(draw.actions, [AiNoticeAction.details]);

    final write = noticeFromTerminal(AiRunTerminal(
      kind: AiTerminalKind.success,
      outcome: _outcome(IntentGoal.writeText),
    ));
    expect(write.title, '已写好');

    final many = noticeFromTerminal(AiRunTerminal(
      kind: AiTerminalKind.success,
      outcome:
          _outcome(IntentGoal.drawObject, summary: const ['画：猫', '画：狗', '画：鸟']),
    ));
    expect(many.title, '已画好 3 个物体');
  });

  test('B 本地兜底 / 取消 / 停止', () {
    final fallback = noticeFromTerminal(AiRunTerminal(
      kind: AiTerminalKind.fallback,
      outcome: _outcome(IntentGoal.drawObject, summary: const ['画：猫']),
    ));
    expect(fallback.title, 'AI 暂时不可用，已用本地画法完成');
    expect(fallback.fromLocal, isTrue);

    final cancelled =
        noticeFromTerminal(const AiRunTerminal(kind: AiTerminalKind.cancelled));
    expect(cancelled.title, '已取消，没有改动');
    expect(cancelled.actions, isEmpty);

    final stopped = noticeFromTerminal(
        const AiRunTerminal(kind: AiTerminalKind.stopped, strokes: 3));
    expect(stopped.title, '已停止，保留已画的 3 笔（可撤销）');
  });

  test('C 错误映射：超时 / 网络 / 截断 / 预算字段 / 计划不一致 / 需模型', () {
    final timeout = noticeFromTerminal(const AiRunTerminal(
      kind: AiTerminalKind.error,
      error: AiHttpException(-1, '请求超时（模型或网络无响应）'),
    ));
    expect(timeout.title, 'AI 响应超时');

    final network = noticeFromTerminal(const AiRunTerminal(
      kind: AiTerminalKind.error,
      error: AiHttpException(500, 'boom'),
    ));
    expect(network.title, 'AI 暂时连不上');
    expect(network.actions, [
      AiNoticeAction.retry,
      AiNoticeAction.settings,
      AiNoticeAction.details,
    ]);

    final truncated = noticeFromTerminal(AiRunTerminal(
      kind: AiTerminalKind.error,
      error: IntentOutputError(IntentOutputKind.truncated),
    ));
    expect(truncated.title, 'AI 这次没有完成');
    expect(truncated.actions, [
      AiNoticeAction.retry,
      AiNoticeAction.rephrase,
      AiNoticeAction.details,
    ]);

    final budget = noticeFromTerminal(AiRunTerminal(
      kind: AiTerminalKind.error,
      error: IntentOutputError(IntentOutputKind.truncated, null, true),
    ));
    expect(budget.title, '当前模型不支持这次请求');

    final rejected = noticeFromTerminal(const AiRunTerminal(
      kind: AiTerminalKind.rejected,
      error: IntentRejected('计划不自洽'),
    ));
    expect(rejected.title, 'AI 没有理解当前画布');

    final needsModel = noticeFromTerminal(const AiRunTerminal(
      kind: AiTerminalKind.needsModel,
      error: IntentNeedsModel('续写'),
    ));
    expect(needsModel.title, '续写需要先配置模型');
    // 正文不再重复标题的「需要模型」，只说下一步。
    expect(needsModel.body, contains('在设置里配置'));
  });

  test('C 待补充：显示问题，不显示为“失败”', () {
    final unclear = noticeFromTerminal(AiRunTerminal(
      kind: AiTerminalKind.unclear,
      outcome: _outcome(IntentGoal.unclear),
    ));
    expect(unclear.title, '没看清这块板面');
    expect(unclear.actions, [AiNoticeAction.retry, AiNoticeAction.details]);
  });

  test('IntentLoop 结果映射：本地兜底 / 取消有笔迹 -> 停止 / 多步部分完成', () {
    final local = terminalFromLoop(IntentLoopResult(const [], 'local',
        outcome: _outcome(IntentGoal.drawObject, summary: const ['画：猫'])));
    expect(local.kind, AiTerminalKind.fallback);

    const rep = StepReport(
      step: 1,
      goal: IntentGoal.writeText,
      understanding: 'u',
      summary: ['写：你好'],
      warnings: [],
      strokesWritten: 2,
      viewChanged: false,
    );
    final stopped = terminalFromLoop(IntentLoopResult(const [rep], 'cancelled',
        outcome: _outcome(IntentGoal.writeText)));
    expect(stopped.kind, AiTerminalKind.stopped);
    expect(stopped.strokes, 2);

    final partial = terminalFromLoop(IntentLoopResult(const [rep], 'timeout',
        outcome: _outcome(IntentGoal.writeText)));
    expect(partial.kind, AiTerminalKind.partial);
    final notice = noticeFromTerminal(partial);
    expect(notice.title, 'AI 完成了 1 步，后续未完成');
  });
}
