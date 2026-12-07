import '../../ai/intent_transport.dart' show HttpIntentTransport;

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
