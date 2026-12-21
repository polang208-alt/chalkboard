import 'dart:convert';

import 'board_skill.dart';
import 'intent_plan.dart';
import 'intent_transport.dart' show IntentCancelled;
import 'tool_transport.dart';

/// 循环预算：步数、总时长、连续无进展步数。
class ToolAgentConfig {
  final int maxSteps;
  final Duration maxDuration;
  final int maxNoProgressSteps;

  /// 每一步（一次模型回复）执行完后的停顿：板书用它留出读字幕的时间。
  final Duration stepHold;

  const ToolAgentConfig({
    this.maxSteps = 6,
    this.maxDuration = const Duration(seconds: 90),
    this.maxNoProgressSteps = 2,
    this.stepHold = Duration.zero,
  });
}

/// 一个动作在本地执行的结果（由 Home 提供）。
class ToolExecution {
  const ToolExecution({
    this.strokes = 0,
    this.changed = false,
    this.viewChanged = false,
    this.summary = const [],
    this.warnings = const [],
    this.rejected,
  });

  /// 实际落笔数。
  final int strokes;

  /// 是否产生了有效进展（落笔 / 移动生效 / 视图动作生效）。
  final bool changed;
  final bool viewChanged;

  /// 人话清单（回给模型，也进状态条）。
  final List<String> summary;
  final List<String> warnings;

  /// 非 null = 权限拒绝（不执行），原因回给模型。
  final String? rejected;

  static const none = ToolExecution();
}

/// 一步的记录：这一步里所有工具调用的结果。
class ToolAgentStep {
  const ToolAgentStep({
    required this.step,
    required this.summary,
    required this.warnings,
    required this.strokes,
    required this.viewChanged,
  });

  final int step;
  final List<String> summary;
  final List<String> warnings;
  final int strokes;
  final bool viewChanged;
}

class ToolAgentResult {
  const ToolAgentResult(
    this.steps,
    this.stopReason, {
    this.error,
    this.finalText = '',
  });

  final List<ToolAgentStep> steps;

  /// done | cancelled | timeout | maxSteps | noProgress | error
  final String stopReason;
  final Object? error;

  /// 模型最后说的那句话（没有工具调用时的那轮文字）。
  final String finalText;

  int get strokes => steps.fold(0, (n, s) => n + s.strokes);
}

