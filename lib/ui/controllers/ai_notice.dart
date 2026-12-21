import 'dart:async';

import '../../ai/http_ai_transport.dart' show AiHttpException;
import '../../ai/intent_executor.dart' show IntentOutcome;
import '../../ai/intent_loop.dart' show IntentLoopResult, StepReport;
import '../../ai/intent_plan.dart' show IntentGoal, IntentOutputError;
import '../../ai/intent_transport.dart' show IntentNeedsModel, IntentRejected;

/// AI 运行中对外暴露的阶段（A 工作态）。
enum AiWorkPhase {
  preparing,
  continuing,
  retrying,
  verifying,
  writing,
  stopping
}

enum AiNoticeLayer { working, result, error }

enum AiNoticeAction { retry, rephrase, settings, details, close }

enum AiTerminalKind {
  success,
  fallback,
  cancelled,
  stopped,
  unclear,
  empty,
  needsModel,
  rejected,
  error,
  timeout,
  partial,
}

/// 一次 AI Run 结束时的结构化结果。
class AiRunTerminal {
  final AiTerminalKind kind;
  final IntentOutcome? outcome;
  final List<StepReport> steps;
  final Object? error;
  final int strokes;

  const AiRunTerminal({
    required this.kind,
    this.outcome,
    this.steps = const [],
    this.error,
    this.strokes = 0,
  });
}

/// 当前要展示的 AI 提示（A/B/C 三选一）。
class AiNotice {
  final AiNoticeLayer layer;
  final AiWorkPhase? phase;
  final AiTerminalKind? terminal;
  final String title;
  final String? body;
  final IntentOutcome? outcome;
  final List<StepReport> steps;
  final Object? error;
  final List<AiNoticeAction> actions;
  final bool fromLocal;
  final int strokes;

  const AiNotice({
    required this.layer,
    required this.title,
    this.phase,
    this.terminal,
    this.body,
    this.outcome,
    this.steps = const [],
    this.error,
    this.actions = const [],
    this.fromLocal = false,
    this.strokes = 0,
  });

  bool get isWorking => layer == AiNoticeLayer.working;
  bool get isResult => layer == AiNoticeLayer.result;
  bool get isError => layer == AiNoticeLayer.error;

  /// 详情页使用的动作清单：多步优先按步骤展开。
  List<String> get summaries => steps.isNotEmpty
      ? [for (final s in steps) ...s.summary]
      : (outcome?.summary ?? const []);

  List<String> get warnings {
    final out = <String>[
      if (steps.isNotEmpty)
        for (final s in steps) ...s.warnings
      else
        ...(outcome?.warnings ?? const []),
      if (outcome != null && steps.isNotEmpty) ...outcome!.warnings,
    ];
    return out.toSet().toList();
  }

  String? get readback => outcome?.readback;

  String get understanding => outcome?.understanding ?? '';

  String get diagnosticText {
    final e = error;
    if (e == null) return '无';
    if (e is AiHttpException) {
      final body = e.body.trim();
      return 'HTTP ${e.status}${body.isEmpty ? '' : '：${_clip(body, 300)}'}';
    }
    if (e is IntentOutputError) {
      return '${e.kind.name}${e.budgetMissing ? '（预算字段未被接受）' : ''}';
    }
    if (e is IntentRejected) return _clip(e.reason, 300);
    if (e is IntentNeedsModel) return '需要模型：${e.goalLabel}';
    return _clip(e.toString(), 300);
  }
}

String workingTitle(AiWorkPhase phase) => switch (phase) {
      AiWorkPhase.preparing => 'AI 正在看画布…',
      AiWorkPhase.continuing => 'AI 正在继续处理…',
      AiWorkPhase.retrying => 'AI 正在重试…',
      AiWorkPhase.verifying => 'AI 正在核对结果…',
      AiWorkPhase.writing => 'AI 正在落笔…',
      AiWorkPhase.stopping => '正在停止…',
    };

/// A 工作态右侧动作：规划/重试/核对时取消，落笔时停止。
String? workingActionLabel(AiWorkPhase phase) => switch (phase) {
      AiWorkPhase.preparing ||
      AiWorkPhase.continuing ||
      AiWorkPhase.retrying ||
      AiWorkPhase.verifying =>
        '取消',
      AiWorkPhase.writing => '停止',
      AiWorkPhase.stopping => null,
    };

