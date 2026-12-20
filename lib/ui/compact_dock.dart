import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../engine/stroke.dart';
import 'app_palette.dart';
import 'chalk_presets.dart';
import 'chalk_theme.dart';
import 'chalk_tray.dart';
import 'chrome/chrome_types.dart';

/// 紧凑工具坞：默认只占 56pt，容器由父级 ChromeGlass 提供。
///
/// 创作时画布是主角。当前粉笔、板擦、撤销、AI 四件事留在手边；
/// 板号/缩放/模式全部回到顶栏标题 sheet，七支粉笔收进按需展开的粉笔盒。
class CompactDock extends StatelessWidget {
  final Tool tool;
  final List<ChalkPreset> presets;
  final int activeChalk;
  final bool trayOpen;
  final bool aiBusy;

  /// 撤销/重做可用态：不可用时按钮压暗（而不是消失，位置不跳动）。
  final bool canUndo;
  final bool canRedo;

  final VoidCallback onOpenTray;
  final VoidCallback onToggleEraser;
  final VoidCallback onUndo;
  final VoidCallback onRedo;

  /// 单击 AI 钮：弹出输入框（自定义指令）。
  final VoidCallback onAi;

  /// 长按 AI 钮：智能完善当前板（快捷方式，不弹窗）。null = 不识别长按。
  final VoidCallback? onAiLongPress;

  /// 显式进入专注：隐藏顶栏与工具坞，只留恢复把手。
  final VoidCallback onFocus;

  const CompactDock({
    super.key,
    required this.tool,
    required this.presets,
    required this.activeChalk,
    required this.trayOpen,
    required this.aiBusy,
    required this.canUndo,
    required this.canRedo,
    required this.onOpenTray,
    required this.onToggleEraser,
    required this.onUndo,
    required this.onRedo,
    required this.onAi,
    required this.onFocus,
    this.onAiLongPress,
  });

  static const double height = 56;

  String get _label {
    if (tool == Tool.eraser) return '板擦';
    if (presets.isEmpty) return '粉笔';
    return presets[activeChalk.clamp(0, presets.length - 1)].name;
  }

  @override
  Widget build(BuildContext context) {
    // 工具坞浮在 ChromeGlass 上：原生玻璃跟 app 深浅走，cupertino 卡片固定深绿。
    // 前景色按表面的实际明暗取（ChromeSurfaceTone），不能只认黑板色板——
    // 浅色玻璃上的奶油白文字几乎看不见。
    final p = AppPaletteScope.of(context);
    final light = ChromeSurfaceTone.of(context) == Brightness.light;
    final labelColor = light ? p.label : ChalkColors.cream;
    final iconColor = light ? p.icon : const Color(0xFFC2CBB9);
    final disabledColor =
        light ? p.tertiaryLabel.withValues(alpha: 0.45) : const Color(0x4DC2CBB9);
    return Semantics(
      container: true,
      label: '工具坞，当前 $_label',
      child: Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 5),
        // 宽度按内容收缩（横屏不再拉成整条）；放不下时粉笔名先缩小。
        // 父级要给松约束（home 的 _studioDock 用 Center + ConstrainedBox）：
        // 被 tight 宽度撑满时，粉笔名会重新吃掉剩余空间。
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(fit: FlexFit.loose, child: _chalkChip(p, labelColor, light)),
            _divider(p, light),
            EraserButton(active: tool == Tool.eraser, onTap: onToggleEraser),
            _undoRedoButton(
              key: const Key('undo'),
              icon: CupertinoIcons.arrow_uturn_left,
              label: '撤销上一笔',
              color: iconColor,
              disabledColor: disabledColor,
              enabled: canUndo,
              onTap: onUndo,
            ),
            _undoRedoButton(
              key: const Key('redo'),
              icon: CupertinoIcons.arrow_uturn_right,
              label: '重做刚撤销的一笔',
              color: iconColor,
              disabledColor: disabledColor,
              enabled: canRedo,
              onTap: onRedo,
            ),
            _iconButton(
              key: const Key('focus-enter'),
              icon: CupertinoIcons.arrow_up_left_arrow_down_right,
              label: '进入专注模式',
              color: iconColor,
              onTap: onFocus,
            ),
            _aiButton(p, light),
          ],
        ),
      ),
    );
  }

  Widget _chalkChip(AppPalette p, Color labelColor, bool light) {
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
            color: trayOpen
                ? (light ? p.accentWash : const Color(0x14F6F1E4))
                : const Color(0x00F6F1E4),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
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
                      color: eraser
                          ? (light ? p.secondaryLabel : const Color(0xFFB7B59B))
                          : labelColor,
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
                color: light ? p.tertiaryLabel : ChalkColors.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _divider(AppPalette p, bool light) {
    return Container(
      width: 1,
      height: 20,
      margin: const EdgeInsets.symmetric(horizontal: 3),
      color: light
          ? p.separator.withValues(alpha: 0.7)
          : const Color(0x24F6F1E4),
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
    required Color disabledColor,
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
          child: Icon(icon, size: 19, color: enabled ? color : disabledColor),
        ),
      ),
    );
  }

  Widget _aiButton(AppPalette p, bool light) {
    final color = light ? p.ai : ChalkColors.cyan;
    return Semantics(
      button: true,
      label: 'AI 对话：单击打开，长按智能完善当前板',
      child: GestureDetector(
        key: const Key('ai-fab'),
        behavior: HitTestBehavior.opaque,
        onTap: aiBusy ? null : onAi,
        onLongPress: (aiBusy || onAiLongPress == null) ? null : onAiLongPress,
        child: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0x009FD8E8),
            borderRadius: BorderRadius.circular(11),
          ),
          child: aiBusy
              ? SizedBox(
                  width: 17,
                  height: 17,
                  child: CircularProgressIndicator(strokeWidth: 2, color: color),
                )
              : Icon(CupertinoIcons.sparkles, size: 19, color: color),
        ),
      ),
    );
  }
}
