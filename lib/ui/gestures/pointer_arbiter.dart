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
/// - 已在书写时出现明确的导航证据 → 弃笔转导航（见 [_navEvidence]）；
/// - 笔在写时的手掌触摸、候选期之外的多余触点一律忽略；
/// - [canDeferStroke] 为真时单指先不落笔（见 [_pendingDown]），双指操作因此
///   不会留下「画了一截再撤销」的痕迹。
///
/// 所有位移阈值都用**屏幕逻辑像素**（`PointerEvent.position` 的坐标系），
/// 宿主不要传世界坐标的长度进来——否则缩放后阈值会跟着变。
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
    this.canDeferStroke,
    this.navArmThreshold = 12.0,
    this.secondFingerCancelLength = 16.0,
    this.secondFingerSoloFactor = 2.0,
    this.strokeArmThreshold = 4.0,
  });

  /// 落笔 / 延伸 / 抬笔 / 弃笔（第二指落下、两指接管、手势被系统取消时）。
  final void Function(PointerEvent e) onStrokeBegin;
  final void Function(PointerEvent e) onStrokeExtend;
  final void Function() onStrokeEnd;
  final void Function() onStrokeCancel;

  /// 导航：武装 → 每次 move 更新 → 结束。
  ///
  /// [pairCentroid] 是第二指落下那一刻的质心，宿主可以拿它当基线，第一根手指
  /// 先走的位移就不会在武装瞬间丢掉；为 null 时用当前质心（零跳动）。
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

  /// 当前工具能否延迟落笔。粉笔可以（双指歧义只在它身上出现）；板擦不行——
  /// 它要「落点即擦」，按下那一刻就得有反馈。
  final bool Function()? canDeferStroke;

  /// 武装导航的位移阈值（屏幕 pt）。
  final double navArmThreshold;

  /// 第二指落下时，笔画指针从落点算起的位移短于它就弃笔转双指（屏幕 pt）。
  final double secondFingerCancelLength;

  /// 第二指独自移动多少倍 [navArmThreshold] 才算「明显在走」。
  ///
  /// 捏合时第一指可能几乎不动，只看「两指都动」会漏判；但第二指只滑了一点
  /// 多半是手掌，所以单独移动要求更高的阈值。
  final double secondFingerSoloFactor;

  /// 延迟落笔的确认位移：单指移动超过它才真正落笔（屏幕 pt）。
  final double strokeArmThreshold;

  final Map<int, _Track> _pointers = {};
  bool _navigating = false;
  bool _assistActive = false;
  bool _twoFinger = false;

  /// 第二指落下那一刻的质心与间距（导航基线 / 缩放趋势的参照）。
  Offset? _pairCentroid;
  double _pairSpan = 0;
  int? _secondPtr;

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

  /// 触点里「位移最小的那根」走了多远（从各自落点算起）。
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

  /// 笔画指针从落点算起走了多远（屏幕 pt，与阈值同一坐标系）。
  double get _strokeMove {
    final ptr = _strokePtr;
    if (ptr == null) return 0;
    final t = _pointers[ptr];
    return t == null ? 0 : (t.pos - t.downPos).distance;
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

    // 助手接管期间的新触点一律忽略：否则第二指落下会再次 onAssistDown，
    // 把宿主的拖动基线（起始 x / 起始板）重置，拖动会跳回起始位置。
    if (_assistActive) return;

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
      _secondPtr = e.pointer;
      _pairCentroid = touchCentroid;
      _pairSpan = touchSpan;
      if (_pendingDown != null) {
        // 第二指落下：还没落笔，直接进双指候选——双指操作不留下任何笔画。
        _clearPending();
        _twoFinger = true;
        return;
      }
      if (_strokePtr != null && _strokeMove < secondFingerCancelLength) {
        // 第二指落下：首笔刚起步 → 弃笔转双指；已在认真书写 → 先留着，
        // 等出现明确的导航证据再接管（见 [move]）。
        onStrokeCancel();
        _strokePtr = null;
      }
      _twoFinger = true;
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
      if (_twoFinger && _navEvidence()) {
        // 书写中出现明确的导航证据 → 弃笔转导航。
        onStrokeCancel();
        _strokePtr = null;
        // 接管用当前质心做基线：画布不跳动。
        startNavigation(keepPairBaseline: false);
        return;
      }
      if (e.pointer == _strokePtr) {
        onStrokeExtend(e);
        return;
      }
      return; // 手掌移动
    }

    // 双指候选期：位移超阈值才武装导航（以第二指落下时的质心为基线）。
    if (touchCount >= 2 && _maxTouchMove > navArmThreshold) startNavigation();
  }

  void up(PointerEvent e) {
    // 系统取消手势（来电、通知中心、系统手势接管）：这次输入不算数，
    // 挂在半空的笔画要丢弃，不能提交。
    final cancelled = e is PointerCancelEvent;
    _pointers.remove(e.pointer);

    if (e.pointer == _pendingPtr) {
      final pending = _pendingDown!;
      _clearPending();
      if (!cancelled) {
        // 轻点：补一个点（与延迟落笔前一致）。
        onStrokeBegin(pending);
        onStrokeEnd();
      }
    }
    if (e.pointer == _strokePtr) {
      if (cancelled) {
        onStrokeCancel();
      } else {
        onStrokeEnd();
      }
      _strokePtr = null;
    }
    if (touchCount < 2) {
      _twoFinger = false;
      _pairCentroid = null;
      _pairSpan = 0;
      _secondPtr = null;
    }
    if (_navigating && touchCount < 2) endNavigation();
  }

  /// 武装导航（宿主也可以在助手回调里主动调用）。
  ///
  /// [keepPairBaseline]：用第二指落下时的质心做基线（候选期武装时为 true，
  /// 第一根手指先走的位移不丢）；接管书写中的笔画时为 false，用当前质心，
  /// 画布零跳动。
  void startNavigation({bool assist = false, bool keepPairBaseline = true}) {
    _navigating = true;
    onNavStart(keepPairBaseline ? _pairCentroid : null, assist);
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

  /// 书写中是否已经出现「这是导航」的证据。
  ///
  /// 两种情况算证据：
  /// - 两指都在走（[minTouchMove] 超过阈值）——平移 / 捏合的强信号，
  ///   手掌只贴着不动，不会满足；
  /// - 第二指明显在走（超过 [secondFingerSoloFactor] 倍阈值）且整体呈现
  ///   平移或缩放趋势——捏合时第一指可能几乎不动，只看上一条会漏判。
  bool _navEvidence() {
    if (touchCount < 2) return false;
    if (minTouchMove > navArmThreshold) return true;

    final second = _secondPtr == null ? null : _pointers[_secondPtr!];
    final pair = _pairCentroid;
    if (second == null || pair == null) return false;
    if ((second.pos - second.downPos).distance <=
        navArmThreshold * secondFingerSoloFactor) {
      return false;
    }
    final centroidMove = (touchCentroid - pair).distance;
    final spanDelta = (touchSpan - _pairSpan).abs();
    return centroidMove > navArmThreshold || spanDelta > navArmThreshold;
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
