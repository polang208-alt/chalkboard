import '../../ai/intent_executor.dart' show IntentOutcome;
import '../../ai/intent_loop.dart';
import '../../ai/intent_plan.dart';
import '../../ai/intent_transport.dart'
    show IntentCancelled, IntentNeedsModel, IntentRejected, IntentTransport;
import 'ai_notice.dart';

/// AI 意图执行状态（规划/落笔/取消/传输句柄）。
///
/// 只持有状态与最小转移，具体规划/执行仍由 Home 的流程方法驱动；
/// 先切断 UI 对这几个布尔量的直接所有权，下一步再把流程搬进来。
class AiIntentController {
  IntentTransport? transport;
  bool planning = false;
  bool writing = false;

  /// 用户点过取消：即使请求刚好返回，也不再落笔。
  /// 复位只发生在下一轮 [beginPlanning]/run 开场；clear() 不会把它清掉。
  bool cancelRequested = false;

  /// 运行代次：每次 run/runLoop 自增；clear() 也自增——旧闭包（含
  /// 重试/二阶段回调和迟到的规划结果）全部失效。
  int _runId = 0;

  bool get busy => planning || writing;

  void beginPlanning() {
    cancelRequested = false;
    planning = true;
  }

  void endPlanning() {
    planning = false;
  }

  void beginWriting() {
    writing = true;
  }

  void endWriting() {
    writing = false;
  }

  /// 取消：置位并断开传输；无论请求是否已经返回都生效。
  /// 一步式意图流程：规划 → 取消检查 → 落笔。错误/取消策略都在这里，
  /// Home 只提供 plan/commit 两个能力；UI 提示通过 onPhase/onTerminal 输出。
  Future<void> run(
    String text, {
    required Future<IntentOutcome> Function(String) plan,
    required Future<void> Function(IntentOutcome) commit,
    required void Function(String message, int holdSeconds) trace,
    void Function(AiWorkPhase phase)? onPhase,
    void Function(AiRunTerminal terminal)? onTerminal,
  }) async {
    if (busy) return;
    final run = ++_runId;
    beginPlanning();
    onPhase?.call(AiWorkPhase.preparing);
    trace('AI 正在看板面…（点此取消）', 60);

    void finish(AiRunTerminal terminal) {
      if (_runId == run) onTerminal?.call(terminal);
    }

    IntentOutcome outcome;
    try {
      outcome = await plan(text);
    } on IntentCancelled {
      if (_runId == run) {
        endPlanning();
        finish(const AiRunTerminal(kind: AiTerminalKind.cancelled));
      }
      return;
    } on IntentRejected catch (e) {
      if (_runId == run) {
        endPlanning();
        finish(AiRunTerminal(kind: AiTerminalKind.rejected, error: e));
      }
      return;
    } on IntentNeedsModel catch (e) {
      if (_runId == run) {
        endPlanning();
        finish(AiRunTerminal(kind: AiTerminalKind.needsModel, error: e));
      }
      return;
    } catch (e) {
      if (_runId == run) {
        endPlanning();
        finish(AiRunTerminal(kind: AiTerminalKind.error, error: e));
      }
      return;
    }
    // clear() 之后迟到的规划结果：不得落笔。
    if (_runId != run) return;

    // 规划结束：此后取消按钮改为「停笔」。
    endPlanning();
    if (cancelRequested) {
      finish(const AiRunTerminal(kind: AiTerminalKind.cancelled));
      return;
    }
    if (outcome.goal == IntentGoal.unclear) {
      finish(AiRunTerminal(kind: AiTerminalKind.unclear, outcome: outcome));
      return;
    }
    if (outcome.isEmpty) {
      // 智能完善允许「什么都不做」：板面已经完善时给结果态，不当成失败。
      final nothingToDo =
          outcome.goal == IntentGoal.enhance && outcome.warnings.isEmpty;
      finish(AiRunTerminal(
          kind: nothingToDo ? AiTerminalKind.success : AiTerminalKind.empty,
          outcome: outcome));
      return;
    }
    onPhase?.call(AiWorkPhase.writing);
    try {
      await commit(outcome);
    } on IntentRejected catch (error) {
      finish(AiRunTerminal(kind: AiTerminalKind.rejected, error: error));
      return;
    } catch (e) {
      finish(AiRunTerminal(
          kind: outcome.execution.strokes.isNotEmpty
              ? AiTerminalKind.partial
              : AiTerminalKind.error,
          outcome: outcome,
          error: e));
      return;
    }
    finish(AiRunTerminal(
      kind:
          outcome.fromLocal ? AiTerminalKind.fallback : AiTerminalKind.success,
      outcome: outcome,
    ));
  }

  /// 有界多步循环：每步「规划 → 落笔 → 回传」，最多 6 步 / 90 秒。
  ///
  /// 与单轮 [run] 的区别：模型可以一步一步来（换板、补画、聚焦…），
  /// 每步结果附在下一轮开头；输出 goal=done 时收工。
  Future<void> runLoop(
    String text, {
    required Future<IntentOutcome> Function(int step, String? feedback) plan,
    required Future<StepCommit> Function(IntentOutcome) commit,
    required void Function(String message, int holdSeconds) trace,
    IntentLoopConfig config = const IntentLoopConfig(),
    void Function(AiWorkPhase phase)? onPhase,
    void Function(AiRunTerminal terminal)? onTerminal,
  }) async {
    if (busy) return;
    final run = ++_runId;
    beginPlanning();
    onPhase?.call(AiWorkPhase.preparing);
    IntentLoopResult result;
    try {
      result = await runIntentLoop(
        plan: (step, feedback) async {
          if (_runId != run) throw const IntentCancelled();
          planning = true;
          writing = false;
          if (step > 1) onPhase?.call(AiWorkPhase.continuing);
          try {
            return await plan(step, feedback);
          } finally {
            if (_runId == run) planning = false;
          }
        },
        commit: (outcome) async {
          if (cancelRequested || _runId != run) return StepCommit.none;
          onPhase?.call(AiWorkPhase.writing);
          // writing 由 _commitIntent 自己置位（它靠 busy 防止并发落笔）；
          // 这里不能提前设 true，否则 _commitIntent 会把自己挡在门外。
          try {
            return await commit(outcome);
          } finally {
            if (_runId == run) writing = false;
          }
        },
        trace: trace,
        isCancelled: () => cancelRequested || _runId != run,
        config: config,
      );
    } catch (e) {
      // runIntentLoop 内部已兜住 plan/commit 异常；这里再兜一层未预料的
      // 错误，保证控制器状态一定复位（Home 用 unawaited 调用它）。
      trace('AI 失败：$e', 6);
      result = IntentLoopResult([], 'error', error: e);
    } finally {
      if (_runId == run) {
        planning = false;
        writing = false;
      }
    }
    if (_runId != run) return;
    if (result.stopReason == 'cancelled') trace('已取消', 2);
    onTerminal?.call(terminalFromLoop(result));
  }

  void requestCancel() {
    cancelRequested = true;
    transport?.cancel();
    transport = null;
  }

  /// 强制清空：先断开传输并置取消位（正在跑的循环/落笔立刻停），
  /// 再递增代次让旧闭包全部失效。**不复位** cancelRequested——
  /// 直到下一轮开场才清掉，避免运行中的循环读到 false 继续跑。
  void clear() {
    requestCancel();
    _runId++;
    transport = null;
    planning = false;
    writing = false;
  }
}
