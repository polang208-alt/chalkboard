import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../engine/stroke.dart';
import 'studio_mode.dart';

/// 粉笔盒（初始不可见，双指轻点呼出）：
/// 预设粉笔 ≤7 支（颜色 × 粗细）+ 1 块刷子；
/// 上行为模式上下文（板组页码 / 无限缩放）。AI 入口独立在右下角。
class ChalkTray extends StatelessWidget {
  final StudioMode mode;
  final Tool tool;
  final List<StrokeStyle> chalks;
  final int activeChalk;
  final int boardCount;
  final int currentPage;
  final int zoomPercent;
  final VoidCallback onZoomFit;
  final ValueChanged<int> onPickChalk;
  final VoidCallback onToggleEraser;
  final VoidCallback onAddBoard;
  final VoidCallback onImportImage;
  final ValueChanged<int> onJumpBoard;

  const ChalkTray({
    super.key,
    required this.mode,
    required this.tool,
    required this.chalks,
    required this.activeChalk,
    required this.boardCount,
    required this.currentPage,
    required this.zoomPercent,
    required this.onZoomFit,
    required this.onPickChalk,
    required this.onToggleEraser,
    required this.onAddBoard,
    required this.onImportImage,
    required this.onJumpBoard,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: const Color(0xF01F1E1B),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0x2EFFFFFF)),
        boxShadow: const [
          BoxShadow(color: Color(0x66000000), blurRadius: 16, offset: Offset(0, 4)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 行1：模式上下文（板码/缩放）
          Row(
            children: [
              if (mode == StudioMode.paged) ...[
                for (var i = 0; i < boardCount; i++) _boardDot(i),
                const SizedBox(width: 8),
                Text('${currentPage + 1}/$boardCount',
                    style: const TextStyle(color: Colors.white38, fontSize: 11)),
                const SizedBox(width: 4),
                _iconBtn(CupertinoIcons.add, onAddBoard),
              ] else ...[
                _iconBtn(CupertinoIcons.fullscreen, onZoomFit),
                const SizedBox(width: 6),
                Text('$zoomPercent%',
                    style: const TextStyle(color: Colors.white38, fontSize: 11)),
              ],
            ],
          ),
          const SizedBox(height: 8),
          // 行2：预设粉笔（颜色 × 粗细）+ 刷子
          Row(
            children: [
              for (var i = 0; i < chalks.length; i++) _chalkDot(i),
              const SizedBox(width: 8),
              Container(width: 1, height: 22, color: const Color(0x33FFFFFF)),
              const SizedBox(width: 8),
              _eraserBtn(),
              const SizedBox(width: 4),
              _iconBtn(CupertinoIcons.photo, onImportImage),
            ],
          ),
        ],
      ),
    );
  }

  Widget _boardDot(int i) {
    final active = i == currentPage;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onJumpBoard(i),
      child: Container(
        // 板点视觉仅 7×7，触控区 24×28（页码点为次级入口：主路径是双指滑动/数字提示）
        width: 24,
        height: 28,
        alignment: Alignment.center,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: active ? 20 : 7,
          height: 7,
          decoration: BoxDecoration(
            color: active ? Colors.white : const Color(0x52FFFFFF),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    );
  }

  Widget _chalkDot(int i) {
    final selected = tool == Tool.chalk && i == activeChalk;
    final st = chalks[i];
    final dia = (10.0 + (st.size - 4.5) * 1.2).clamp(8.0, 18.0).toDouble();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onPickChalk(i),
      child: Container(
        // 40×40 触控目标（密集工具行的务实值，HIG 建议 44；视觉仅内圆）
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? Colors.white : const Color(0x00FFFFFF),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Container(
          width: dia,
          height: dia,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: st.color,
            boxShadow: selected
                ? const [BoxShadow(color: Color(0x40FFFFFF), blurRadius: 7)]
                : null,
          ),
        ),
      ),
    );
  }

  Widget _eraserBtn() {
    final active = tool == Tool.eraser;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onToggleEraser,
      child: Container(
        width: 44,
        height: 44,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(11),
          color: active ? const Color(0x38FFFFFF) : const Color(0x14FFFFFF),
          border: Border.all(
            color: active ? Colors.white : const Color(0x00FFFFFF),
            width: active ? 1.5 : 1,
          ),
        ),
        alignment: Alignment.center,
        child: SizedBox(
          width: 22,
          height: 14,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Column(
              children: [
                Expanded(child: Container(color: const Color(0xFFE8A0B4))),
                Expanded(child: Container(color: const Color(0xFFB7C1C8))),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _iconBtn(IconData icon, VoidCallback cb) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: cb,
      child: Container(
        // 44×44 触控目标（HIG 最小值）
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(11),
          color: const Color(0x14FFFFFF),
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: 18, color: Colors.white70),
      ),
    );
  }
}