AiNotice workingNotice(AiWorkPhase phase) => AiNotice(
      layer: AiNoticeLayer.working,
      phase: phase,
      title: workingTitle(phase),
    );

String actionLabel(AiNoticeAction action) => switch (action) {
      AiNoticeAction.retry => '重试',
      AiNoticeAction.rephrase => '换个说法',
      AiNoticeAction.settings => '去设置',
      AiNoticeAction.details => '查看',
      AiNoticeAction.close => '关闭',
    };

/// 把 IntentLoop 的停止原因映射成结构化终态。
AiRunTerminal terminalFromLoop(IntentLoopResult result) {
  final strokes = result.steps.fold<int>(0, (n, s) => n + s.strokesWritten);
  final hasWork = strokes > 0 || result.steps.any((s) => s.viewChanged);
  switch (result.stopReason) {
    case 'done':
      return AiRunTerminal(
          kind: AiTerminalKind.success,
          outcome: result.outcome,
          steps: result.steps,
          strokes: strokes);
    case 'local':
      return AiRunTerminal(
          kind: AiTerminalKind.fallback,
          outcome: result.outcome,
          steps: result.steps,
          strokes: strokes);
    case 'unclear':
      return AiRunTerminal(
          kind: AiTerminalKind.unclear,
          outcome: result.outcome,
          steps: result.steps,
          strokes: strokes);
    case 'empty':
      return AiRunTerminal(
          kind: AiTerminalKind.empty,
          outcome: result.outcome,
          steps: result.steps,
          strokes: strokes);
    case 'rejected':
      return AiRunTerminal(
          kind: AiTerminalKind.rejected,
          error: result.error,
          steps: result.steps,
          strokes: strokes);
    case 'needsModel':
      return AiRunTerminal(
          kind: AiTerminalKind.needsModel,
          error: result.error,
          steps: result.steps,
          strokes: strokes);
    case 'cancelled':
      return AiRunTerminal(
          kind: hasWork ? AiTerminalKind.stopped : AiTerminalKind.cancelled,
          outcome: result.outcome,
          steps: result.steps,
          strokes: strokes);
    case 'timeout':
      return AiRunTerminal(
          kind: hasWork ? AiTerminalKind.partial : AiTerminalKind.timeout,
          outcome: result.outcome,
          steps: result.steps,
          strokes: strokes);
    case 'maxSteps':
    case 'noProgress':
      return AiRunTerminal(
          kind: hasWork ? AiTerminalKind.partial : AiTerminalKind.error,
          outcome: result.outcome,
          error: result.error,
          steps: result.steps,
          strokes: strokes);
    case 'error':
      return AiRunTerminal(
          kind: hasWork ? AiTerminalKind.partial : AiTerminalKind.error,
          outcome: result.outcome,
          error: result.error,
          steps: result.steps,
          strokes: strokes);
    default:
      return AiRunTerminal(
          kind: AiTerminalKind.error,
          outcome: result.outcome,
          error: result.error,
          steps: result.steps,
          strokes: strokes);
  }
}

/// 终态 → A/B/C 提示。
AiNotice noticeFromTerminal(AiRunTerminal terminal) {
  switch (terminal.kind) {
    case AiTerminalKind.success:
    case AiTerminalKind.fallback:
    case AiTerminalKind.cancelled:
    case AiTerminalKind.stopped:
      return _resultNotice(terminal);
    case AiTerminalKind.unclear:
    case AiTerminalKind.empty:
    case AiTerminalKind.needsModel:
    case AiTerminalKind.rejected:
    case AiTerminalKind.error:
    case AiTerminalKind.timeout:
    case AiTerminalKind.partial:
      return _errorNotice(terminal);
  }
}

