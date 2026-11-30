import 'dart:async';

import 'package:flutter/foundation.dart';

/// 工具浮层（顶部菜单栏 + 粉笔盒）的可见性控制器：
/// - 双指轻点（或 web 右键）→ toggle 呼出/隐藏
/// - 5 秒无操作 → 自动隐藏（淡出动画由 UI 层的 AnimatedOpacity 完成）
/// - 任何指针活动（书写 / 点工具按钮 / 导航）都会推迟淡出
class OverlayController extends ChangeNotifier {
  final Duration idleTimeout;

  OverlayController({this.idleTimeout = const Duration(seconds: 5)});

  bool _visible = false;
  Timer? _idleTimer;

  bool get visible => _visible;

  void show() {
    _visible = true;
    _restartIdle();
    notifyListeners();
  }

  void hide() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (_visible) {
      _visible = false;
      notifyListeners();
    }
  }

  void toggle() => _visible ? hide() : show();

  /// 任意指针活动都会推迟淡出（仅浮层可见时有意义）。
  void poke() {
    if (_visible) _restartIdle();
  }

  void _restartIdle() {
    _idleTimer?.cancel();
    _idleTimer = Timer(idleTimeout, hide);
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    super.dispose();
  }
}
