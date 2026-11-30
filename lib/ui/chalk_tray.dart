import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../ai/ai_collaborator.dart' show AiPhase;
import '../engine/stroke.dart';
import 'studio_mode.dart';

/// 粉笔盒（初始不可见，双指轻点呼出）：
/// 预设粉笔 ≤7 支（颜色 × 粗细）+ 1 块刷子；
/// 上行为模式上下文（板组页码 / 无限缩放）与 AI 入口。
class ChalkTray extends StatelessWidget {
  final StudioMode mode;
  final Tool tool;
  final List<StrokeStyle> chalks;
  final int activeChalk;
  final int boardCount;
  final int currentPage;
  final int zoomPercent;
  final VoidCallback onZoomFit;
  final AiPhase aiPhase;
  final bool aiArmed; // v0.3 标记模式：待用户画标记（圈 / ? / → / ×）
  final ValueChanged<int> onPickChalk;
  final VoidCallback onToggleEraser;
  final VoidCallback onAssist;
  final VoidCallback onAddBoard;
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
    required this.aiPhase,
    required this.aiArmed,
    required this.onPickChalk,
    required this.onToggleEraser,
    required this.onAssist,
    required this.onAddBoard,
    required this.onJumpBoard,
  });

  static const _aiColor = Color(0xFF9FD8E8);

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
          // 行1：模式上下文（板码/缩放）+ AI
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
              const Spacer(),
              _aiBtn(),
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
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.symmetric(horizontal: 3),
        width: active ? 20 : 7,
        height: 7,
        decoration: BoxDecoration(
          color: active ? Colors.white : const Color(0x52FFFFFF),
          borderRadius: BorderRadius.circular(4),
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
        margin: const EdgeInsets.symmetric(horizontal: 2),
        width: 28,
        height: 28,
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
        width: 38,
        height: 34,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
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
        width: 34,
        height: 32,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: const Color(0x14FFFFFF),
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: 17, color: Colors.white70),
      ),
    );
  }

  Widget _aiBtn() {
    final busy = aiPhase != AiPhase.idle;
    final armed = aiArmed && !busy;
    final label = armed
        ? '标记…'
        : aiPhase == AiPhase.writing
            ? 'AI…'
            : aiPhase == AiPhase.thinking
                ? 'AI …'
                : 'AI';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: busy ? null : onAssist, // armed 态再点 = 取消
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: armed
              ? const Color(0x4D9FD8E8)
              : busy
                  ? const Color(0x339FD8E8)
                  : const Color(0x149FD8E8),
          border: Border.all(
            color: armed
                ? Colors.white
                : busy
                    ? const Color(0xCC9FD8E8)
                    : const Color(0x559FD8E8),
            width: armed ? 1.5 : 1,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            color: armed ? Colors.white : _aiColor,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