AiNotice _resultNotice(AiRunTerminal t) {
  if (t.kind == AiTerminalKind.fallback) {
    return AiNotice(
      layer: AiNoticeLayer.result,
      terminal: t.kind,
      title: 'AI 暂时不可用，已用本地画法完成',
      outcome: t.outcome,
      steps: t.steps,
      actions: const [AiNoticeAction.details],
      fromLocal: true,
      strokes: t.strokes,
    );
  }
  if (t.kind == AiTerminalKind.cancelled) {
    return const AiNotice(
      layer: AiNoticeLayer.result,
      terminal: AiTerminalKind.cancelled,
      title: '已取消，没有改动',
    );
  }
  if (t.kind == AiTerminalKind.stopped) {
    final n = t.strokes;
    return AiNotice(
      layer: AiNoticeLayer.result,
      terminal: t.kind,
      title: n > 0 ? '已停止，保留已画的 $n 笔（可撤销）' : '已停止，画布保留已画内容（可撤销）',
      outcome: t.outcome,
      steps: t.steps,
      actions: const [AiNoticeAction.details],
      strokes: t.strokes,
    );
  }
  return AiNotice(
    layer: AiNoticeLayer.result,
    terminal: AiTerminalKind.success,
    title: _successHeadline(t),
    outcome: t.outcome,
    steps: t.steps,
    actions: const [AiNoticeAction.details],
    strokes: t.strokes,
  );
}

String _successHeadline(AiRunTerminal t) {
  if (t.steps.length > 1) return '已完成 ${t.steps.length} 步';
  final o = t.outcome;
  if (o == null) return 'AI 已完成';
  switch (o.goal) {
    case IntentGoal.drawObject:
      final names = <String>[];
      for (final s in o.summary) {
        var x = s.trim();
        if (!x.startsWith('画：')) continue;
        x = x.substring(2);
        final dot = x.indexOf(' · ');
        if (dot >= 0) x = x.substring(0, dot);
        x = x.trim();
        if (x.isNotEmpty) names.add(x);
      }
      if (names.isEmpty) return '已画好';
      if (names.length > 2) return '已画好 ${names.length} 个物体';
      return '已画好：${names.take(2).join('、')}';
    case IntentGoal.writeText:
      return '已写好';
    case IntentGoal.continueWork:
      return '已续写';
    case IntentGoal.answer:
      return '已解答';
    case IntentGoal.emphasize:
      return '已标出重点';
    case IntentGoal.reorganize:
      return '已整理布局';
    case IntentGoal.correct:
      return '已修改';
    case IntentGoal.navigate:
      return '已切换画面';
    case IntentGoal.enhance:
      if (o.isEmpty && o.warnings.isEmpty) return 'AI 认为当前板面已经很完善';
      return '已完善';
    case IntentGoal.done:
      return 'AI 已完成';
    case IntentGoal.unclear:
      return 'AI 已完成';
  }
}

