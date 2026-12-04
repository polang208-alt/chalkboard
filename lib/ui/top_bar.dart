import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import 'studio_mode.dart';

/// 顶部菜单栏（初始不可见，双指轻点呼出）：
/// 项目列表 · 模式切换 · 撤销 · 清板 · 分享 · 基准 · 设置。
/// 基准（onBench）仅 web/调试构建传入——发布版收起来，位置让给分享。
class TopBar extends StatelessWidget {
  final StudioMode mode;
  final ValueChanged<StudioMode> onModeChanged;
  final VoidCallback onProjects;
  final VoidCallback onUndo;
  final VoidCallback onClear;
  final VoidCallback? onShare;
  final VoidCallback? onBench;
  final VoidCallback onSettings;

  const TopBar({
    super.key,
    required this.mode,
    required this.onModeChanged,
    required this.onProjects,
    required this.onUndo,
    required this.onClear,
    this.onShare,
    this.onBench,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xF01F1E1B),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0x2EFFFFFF)),
        boxShadow: const [
          BoxShadow(color: Color(0x66000000), blurRadius: 14, offset: Offset(0, 3)),
        ],
      ),
      child: Row(
        children: [
          _iconBtn(CupertinoIcons.chevron_left, onProjects),
          _modeSegment('板组', StudioMode.paged),
          _modeSegment('∞', StudioMode.infinite),
          const Spacer(),
          _iconBtn(CupertinoIcons.arrow_uturn_left, onUndo),
          _iconBtn(CupertinoIcons.delete, onClear),
          if (onShare != null) _iconBtn(CupertinoIcons.share, onShare!),
          if (onBench != null) _iconBtn(CupertinoIcons.bolt_fill, onBench!),
          _iconBtn(CupertinoIcons.gear_solid, onSettings),
        ],
      ),
    );
  }

  Widget _modeSegment(String label, StudioMode m) {
    final active = mode == m;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onModeChanged(m),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        margin: const EdgeInsets.only(right: 4),
        decoration: BoxDecoration(
          color: active ? const Color(0x38FFFFFF) : const Color(0x0AFFFFFF),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? const Color(0x66FFFFFF) : const Color(0x00FFFFFF),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? Colors.white : Colors.white38,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  /// 44×44pt 触控目标（HIG 最小值）；视觉内部 36×36。
  Widget _iconBtn(IconData icon, VoidCallback cb) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: cb,
      child: Container(
        width: 44,
        height: 44,
        margin: const EdgeInsets.symmetric(horizontal: 0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(11),
          color: const Color(0x14FFFFFF),
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: 20, color: Colors.white70),
      ),
    );
  }
}
