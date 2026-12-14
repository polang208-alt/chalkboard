import 'package:flutter/gestures.dart';

/// 一根指针的轨迹：当前位置 + 落点（武装判定用落点算位移）。
class _Track {
  _Track(this.kind, this.pos, this.downPos);
  final PointerDeviceKind kind;
  Offset pos;
  final Offset downPos;
}

/// 指针仲裁器：把原始指针事件变成「书写 / 导航 / 忽略」三种决策。
///
/// 板组（翻页）与无限画布（平移 + 缩放）的导航动作不同，但
/// 「什么时候是书写、什么时候是导航、什么时候是手掌」只有这一份判定。
/// 宿主通过回调提供动作，仲裁器只管指针几何与状态：
///
/// - 单指 / 笔 = 书写；第二指落下后进入「双指候选」；
/// - 双指位移超过 [navArmThreshold] 才武装导航，武装瞬间以当前位置为基线
///   （画布零跳动）；
/// - 已在书写时两指都动起来 → 弃笔转导航（两指不会同时落下，这是常见情况）；
/// - 笔在写时的手掌触摸、候选期之外的多余触点一律忽略；
/// - [canDeferStroke] 为真时单指先不落笔（见 [_pendingDown]），双指操作因此
///   不会留下「画了一截再撤销」的痕迹。
class PointerArbiter {
  PointerArbiter({
    required this.onStrokeBegin,
    required this.onStrokeExtend,
    required this.onStrokeEnd,
    required this.onStrokeCancel,
    required this.onNavStart,
    required this.onNavUpdate,
    required this.onNavEnd,
    this.assistArmed,
    this.onAssistDown,
    this.onAssistMove,
    this.onAssistUp,
    this.activeStrokeLength,
    this.canDeferStroke,
    this.navArmThreshold = 12.0,
    this.secondFingerCancelLength = 16.0,
    this.strokeArmThreshold = 4.0,
  });

  /// 落笔 / 延伸 / 抬笔 / 弃笔（第二指落下或两指接管时）。
  final void Function(PointerEvent e) onStrokeBegin;
  final void Function(PointerEvent e) onStrokeExtend;
  final void Function() onStrokeEnd;
  final void Function() onStrokeCancel;

  /// 导航：武装 → 每次 move 更新 → 结束。
  ///
  /// [pairCentroid] 是第二指落下那一刻的质心（没有笔画时记录），宿主可以拿它
  /// 当基线，第一根手指先走的位移就不会在武装瞬间丢掉；为 null 时用当前质心。
  /// [assist] = 由手势助手（按住专注把手）启动的导航。
  final void Function(Offset? pairCentroid, bool assist) onNavStart;
  final void Function(Offset centroid, double span) onNavUpdate;
  final void Function() onNavEnd;

  /// 手势助手：按住专注把手时，画布上的触点交给宿主处理。
  ///
  /// [onAssistDown] 返回 true = 助手接管这次触点，之后的 move 走 [onAssistMove]。
  final bool Function()? assistArmed;
  final bool Function(PointerEvent e)? onAssistDown;
  final void Function(PointerEvent e)? onAssistMove;
  final void Function()? onAssistUp;

  /// 当前活跃笔画的长度：第二指落下时短于 [secondFingerCancelLength] 就弃笔。
  final double Function()? activeStrokeLength;

  /// 当前工具能否延迟落笔。粉笔可以（双指歧义只在它身上出现）；板擦不行——
  /// 它要「落点即擦」，按下那一刻就得有反馈。
  final bool Function()? canDeferStroke;

  /// 武装导航的位移阈值（pt）。
  final double navArmThreshold;

  /// 第二指落下时，首笔短于这个长度就弃笔转双指。
  final double secondFingerCancelLength;

  /// 延迟落笔的确认位移：单指移动超过它才真正落笔。
  final double strokeArmThreshold;

  final Map<int, _Track> _pointers = {};
  bool _navigating = false;
  bool _assistActive = false;
  bool _twoFinger = false;
  Offset? _pairCentroid;
  int? _strokePtr;

  /// 挂起的落笔：单指刚按下、还没确认是书写还是导航。
  PointerEvent? _pendingDown;
  int? _pendingPtr;

  bool get navigating => _navigating;
  bool get assistActive => _assistActive;
  int? get strokePtr => _strokePtr;

  int get touchCount =>
      _pointers.values.where((p) => p.kind == PointerDeviceKind.touch).length;
  bool get stylusBusy =>
      _pointers.values.any((p) => p.kind == PointerDeviceKind.stylus);

  /// 触点质心（屏幕坐标）。
  Offset get touchCentroid {
    var x = 0.0, y = 0.0, n = 0;
    for (final p in _pointers.values) {
      if (p.kind != PointerDeviceKind.touch) continue;
      x += p.pos.dx;
      y += p.pos.dy;
      n++;
    }
    return n == 0 ? Offset.zero : Offset(x / n, y / n);
  }

  /// 前两根触点的间距（捏合缩放用）。
  double get touchSpan {
    final pts = _pointers.values
        .where((p) => p.kind == PointerDeviceKind.touch)
        .map((p) => p.pos)
        .toList();
    if (pts.length < 2) return 0;
    return (pts[0] - pts[1]).distance;
  }