/// 工具调用 agent 循环：模型按工具逐个调用 → 本地校验并执行 → 结果回传 → 下一步。
///
/// - 每步可以有多次工具调用，按顺序执行；每步一个撤销单元（由 [execute] 负责）。
/// - 工具不存在 / 参数无效 / 被拒绝时，把原因作为工具结果回给模型，让它自己纠正；
///   不再静默丢弃。
/// - 有界：步数、总时长、连续无进展；随时可取消。
/// - 端点不支持工具调用时由 [ToolTransport] 抛 [ToolUnsupported]，调用方改走 JSON 计划。
Future<ToolAgentResult> runToolAgent({
  required List<Map<String, dynamic>> messages,
  required ToolTransport transport,
  required Future<ToolExecution> Function(IntentAction action) execute,
  required IntentAction? Function(
          BoardSkill skill, Map args, List<String> warnings)
      parse,
  required String Function() boardSnapshot,
  required bool Function() isCancelled,
  bool Function()? shouldHold,
  void Function(int step)? onStep,

  /// 校验者：某一步有进展后调用（上限 [maxVerifies] 次）；返回非空 = 未达标的问题，
  /// 会作为一条用户消息追加给模型，让它继续调用工具修正。
  Future<String?> Function(List<ToolAgentStep> steps)? verify,
  int maxVerifies = 0,

  /// 策略：模型要收工、却一笔都没落时调用（上限 [maxPolicies] 次）；
  /// 返回非空 = 追加的要求（同样作为用户消息）。
  Future<String?> Function(List<ToolAgentStep> steps)? policy,
  int maxPolicies = 0,
  ToolAgentConfig config = const ToolAgentConfig(),
  DateTime Function() now = DateTime.now,
}) async {
  final start = now();
  final steps = <ToolAgentStep>[];
  var noProgress = 0;
  var finalText = '';
  var verifies = 0;
  var policies = 0;

  ToolAgentResult stop(String reason, {Object? error}) =>
      ToolAgentResult(steps, reason, error: error, finalText: finalText);

  /// 暂停中：等用户继续（取消优先）。返回 true = 已取消。
  Future<bool> hold() async {
    while (shouldHold?.call() == true) {
      if (isCancelled()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    return isCancelled();
  }

  for (var step = 1; step <= config.maxSteps; step++) {
    if (await hold()) return stop('cancelled');
    if (now().difference(start) >= config.maxDuration) return stop('timeout');
    onStep?.call(step);

    final ToolTurn turn;
    try {
      turn = await transport.turn(messages);
    } on IntentCancelled {
      return stop('cancelled');
    } catch (e) {
      return stop('error', error: e);
    }
    if (isCancelled()) return stop('cancelled');
    messages.add(turn.message);
    if (turn.content.trim().isNotEmpty) finalText = turn.content.trim();
    // 没有工具调用 = 模型认为做完了（或只是回了一句话）。
    if (!turn.hasCalls) {
      if (policy != null &&
          policies < maxPolicies &&
          !steps.any((s) => s.strokes > 0)) {
        policies++;
        final directive = await policy(steps);
        if (isCancelled()) return stop('cancelled');
        if (directive != null && directive.trim().isNotEmpty) {
          messages.add({'role': 'user', 'content': directive});
          continue;
        }
      }
      return stop('done');
    }

    final summary = <String>[];
    final warnings = <String>[];
    var strokes = 0;
    var changed = false;
    var viewChanged = false;
    for (final call in turn.calls) {
      if (await hold()) return stop('cancelled');
      final reply = await _runCall(
        call,
        execute: execute,
        parse: parse,
        boardSnapshot: boardSnapshot,
      );
      messages.add({
        'role': 'tool',
        'tool_call_id': call.id,
        'content': reply.text,
      });
      summary.addAll(reply.summary);
      warnings.addAll(reply.warnings);
      strokes += reply.strokes;
      changed = changed || reply.changed;
      viewChanged = viewChanged || reply.viewChanged;
    }
    steps.add(ToolAgentStep(
      step: step,
      summary: summary,
      warnings: warnings,
      strokes: strokes,
      viewChanged: viewChanged,
    ));
    if ((changed || strokes > 0) && verify != null && verifies < maxVerifies) {
      verifies++;
      final issues = await verify(steps);
      if (isCancelled()) return stop('cancelled');
      if (issues != null && issues.trim().isNotEmpty) {
        messages.add({
          'role': 'user',
          'content': '校验未通过：$issues\n'
              '请针对这些问题继续调用工具修正；已经画对的部分不要重画。',
        });
        noProgress = 0;
        continue; // 给模型一次修正的机会（步数与时长预算仍然生效）
      }
    }
    noProgress = (changed || strokes > 0) ? 0 : noProgress + 1;
    if (noProgress >= config.maxNoProgressSteps) return stop('noProgress');
    if (step == config.maxSteps) break;
    if (config.stepHold > Duration.zero && !isCancelled()) {
      await Future<void>.delayed(config.stepHold);
    }
  }
  return stop('maxSteps');
}

class _CallReply {
  const _CallReply({
    required this.text,
    this.summary = const [],
    this.warnings = const [],
    this.strokes = 0,
    this.changed = false,
    this.viewChanged = false,
  });

  final String text;
  final List<String> summary;
  final List<String> warnings;
  final int strokes;
  final bool changed;
  final bool viewChanged;

  static _CallReply error(String reason) =>
      _CallReply(text: '未执行：$reason', warnings: [reason]);
}

Future<_CallReply> _runCall(
  ToolCall call, {
  required Future<ToolExecution> Function(IntentAction action) execute,
  required IntentAction? Function(
          BoardSkill skill, Map args, List<String> warnings)
      parse,
  required String Function() boardSnapshot,
}) async {
  final skill = boardSkillForType(call.name);
  if (skill == null || !skill.exposed) {
    return _CallReply.error('未知工具「${call.name}」；可用工具：'
        '${exposedBoardSkills.map((s) => s.type).join('、')}');
  }
  final Map args;
  try {
    final decoded = jsonDecode(call.arguments.trim().isEmpty ? '{}' : call.arguments);
    if (decoded is! Map) throw const FormatException();
    args = decoded;
  } catch (_) {
    return _CallReply.error('参数不是合法的 JSON 对象，请按工具定义重试');
  }
  final parseWarnings = <String>[];
  final action = parse(skill, args, parseWarnings);
  if (action == null) {
    return _CallReply.error(
        '参数无效：${parseWarnings.isEmpty ? '缺少必填字段' : parseWarnings.join('；')}。请修正后重试');
  }
  try {
    final exec = await execute(action);
    if (exec.rejected != null) return _CallReply.error(exec.rejected!);
    final text = [
      '已执行',
      ...exec.summary,
      if (exec.strokes > 0) '落笔 ${exec.strokes} 笔',
      if (exec.warnings.isNotEmpty) '告警：${exec.warnings.join('；')}',
      boardSnapshot(),
    ].join('；');
    return _CallReply(
      text: text,
      summary: exec.summary,
      warnings: [...parseWarnings, ...exec.warnings],
      strokes: exec.strokes,
      changed: exec.changed,
      viewChanged: exec.viewChanged,
    );
  } on IntentCancelled {
    rethrow;
  } catch (e) {
    return _CallReply.error('执行失败：$e');
  }
}
