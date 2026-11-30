import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../ai/ai_collaborator.dart' show AiPhase;
import '../engine/stroke.dart';

/// 工作室模式：板组（模式1）/ 无限画布（模式2）。
/// 壳层据此切换 surface；两种引擎互不知道对方存在。
enum StudioMode { paged, infinite }

/// 粉笔盒：模式路由 + 绘图工具。两模式共用，板组/无限相关控件按 mode 显隐。
class ChalkTray extends StatelessWidget {
  final StudioMode mode;
  final ValueChanged<StudioMode> onModeChanged;
  final Tool tool;
  final Color color;
  final double size;
  final int boardCount;
  final int currentPage;
  final int zoomPercent;
  final VoidCallback onZoomFit;
  final AiPhase aiPhase;
  final ValueChanged<Color> onPickColor;
  final ValueChanged<double> onPickSize;
  final VoidCallback onToggleEraser;
  final VoidCallback onUndo;
  final VoidCallback onClear;
  final VoidCallback onBench;
  final VoidCallback onAssist;
  final VoidCallback onAddBoard;
  final ValueChanged<int> onJumpBoard;

  const ChalkTray({
    super.key,
    required this.mode,
    required this.onModeChanged,
    required this.tool,
    required this.color,
    required this.size,
    required this.boardCount,
    required this.currentPage,
    required this.zoomPercent,
    required this.onZoomFit,
    required this.aiPhase,
    required this.onPickColor,
    required this.onPickSize,
    required this.onToggleEraser,
    required this.onUndo,
    required this.onClear,
    required this.onBench,
    required this.onAssist,
    required this.onAddBoard,
    required this.onJumpBoard,
  });

  static const _chalkColors = [
    Color(0xFFF6F1E4), // 白
    Color(0xFFEBD65A), // 黄
    Color(0xFFF2AEC0), // 粉
    Color(0xFFA7C6E9), // 蓝
    Color(0xFFA5D6A8), // 绿
  ];
  static const _chalkSizes = [4.5, 7.0, 11.0];
  static const _sizeDotDia = [7.0, 10.0, 14.0];
  static const _aiColor = Color(0xFF9FD8E8);

  @override
  Widget build(BuildContext context) {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 6),
        child: Container(
          margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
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
              // 行1：模式切换 + 板组页码（或无限缩放）
              Row(
                children: [
                  _modeSegment('板组', StudioMode.paged),
                  _modeSegment('∞', StudioMode.infinite),
                  const SizedBox(width: 8),
                  if (mode == StudioMode.paged) ...[
                    for (var i = 0; i < boardCount; i++) _boardDot(i),
                    const Spacer(),
                    Text('${currentPage + 1}/$boardCount',
                        style: const TextStyle(color: Colors.white38, fontSize: 11)),
                    const SizedBox(width: 8),
                    _iconBtn(CupertinoIcons.add, onAddBoard),
                  ] else ...[
                    const Spacer(),
                    Text('$zoomPercent%',
                        style: const TextStyle(color: Colors.white38, fontSize: 11)),
                    const SizedBox(width: 6),
                    _iconBtn(CupertinoIcons.fullscreen, onZoomFit),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              // 行2：色粉笔 + 粗细（窄屏安全：单独一行）
              Row(
                children: [
                  for (var i = 0; i < _chalkColors.length; i++)
                    _chalkDot(_chalkColors[i]),
                  const SizedBox(width: 8),
                  Container(width: 1, height: 24, color: const Color(0x33FFFFFF)),
                  const SizedBox(width: 8),
                  for (var i = 0; i < _chalkSizes.length; i++)
                    _sizeDot(_chalkSizes[i], _sizeDotDia[i]),
                ],
              ),
              const SizedBox(height: 8),
              // 行3：工具 + AI
              Row(
                children: [
                  _eraserBtn(),
                  _iconBtn(CupertinoIcons.arrow_uturn_left, onUndo),
                  _iconBtn(CupertinoIcons.delete, onClear),
                  _iconBtn(CupertinoIcons.bolt_fill, onBench),
                  const Spacer(),
                  _aiBtn(),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                mode == StudioMode.paged
                    ? '单指 / Apple Pencil 书写 · 双指横滑切板'
                    : '单指书写 · 双指平移+捏合缩放 · 滚轮缩放',
                style: const TextStyle(color: Colors.white30, fontSize: 10.5),
              ),
            ],
          ),
        ),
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

  Widget _chalkDot(Color c) {
    final selected = tool == Tool.chalk && c == color;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onPickColor(c),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 3),
        width: 27,
        height: 27,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: c,
          border: Border.all(
            color: selected ? Colors.white : const Color(0x40FFFFFF),
            width: selected ? 2 : 1,
          ),
          boxShadow: selected
              ? const [BoxShadow(color: Color(0x40FFFFFF), blurRadius: 8)]
              : null,
        ),
      ),
    );
  }

  Widget _sizeDot(double s, double dia) {
    final selected = tool == Tool.chalk && s == size;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onPickSize(s),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 4),
        width: 24,
        height: 24,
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
          decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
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
        width: 36,
        height: 36,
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
        width: 36,
        height: 36,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: const Color(0x14FFFFFF),
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: 18, color: Colors.white70),
      ),
    );
  }

  Widget _aiBtn() {
    final busy = aiPhase != AiPhase.idle;
    final label = aiPhase == AiPhase.writing
        ? 'AI…'
        : aiPhase == AiPhase.thinking
            ? 'AI …'
            : 'AI';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: busy ? null : onAssist,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: busy ? const Color(0x339FD8E8) : const Color(0x149FD8E8),
          border: Border.all(
            color: busy ? const Color(0xCC9FD8E8) : const Color(0x559FD8E8),
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: const TextStyle(
            color: _aiColor,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