  /// 触点里「位移最小的那根」走了多远。
  /// 双指平移两指都在走；手掌只贴着不动，所以用它区分两者。
  double get minTouchMove {
    var minMove = double.infinity;
    for (final p in _pointers.values) {
      if (p.kind != PointerDeviceKind.touch) continue;
      final d = (p.pos - p.downPos).distance;
      if (d < minMove) minMove = d;
    }
    return minMove == double.infinity ? 0 : minMove;
  }

  double get _maxTouchMove {
    var maxMove = 0.0;
    for (final p in _pointers.values) {
      if (p.kind != PointerDeviceKind.touch) continue;
      final d = (p.pos - p.downPos).distance;
      if (d > maxMove) maxMove = d;
    }
    return maxMove;
  }

  void down(PointerDownEvent e) {
    _pointers[e.pointer] = _Track(e.kind, e.position, e.position);

    if (e.kind == PointerDeviceKind.mouse) {
      // 右键留给系统。
      if ((e.buttons & kSecondaryButton) != 0) return;
      if (!_navigating && _strokePtr == null) _beginStroke(e);
      return;
    }
    if (e.kind == PointerDeviceKind.stylus) {
      if (!_navigating && _strokePtr == null) _beginStroke(e);
      return;
    }
    if (e.kind != PointerDeviceKind.touch) return;
    // 导航中加指 / 笔在写时手掌 = 忽略。
    if (_navigating || stylusBusy) return;

    // 手势助手优先：按住专注把手时，画布上的触点交给宿主。
    if ((assistArmed?.call() ?? false) && _strokePtr == null) {
      if (onAssistDown?.call(e) ?? false) {
        _assistActive = true;
        return;
      }
    }

    final touches = touchCount;
    if (touches == 1) {
      if (_strokePtr != null) return;
      if (canDeferStroke?.call() ?? false) {
        // 延迟落笔：先挂着，等位移确认是书写，或第二指落下确认是导航。
        _pendingDown = e;
        _pendingPtr = e.pointer;
      } else {
        _beginStroke(e);
      }
    } else if (touches == 2) {
      if (_pendingDown != null) {
        // 第二指落下：还没落笔，直接进双指候选——双指操作不留下任何笔画。
        _clearPending();
        _twoFinger = true;
        _pairCentroid = touchCentroid;
        return;
      }
      if (_strokePtr != null &&
          (activeStrokeLength?.call() ?? double.infinity) <
              secondFingerCancelLength) {
        // 第二指落下：首笔刚起步 → 弃笔转双指；已在认真书写 → 先留着，
        // 等两指都动起来再判定（见 [move] 的接管）。
        onStrokeCancel();
        _strokePtr = null;
      }
      _twoFinger = true;
      if (_strokePtr == null) _pairCentroid = touchCentroid;
    }
  }

  void move(PointerMoveEvent e) {
    final t = _pointers[e.pointer];
    if (t != null) t.pos = e.position;

    if (_assistActive) {
      onAssistMove?.call(e);
      return;
    }
    if (_navigating) {
      onNavUpdate(touchCentroid, touchSpan);
      return;
    }

    if (_pendingDown != null) {
      if (touchCount >= 2) {
        // 第二指落下后：丢弃挂起的落笔，进双指候选。
        _clearPending();
        _twoFinger = true;
        _pairCentroid = touchCentroid;
        return;
      }
      if (e.pointer == _pendingPtr &&
          t != null &&
          (e.position - t.downPos).distance > strokeArmThreshold) {
        // 确认是书写：从落点开始画（笔迹没有缺口）。
        final pending = _pendingDown!;
        _clearPending();
        _strokePtr = pending.pointer;
        onStrokeBegin(pending);
        onStrokeExtend(e);
      }
      return;
    }

    if (_strokePtr != null) {
      // 第二指落下后两指都在走：是导航意图，不是手掌 → 弃笔转导航。
      if (_twoFinger && touchCount >= 2 && minTouchMove > navArmThreshold) {
        onStrokeCancel();
        _strokePtr = null;
        startNavigation();
        return;
      }
      if (e.pointer == _strokePtr) {
        onStrokeExtend(e);
        return;
      }
      return; // 手掌移动
    }

    // 双指候选期：位移超阈值才武装导航（此刻为基线，画布零跳动）。
    if (touchCount >= 2 && _maxTouchMove > navArmThreshold) startNavigation();
  }

  void up(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (e.pointer == _pendingPtr) {
      // 轻点：补一个点（与延迟落笔前一致）。
      final pending = _pendingDown!;
      _clearPending();
      onStrokeBegin(pending);
      onStrokeEnd();
    }
    if (e.pointer == _strokePtr) {
      onStrokeEnd();
      _strokePtr = null;
    }
    if (touchCount < 2) {
      _twoFinger = false;
      _pairCentroid = null;
    }
    if (_navigating && touchCount < 2) endNavigation();
  }

  /// 武装导航（宿主也可以在助手回调里主动调用）。
  void startNavigation({bool assist = false}) {
    _navigating = true;
    onNavStart(_pairCentroid, assist);
  }

  /// 结束导航：手指抬起到不足两根、或助手松开把手时。
  void endNavigation() {
    if (!_navigating) return;
    _navigating = false;
    _assistActive = false;
    onNavEnd();
  }

  /// 结束手势助手（专注把手抬起时由宿主调用）。
  void endAssist() {
    if (!_assistActive) return;
    _assistActive = false;
    onAssistUp?.call();
  }

  void _beginStroke(PointerEvent e) {
    _strokePtr = e.pointer;
    onStrokeBegin(e);
  }

  void _clearPending() {
    _pendingDown = null;
    _pendingPtr = null;
  }
}
