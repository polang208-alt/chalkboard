import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../engine/stroke.dart';
import 'app_palette.dart';
import 'board_tone.dart';
import 'chalk_presets.dart';
import 'chalk_theme.dart';
import 'chalk_tray.dart';
import 'chrome/chrome_types.dart';
import 'pressable.dart';

/// 紧凑工具坞：默认只占 56pt，容器由父级 ChromeGlass 提供（胶囊形深色玻璃）。
///
/// 参照浮在黑板上的实体工具条：左侧是带底座的当前粉笔胶囊，接着是实体板擦、
/// 细竖线分隔的撤销/重做、专注与 AI。粉笔盒按需向上展开。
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
    final p = AppPaletteScope.of(context);
    final light = ChromeSurfaceTone.of(context) == Brightness.light;
    final tone = boardTone.value;
    final labelColor = light ? p.label : ChalkColors.cream;
    final iconColor = light ? p.icon : const Color(0xFFD9DEDA);
    final disabledColor = light
        ? p.tertiaryLabel.withValues(alpha: 0.45)
        : const Color(0x52D9DEDA);
    return Semantics(
      container: true,
      label: '工具坞，当前 $_label',
      child: Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        // 宽度按内容收缩（横屏不再拉成整条）；放不下时粉笔名先缩小。
        // 父级要给松约束（home 的 _studioDock 用 Center + ConstrainedBox）：
        // 被 tight 宽度撑满时，粉笔名会重新吃掉剩余空间。
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              fit: FlexFit.loose,
              child: _chalkChip(p, labelColor, light, tone),
            ),
            const SizedBox(width: 3),
            EraserButton(active: tool == Tool.eraser, onTap: onToggleEraser),
            _divider(p, light, tone),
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
            _divider(p, light, tone),
            _iconButton(
              key: const Key('focus-enter'),
              label: '进入专注模式',
              onTap: onFocus,
              child: _FocusGlyph(color: iconColor),
            ),
            _divider(p, light, tone),
            _aiButton(p, light),
          ],
        ),
      ),
    );
  }

  Widget _chalkChip(
    AppPalette p,
    Color labelColor,
    bool light,
    BoardTone tone,
  ) {
    final eraser = tool == Tool.eraser;
    if (presets.isEmpty) return const SizedBox(width: 20, height: 44);
    final i = activeChalk.clamp(0, presets.length - 1);
    final chalk = presets[i];
    final darkBg = trayOpen
        ? Color.lerp(tone.panelRaised, const Color(0xFFFFFFFF), 0.07)!
        : tone.panelRaised;
    final chipBorder = light
        ? (trayOpen ? p.accent.withValues(alpha: 0.4) : p.chipBorder)
        : (trayOpen ? const Color(0x52FFFFFF) : const Color(0x26FFFFFF));
    return Semantics(
      button: true,
      label: eraser ? '当前板擦，打开粉笔盒选笔' : '当前$_label，打开粉笔盒',
      child: Pressable(
        key: const Key('dock-chalk'),
        haptic: false,
        onTap: onOpenTray,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: light
                ? (trayOpen
                      ? p.accentWash
                      : p.cardPressed.withValues(alpha: 0.7))
                : darkBg,
            borderRadius: BorderRadius.circular(21),
            border: Border.all(color: chipBorder, width: 0.9),
            boxShadow: light
                ? null
                : const [
                    BoxShadow(
                      color: Color(0x36000000),
                      blurRadius: 6,
                      offset: Offset(0, 2),
                    ),
                  ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 16,
                height: 34,
                child: Center(
                  child: eraser
                      ? Transform.rotate(
                          angle: -9 * math.pi / 180,
                          child: const EraserGlyph(width: 21, height: 15),
                        )
                      : ChalkStick(
                          color: chalk.color,
                          width: math.max(6.4, chalkMiniWidth(chalk) * 1.25),
                          height: 31,
                          angle: chalkStickAngle(i) * 0.65,
                          seed: i,
                        ),
                ),
              ),
              const SizedBox(width: 5),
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
                          ? (light ? p.secondaryLabel : const Color(0xFFD6D1BA))
                          : labelColor,
                      fontSize: 13,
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
                size: 10,
                color: light ? p.secondaryLabel : const Color(0xB3E8ECE8),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _divider(AppPalette p, bool light, BoardTone tone) {
    return Container(
      width: 1,
      height: 25,
      margin: const EdgeInsets.symmetric(horizontal: 2),
      color: light
          ? p.separator.withValues(alpha: 0.7)
          : const Color(0x2BFFFFFF),
    );
  }

  Widget _iconButton({
    Key? key,
    required String label,
    required VoidCallback onTap,
    required Widget child,
  }) {
    return Semantics(
      button: true,
      label: label,
      child: Pressable(
        key: key,
        haptic: false,
        onTap: onTap,
        child: SizedBox(width: 44, height: 44, child: Center(child: child)),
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
      child: Pressable(
        key: key,
        haptic: false,
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, size: 20, color: enabled ? color : disabledColor),
        ),
      ),
    );
  }

  Widget _aiButton(AppPalette p, bool light) {
    final color = light ? p.ai : ChalkColors.cyan;
    final icon = Icon(CupertinoIcons.sparkles, size: 21, color: color);
    final painted = light
        ? icon
        : ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (rect) => const LinearGradient(
              begin: Alignment.bottomLeft,
              end: Alignment.topRight,
              colors: [Color(0xFF8BCBFF), Color(0xFFB7A4FF)],
            ).createShader(rect),
            child: icon,
          );
    return Semantics(
      button: true,
      label: 'AI 对话：单击打开，长按智能完善当前板',
      child: Pressable(
        key: const Key('ai-fab'),
        haptic: false,
        onTap: aiBusy ? null : onAi,
        onLongPress: (aiBusy || onAiLongPress == null) ? null : onAiLongPress,
        child: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0x009FD8E8),
            borderRadius: BorderRadius.circular(22),
          ),
          child: aiBusy
              ? SizedBox(
                  width: 17,
                  height: 17,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: color,
                  ),
                )
              : painted,
        ),
      ),
    );
  }
}

/// 专注图标：四个圆角取景框角，呼应参考图里的干净线条。
class _FocusGlyph extends StatelessWidget {
  const _FocusGlyph({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(20, 20),
      painter: _FocusGlyphPainter(color: color),
    );
  }
}

class _FocusGlyphPainter extends CustomPainter {
  const _FocusGlyphPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final arm = math.min(w, h) * 0.23;
    const outset = 2.0;
    final path = Path()
      ..moveTo(outset, outset + arm)
      ..lineTo(outset, outset + 1.5)
      ..quadraticBezierTo(outset, outset, outset + 1.5, outset)
      ..lineTo(outset + arm, outset)
      ..moveTo(w - outset - arm, outset)
      ..lineTo(w - outset - 1.5, outset)
      ..quadraticBezierTo(w - outset, outset, w - outset, outset + 1.5)
      ..lineTo(w - outset, outset + arm)
      ..moveTo(w - outset, h - outset - arm)
      ..lineTo(w - outset, h - outset - 1.5)
      ..quadraticBezierTo(w - outset, h - outset, w - outset - 1.5, h - outset)
      ..lineTo(w - outset - arm, h - outset)
      ..moveTo(outset + arm, h - outset)
      ..lineTo(outset + 1.5, h - outset)
      ..quadraticBezierTo(outset, h - outset, outset, h - outset - 1.5)
      ..lineTo(outset, h - outset - arm);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _FocusGlyphPainter oldDelegate) =>
      oldDelegate.color != color;
}
