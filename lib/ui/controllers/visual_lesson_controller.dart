import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../ai/ai_board_mode.dart';
import '../../ai/visual_lesson_transport.dart';

/// 流式「画图 / 图解」在当前板上的运行状态（字幕条与工具坞读它）。
///
/// 只管状态与取消；落笔、锚点与提示仍由 Home 的流程方法驱动。
class VisualLessonController extends ChangeNotifier {
  VisualLessonTransport? _transport;
  AiBoardMode _mode = AiBoardMode.explain;
  bool _receiving = false;
  bool _writing = false;
  bool _paused = false;
  bool _stopRequested = false;
  int _received = 0;
  int _written = 0;
  String _title = '';
  String _caption = '';
  final Stopwatch _clock = Stopwatch();
  Timer? _ticker;

  bool get busy => _receiving || _writing;
  bool get receiving => _receiving;
  bool get writing => _writing;
  bool get paused => _paused;
  bool get stopRequested => _stopRequested;
  AiBoardMode get mode => _mode;
  int get received => _received;
  int get written => _written;
  String get title => _title;
  String get caption => _caption;

  /// 从开始接收算起的等待时长（状态条显示「已等 N 秒」）。
  Duration get elapsed => _clock.elapsed;

  void begin(VisualLessonTransport transport, AiBoardMode mode) {
    _transport = transport;
    _mode = mode;
    _receiving = true;
    _writing = false;
    _paused = false;
    _stopRequested = false;
    _received = 0;
    _written = 0;
    _title = '';
    _caption = '';
    _clock
      ..reset()
      ..start();
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (busy) notifyListeners();
    });
    notifyListeners();
  }

  void stepReceived() {
    _received++;
    notifyListeners();
  }

  /// 传输结束（正常收齐或失败）：不再接收，已收到的步骤继续落笔。
  void transportDone() {
    _receiving = false;
    notifyListeners();
  }

  void stepStarted(LessonStep step) {
    _writing = true;
    _title = step.title;
    _caption = step.caption;
    notifyListeners();
  }

  void stepFinished() {
    _written++;
    _writing = false;
    notifyListeners();
  }

  /// 暂停只停落笔：传输继续接收，步骤排队等继续。
  void togglePause() {
    if (!busy || _stopRequested) return;
    _paused = !_paused;
    notifyListeners();
  }

  /// 停止：断开传输并立刻收笔；已经落下的步骤保留（每步一次撤销）。
  void requestStop() {
    if (!busy) return;
    _stopRequested = true;
    _transport?.cancel();
    notifyListeners();
  }

  void end() {
    _transport?.cancel();
    _transport = null;
    _receiving = false;
    _writing = false;
    _paused = false;
    _stopRequested = false;
    _clock.stop();
    _ticker?.cancel();
    _ticker = null;
    notifyListeners();
  }

  @override
  void dispose() {
    // 页面销毁时还在接收：断开传输，别让迟到的步骤再进来。
    _transport?.cancel();
    _transport = null;
    _ticker?.cancel();
    _ticker = null;
    super.dispose();
  }
}
