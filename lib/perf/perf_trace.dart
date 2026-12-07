import 'package:flutter/foundation.dart' show debugPrint;

/// 启动阶段打点（只记每个名字的第一次，开销可忽略）。
///
/// 只输出一行 debugPrint：正式包不弹窗、不写文件；需要排查启动/首帧时
/// 直接看日志里的 `[perf]`。首帧之前的所有同步工作都会体现在相邻两个
/// 打点的差值里。
class PerfTrace {
  PerfTrace._();

  static final Stopwatch _clock = Stopwatch()..start();
  static final Map<String, int> _marks = {};
  static final Set<String> _reported = {};

  static void mark(String name) {
    if (_marks.containsKey(name)) return;
    _marks[name] = _clock.elapsedMilliseconds;
  }

  /// 输出当前所有打点（每个 tag 只输出一次）。
  static void report(String tag) {
    if (!_reported.add(tag)) return;
    final items = _marks.entries.map((e) => '${e.key}=${e.value}ms').join(' ');
    debugPrint('[perf:$tag] $items');
  }

  /// 首帧渲染完成后调用一次。
  static void firstFrame() {
    mark('firstFrame');
    report('startup');
  }
}