AiNotice _errorNotice(AiRunTerminal t) {
  final o = t.outcome;
  switch (t.kind) {
    case AiTerminalKind.timeout:
      return const AiNotice(
        layer: AiNoticeLayer.error,
        terminal: AiTerminalKind.timeout,
        title: 'AI 响应超时',
        body: '画布没有改动。可以重试，或把要求说得更简短一些。',
        actions: [
          AiNoticeAction.retry,
          AiNoticeAction.rephrase,
          AiNoticeAction.details,
        ],
      );
    case AiTerminalKind.needsModel:
      return _needsModelNotice(t.error);
    case AiTerminalKind.unclear:
      final q = o?.question?.trim();
      return AiNotice(
        layer: AiNoticeLayer.error,
        terminal: AiTerminalKind.unclear,
        title: '没看清这块板面',
        body: q != null && q.isNotEmpty
            ? _clip(q, 80)
            : '能靠近一点或直接说“写 …” / “画 …”吗？',
        outcome: o,
        actions: const [AiNoticeAction.retry, AiNoticeAction.details],
      );
    case AiTerminalKind.empty:
      final local = o?.fromLocal == true;
      final warnings = o?.warnings ?? const <String>[];
      return AiNotice(
        layer: AiNoticeLayer.error,
        terminal: AiTerminalKind.empty,
        title: 'AI 没有生成可落笔的动作',
        body: local
            ? 'AI 暂时不可用，本地规则也没认出可画的内容。可以换个说法再试。'
            : warnings.isNotEmpty
                ? 'AI 给的动作都没能落笔：${warnings.take(2).join('；')}。可以再试一次。'
                : '画布没有改动。可以换个说法再试。',
        outcome: o,
        fromLocal: local,
        actions: const [AiNoticeAction.rephrase, AiNoticeAction.details],
      );
    case AiTerminalKind.partial:
      final n = t.steps.length;
      return AiNotice(
        layer: AiNoticeLayer.error,
        terminal: AiTerminalKind.partial,
        title: n > 0 ? 'AI 完成了 $n 步，后续未完成' : 'AI 落笔中断',
        body: t.strokes > 0
            ? '已画 ${t.strokes} 笔，内容保留，可用撤销键逐步撤回。'
            : '画布保留了已完成内容，可用撤销键逐步撤回。',
        outcome: o,
        steps: t.steps,
        error: t.error,
        actions: const [AiNoticeAction.details],
      );
    case AiTerminalKind.rejected:
      return AiNotice(
        layer: AiNoticeLayer.error,
        terminal: AiTerminalKind.rejected,
        title: 'AI 没有理解当前画布',
        body: '画布没有改动。可以重试，或直接说“写 …” / “画 …”。',
        error: t.error,
        actions: const [
          AiNoticeAction.retry,
          AiNoticeAction.rephrase,
          AiNoticeAction.details,
        ],
      );
    case AiTerminalKind.error:
      final e = t.error;
      if (e is AiHttpException) {
        if (e.status == -1 && e.body.contains('超时')) {
          return _errorNotice(
              const AiRunTerminal(kind: AiTerminalKind.timeout));
        }
        return AiNotice(
          layer: AiNoticeLayer.error,
          terminal: AiTerminalKind.error,
          title: 'AI 暂时连不上',
          body: '画布没有改动。请检查网络或端点设置后重试。',
          error: e,
          actions: const [
            AiNoticeAction.retry,
            AiNoticeAction.settings,
            AiNoticeAction.details,
          ],
        );
      }
      if (e is IntentOutputError) {
        if (e.budgetMissing) {
          return AiNotice(
            layer: AiNoticeLayer.error,
            terminal: AiTerminalKind.error,
            title: '当前模型不支持这次请求',
            body: '画布没有改动。请换一个模型或检查设置。',
            error: e,
            actions: const [AiNoticeAction.settings, AiNoticeAction.details],
          );
        }
        return AiNotice(
          layer: AiNoticeLayer.error,
          terminal: AiTerminalKind.error,
          title: 'AI 这次没有完成',
          body: '画布没有改动。可以重试，或把要求说得更简短一些。',
          error: e,
          actions: const [
            AiNoticeAction.retry,
            AiNoticeAction.rephrase,
            AiNoticeAction.details,
          ],
        );
      }
      if (e is TimeoutException) {
        return _errorNotice(const AiRunTerminal(kind: AiTerminalKind.timeout));
      }
      if (e is IntentNeedsModel) return _needsModelNotice(e);
      if (e is IntentRejected) {
        return _errorNotice(
            AiRunTerminal(kind: AiTerminalKind.rejected, error: e));
      }
      return AiNotice(
        layer: AiNoticeLayer.error,
        terminal: AiTerminalKind.error,
        title: 'AI 这次没有完成',
        body: '画布没有改动。可以重试，或把要求说得更简短一些。',
        error: e,
        actions: const [
          AiNoticeAction.retry,
          AiNoticeAction.rephrase,
          AiNoticeAction.details,
        ],
      );
    default:
      return const AiNotice(
        layer: AiNoticeLayer.error,
        title: 'AI 这次没有完成',
        body: '画布没有改动。可以重试，或把要求说得更简短一些。',
        actions: [AiNoticeAction.retry, AiNoticeAction.details],
      );
  }
}

AiNotice _needsModelNotice(Object? error) {
  final label = error is IntentNeedsModel && error.goalLabel.trim().isNotEmpty
      ? error.goalLabel.trim()
      : null;
  return AiNotice(
    layer: AiNoticeLayer.error,
    terminal: AiTerminalKind.needsModel,
    title: label == null ? '这个操作需要先配置模型' : '$label需要先配置模型',
    body: '需要模型：请先在设置里配置视觉模型，再试一次。',
    error: error,
    actions: const [AiNoticeAction.settings, AiNoticeAction.details],
  );
}

String _clip(String s, int max) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > max ? '${t.substring(0, max)}…' : t;
}
