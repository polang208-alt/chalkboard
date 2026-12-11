import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../engine/stroke.dart';
import 'chalk_presets.dart';
import 'chalk_theme.dart';
import 'chalk_tray.dart';

/// 紧凑工具坞：默认只占 56pt，一条安静的深色板岩。
///
/// 创作时画布是主角。当前粉笔、板擦、撤销、AI 四件事留在手边；
/// 板号/缩放/模式全部回到顶栏标题 sheet，七支粉笔收进按需展开的粉笔盒。
class CompactDock extends StatelessWidget {
  final Tool tool;
  final List<ChalkPreset> presets;
  final int activeChalk;
  final bool trayOpen;
  final bool aiBusy;
  final bool aiMenuOpen;

  /// 撤销/重做可用态：不可用时按钮压暗（而不是消失，位置不跳动）。
  final bool canUndo;
  final bool canRedo;

  final VoidCallback onOpenTray;
  final VoidCallback onToggleEraser;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback onAi;

  /// 显式进入专注：隐藏顶栏与工具坞，只留恢复把手。
  final VoidCallback onFocus;

  /// AI 按钮按下/抬起：无限画布用它启动「按住按钮 + 画布拖动」手势助手。
  final VoidCallback? onAiPressStart;
  final VoidCallback? onAiPressEnd;

  const CompactDock({
    super.key,
    required this.tool,
    required this.presets,
    required this.activeChalk,
    required this.trayOpen,
    required this.aiBusy,
    required this.aiMenuOpen,
    required this.canUndo,
    required this.canRedo,
    required this.onOpenTray,
    required this.onToggleEraser,
    required this.onUndo,
    required this.onRedo,
    required this.onAi,
    required this.onFocus,
    this.onAiPressStart,
    this.onAiPressEnd,
  });

  static const double height = 56;

  String get _label {
    if (tool == Tool.eraser) return '板擦';
    if (presets.isEmpty) return '粉笔';
    return presets[activeChalk.clamp(0, presets.length - 1)].name;
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: '工具坞，当前 $_label',
      child: Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 5),
        decoration: BoxDecoration(
          color: const Color(0xF2161F1A),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0x1FF6F1E4)),
          boxShadow: const [
            BoxShadow(
                color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6)),
          ],
        ),
        child: Row(
          children: [
            Expanded(child: _chalkChip()),
            _divider(),
            EraserButton(active: tool == Tool.eraser, onTap: onToggleEraser),
            _undoRedoButton(
              key: const Key('undo'),
              icon: CupertinoIcons.arrow_uturn_left,
              label: '撤销上一笔',
              color: const Color(0xFFC2CBB9),
              enabled: canUndo,
              onTap: onUndo,
            ),
            _undoRedoButton(
              key: const Key('redo'),
              icon: CupertinoIcons.arrow_uturn_right,
              label: '重做刚撤销的一笔',
              color: const Color(0xFFC2CBB9),
              enabled: canRedo,
              onTap: onRedo,
            ),
            _iconButton(
              key: const Key('focus-enter'),
              icon: CupertinoIcons.arrow_up_left_arrow_down_right,
              label: '进入专注模式',
              color: const Color(0xFFC2CBB9),
              onTap: onFocus,
            ),
            _aiButton(),
          ],
        ),
      ),
    );
  }

  Widget _chalkChip() {
    final eraser = tool == Tool.eraser;
    if (presets.isEmpty) return const SizedBox(width: 20, height: 44);
    final i = activeChalk.clamp(0, presets.length - 1);
    final chalk = presets[i];
    return Semantics(
      button: true,
      label: eraser ? '当前板擦，打开粉笔盒选笔' : '当前$_label，打开粉笔盒',
      child: GestureDetector(
        key: const Key('dock-chalk'),
        behavior: HitTestBehavior.opaque,
        onTap: onOpenTray,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color:
                trayOpen ? const Color(0x14F6F1E4) : const Color(0x00F6F1E4),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 20,
                child: Center(
                  child: eraser
                      ? Transform.rotate(
                          angle: -9 * math.pi / 180,
                          child: const EraserGlyph(width: 20, height: 14),
                        )
                      : ChalkStick(
                          color: chalk.color,
                          width: chalkMiniWidth(chalk),
                          height: 21,
                          angle: chalkStickAngle(i),
                          seed: i,
                        ),
                ),
              ),
              const SizedBox(width: 8),
              // 放不下时整体缩小而不是省略号截断：ellipsis 正好会吃掉档位数字
              // （「深红10…」读起来像错的档位）。
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _label,
                    maxLines: 1,
                    style: TextStyle(
                      color:
                          eraser ? const Color(0xFFB7B59B) : ChalkColors.cream,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.1,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                trayOpen
                    ? CupertinoIcons.chevron_down
                    : CupertinoIcons.chevron_up,
                size: 11,
                color: ChalkColors.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _divider() {
    return Container(
      width: 1,
      height: 20,
      margin: const EdgeInsets.symmetric(horizontal: 3),
      color: const Color(0x24F6F1E4),
    );
  }

  Widget _iconButton({
    Key? key,
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, size: 19, color: color),
        ),
      ),
    );
  }

  /// 撤销/重做：不可用时压暗且不响应点击（位置常驻，不跳动）。
  Widget _undoRedoButton({
    Key? key,
    required IconData icon,
    required String label,
    required Color color,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      label: label,
      enabled: enabled,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(
              icon,
              size: 19,
              color: enabled ? color : const Color(0x4DC2CBB9)),
        ),
      ),
    );
  }

  Widget _aiButton() {
    final icon = aiMenuOpen ? CupertinoIcons.xmark : CupertinoIcons.sparkles;
    return Listener(
      onPointerDown: (_) => onAiPressStart?.call(),
      onPointerUp: (_) => onAiPressEnd?.call(),
      onPointerCancel: (_) => onAiPressEnd?.call(),
      child: Semantics(
        button: true,
        label: 'AI 助手，本地模型状态与操作',
        child: GestureDetector(
          key: const Key('ai-fab'),
          behavior: HitTestBehavior.opaque,
          onTap: aiBusy ? null : onAi,
          child: Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: aiMenuOpen
                  ? const Color(0x1F9FD8E8)
                  : const Color(0x009FD8E8),
              borderRadius: BorderRadius.circular(11),
            ),
            child: aiBusy
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: ChalkColors.cyan),
                  )
                : Icon(icon, size: 19, color: ChalkColors.cyan),
          ),
        ),
      ),
    );
  }
}
