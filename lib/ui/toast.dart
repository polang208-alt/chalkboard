import 'package:flutter/widgets.dart';

import 'chalk_theme.dart';

/// 轻量提示气泡：Overlay 淡入淡出，**不打断创作节奏**。
///
/// 早期实现用 showCupertinoDialog +「好」按钮当 toast——每次分享/存照片
/// 都要用户点一下确认，等于把节奏打断两次。这里改为自动消失的底部气泡：
/// 同一时间只保留一条（重复调用直接替换），不抢焦点、不挡画布。
OverlayEntry? _current;

/// 底部居中提示。失败与成功都用它（失败带红边）。
void showChalkToast(
  BuildContext context,
  String message, {
  Duration hold = const Duration(milliseconds: 2400),
  bool error = false,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null || message.isEmpty) return;
  _current?.remove();
  OverlayEntry? entry;
  entry = OverlayEntry(
    builder: (_) => _ChalkToast(
      message: message,
      error: error,
      hold: hold,
      onDismissed: () {
        entry?.remove();
        if (identical(_current, entry)) _current = null;
      },
    ),
  );
  _current = entry;
  overlay.insert(entry!);
}

class _ChalkToast extends StatefulWidget {
  final String message;
  final bool error;
  final Duration hold;
  final VoidCallback onDismissed;

  const _ChalkToast({
    required this.message,
    required this.error,
    required this.hold,
    required this.onDismissed,
  });

  @override
  State<_ChalkToast> createState() => _ChalkToastState();
}

class _ChalkToastState extends State<_ChalkToast>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    _ctrl.forward();
    Future<void>.delayed(widget.hold, () {
      if (!mounted) return;
      _ctrl.reverse().then((_) {
        if (mounted) widget.onDismissed();
      });
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Positioned(
      bottom: mq.viewPadding.bottom + 96,
      left: 0,
      right: 0,
      child: Center(
        child: FadeTransition(
          opacity: _ctrl,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.35),
              end: Offset.zero,
            ).animate(_ctrl),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xE6161F1A),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: widget.error
                      ? const Color(0x99FF8D86)
                      : const Color(0x33F6F1E4),
                ),
                boxShadow: const [
                  BoxShadow(color: Color(0x66000000), blurRadius: 14),
                ],
              ),
              child: Text(
                widget.message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: widget.error
                      ? const Color(0xFFFFB3AD)
                      : ChalkColors.cream,
                  fontSize: 13.5,
                  height: 1.5,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
