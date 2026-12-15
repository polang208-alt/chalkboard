import '../../ai/intent_executor.dart' show IntentOutcome;
import '../../ai/intent_loop.dart';
import '../../ai/intent_plan.dart';
import '../../ai/intent_transport.dart'
    show HttpIntentTransport, IntentCancelled, IntentNeedsModel, IntentRejected;

/// AI 意图执行状态（规划/落笔/取消/传输句柄）。
///
/// 只持有状态与最小转移，具体规划/执行仍由 Home 的流程方法驱动；
/// 先切断 UI 对这几个布尔量的直接所有权，下一步再把流程搬进来。
class AiIntentController {
  HttpIntentTransport? transport;
  bool planning = false;
  bool writing = false;

  /// 用户点过取消：即使请求刚好返回，也不再落笔。
  bool cancelRequested = false;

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
  /// Home 只提供 plan/commit/trace 三个能力。
  Future<void> run(
    String text, {
    required Future<IntentOutcome> Function(String) plan,
    required Future<void> Function(IntentOutcome) commit,
    required void Function(String message, int holdSeconds) trace,
  }) async {
    if (busy) return;
    beginPlanning();
    trace('AI 正在看板面…（点此取消）', 60);

    IntentOutcome outcome;
    try {
      outcome = await plan(text);
    } on IntentCancelled {
      endPlanning();
      trace('已取消', 2);
      return;
    } on IntentRejected catch (e) {
      endPlanning();
      trace('${e.reason}，未落笔；可以再说一次或换个说法', 8);
      return;
    } on IntentNeedsModel catch (e) {
      endPlanning();
      trace('「${e.goalLabel}」需要模型读板面，本地做不了', 8);
      return;
    } catch (e) {
      endPlanning();
      trace('AI 失败：$e', 6);
      return;
    }

    // 规划结束：此后取消按钮改为「停笔」。
    endPlanning();
    if (cancelRequested) {
      trace('已取消', 2);
      return;
    }
    if (outcome.goal == IntentGoal.unclear) {
      trace(
        'AI 读不清板面：${outcome.question ?? '能指出是哪一块吗？'}'
        '（也可以直接说「写 …」或「画 …」）',
        10,
      );
      return;
    }
    if (outcome.isEmpty) {
      trace(
        outcome.fromLocal ? 'AI 不可用，本地规则也没认出可画的东西' : 'AI 没给出可落笔的动作',
        6,
      );
      return;
    }
    await commit(outcome);
  }

  /// 有界多步循环：每步「规划 → 落笔 → 回传」，最多 6 步 / 90 秒。
  ///
  /// 与单轮 [run] 的区别：模型可以一步一步来（换板、补画、聚焦…），
  /// 每步结果附在下一轮开头；输出 goal=done 时收工。
  Future<void> runLoop(
    String text, {
    required Future<IntentOutcome> Function(int step, String? feedback) plan,
    required Future<int> Function(IntentOutcome) commit,
    required void Function(String message, int holdSeconds) trace,
    IntentLoopConfig config = const IntentLoopConfig(),
  }) async {
    if (busy) return;
    cancelRequested = false;
    planning = true;
    final result = await runIntentLoop(
      plan: (step, feedback) async {
        planning = true;
        writing = false;
        try {
          return await plan(step, feedback);
        } finally {
          planning = false;
        }
      },
      commit: (outcome) async {
        if (cancelRequested) return 0;
        // writing 由 _commitIntent 自己置位（它靠 busy 防止并发落笔）；
        // 这里不能提前设 true，否则 _commitIntent 会把自己挡在门外。
        try {
          return await commit(outcome);
        } finally {
          writing = false;
        }
      },
      trace: trace,
      isCancelled: () => cancelRequested,
      config: config,
    );
    planning = false;
    writing = false;
    if (result.stopReason == 'cancelled') trace('已取消', 2);
  }

  void requestCancel() {
    cancelRequested = true;
    transport?.cancel();
    transport = null;
  }

  void clear() {
    transport = null;
    planning = false;
    writing = false;
    cancelRequested = false;
  }
}
