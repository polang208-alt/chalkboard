import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/stroke.dart';
import 'app_palette.dart';
import 'chalk_presets.dart';
import 'chalk_theme.dart';
import 'chrome/chrome_types.dart';

/// 单支粉笔的绘制件：粉笔盒、紧凑工具坞共用同一套外形。
class ChalkStick extends StatelessWidget {
  final Color color;
  final double width;
  final double height;
  final double angle;
  final int seed;

  const ChalkStick({
    super.key,
    required this.color,
    required this.width,
    required this.height,
    this.angle = 0,
    this.seed = 0,
  });

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: angle * math.pi / 180,
      child: SizedBox(
        width: width,
        height: height,
        child: CustomPaint(painter: _ChalkStickPainter(color: color, seed: seed)),
      ),
    );
  }
}

/// 毡面板擦的实体外形。紧凑工具坞和展开的粉笔盒共用，避免两处长得不一样。
class EraserGlyph extends StatelessWidget {
  final double width;
  final double height;

  const EraserGlyph({super.key, this.width = 31, this.height = 22});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: const Color(0x52CFC7A8)),
        boxShadow: const [
          BoxShadow(
              color: Color(0x99665F4A), offset: Offset(0, 3), blurRadius: 0),
          BoxShadow(
              color: Color(0x40172317), blurRadius: 4, offset: Offset(0, 5)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: Column(
          children: [
            Expanded(
              flex: 16,
              child: CustomPaint(
                painter: _FeltPainter(),
                child: Container(color: const Color(0xFFC1A3A9)),
              ),
            ),
            Container(height: 1, color: const Color(0xAA5C4B38)),
            Expanded(
              flex: 5,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xFF8B8377), Color(0xFF726A5E)],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 展开的粉笔盒：用户预设的粉笔（颜色 × 粗细），可增删改。
///
/// 它不常驻画布，只在用户点当前粉笔/工具坞时浮出；选完立刻收起。
/// 支数超过一屏时横向滚动；点一支选中，长按一支编辑，末尾「＋」新增。
class ChalkTray extends StatelessWidget {
  final Tool tool;
  final List<ChalkPreset> presets;
  final int activeChalk;
  final ValueChanged<int> onPickChalk;

  /// 长按某支 → 编辑（调色 / 粗细 / 改名 / 删除）。
  final ValueChanged<int> onEditChalk;

  /// 新增一支；null = 已达上限（不显示「＋」）。
  final VoidCallback? onAddChalk;

  const ChalkTray({
    super.key,
    required this.tool,
    required this.presets,
    required this.activeChalk,
    required this.onPickChalk,
    required this.onEditChalk,
    this.onAddChalk,
  });

  @override
  Widget build(BuildContext context) {
    final labels = chalkShortLabels(presets);
    final p = AppPaletteScope.of(context);
    final light = ChromeSurfaceTone.of(context) == Brightness.light;
    return Semantics(
      container: true,
      label: '粉笔盒，${presets.length} 支粉笔，选一支开始写；长按可编辑',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        // 「＋」固定在右侧、不参与滚动：粉笔再多它也始终完整可见；
        // 粉笔列表放得下就居中，放不下才横向滚动。
        child: Row(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: constraints.maxWidth),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < presets.length; i++)
                          _chalkButton(i, labels[i], p, light),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (onAddChalk != null) _addButton(p, light),
          ],
        ),
      ),
    );
  }

  Widget _chalkButton(int i, String label, AppPalette p, bool light) {
    final preset = presets[i];
    final selected = tool == Tool.chalk && i == activeChalk;
    final w = chalkStickWidth(preset);
    final h = chalkStickHeight(preset);
    final labelColor = selected
        ? (light ? p.label : ChalkColors.cream)
        : (light ? p.secondaryLabel : const Color(0xFFC1CAB7));
    return Semantics(
      button: true,
      selected: selected,
      label: '${preset.name}，${chalkSizeText(preset)}，${selected ? '已选中' : '未选中'}，长按编辑',
      child: GestureDetector(
        key: ValueKey('chalk-$i'),
        behavior: HitTestBehavior.opaque,
        onTap: () => onPickChalk(i),
        onLongPress: () => onEditChalk(i),
        child: SizedBox(
          width: 44,
          height: 72,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              color: selected
                  ? (light ? p.accentWash : const Color(0x12F6F1E4))
                  : const Color(0x00F6F1E4),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Column(
              children: [
                const SizedBox(height: 5),
                Expanded(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: AnimatedSlide(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOut,
                      offset: selected ? const Offset(0, -0.08) : Offset.zero,
                      child: ChalkStick(
                        color: preset.color,
                        width: w,
                        height: h,
                        angle: chalkStickAngle(i),
                        seed: i,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: labelColor,
                    fontSize: 12,
                    height: 1.1,
                    fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                  ),
                ),
                const SizedBox(height: 4),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: selected ? 14 : 0,
                  height: 2,
                  decoration: BoxDecoration(
                    color: light ? p.accent : ChalkColors.cream,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 2),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _addButton(AppPalette p, bool light) {
    return Semantics(
      button: true,
      label: '添加一支粉笔',
      child: GestureDetector(
        key: const Key('chalk-add'),
        behavior: HitTestBehavior.opaque,
        onTap: onAddChalk,
        child: SizedBox(
          width: 44,
          height: 72,
          child: Column(
            children: [
              const SizedBox(height: 5),
              Expanded(
                child: Center(
                  child: Icon(Icons.add,
                      size: 22,
                      color: light ? p.icon : const Color(0x99F6F1E4)),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '添加',
                style: TextStyle(
                    color: light ? p.secondaryLabel : const Color(0xFFC1CAB7),
                    fontSize: 12,
                    height: 1.1),
              ),
              const SizedBox(height: 6),
            ],
          ),
        ),
      ),
    );
  }
}

/// 毡面板擦按钮：按下时下沉 1pt，选中时留出浅色轮廓。
class EraserButton extends StatefulWidget {
  final bool active;
  final VoidCallback onTap;

  const EraserButton({super.key, required this.active, required this.onTap});

  @override
  State<EraserButton> createState() => _EraserButtonState();
}

class _EraserButtonState extends State<EraserButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPaletteScope.of(context);
    final light = ChromeSurfaceTone.of(context) == Brightness.light;
    return Semantics(
      button: true,
      selected: widget.active,
      label: '板擦，切换擦除工具',
      child: GestureDetector(
        key: const Key('eraser'),
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          width: 44,
          height: 44,
          transform: Matrix4.translationValues(0, _down ? 1 : 0, 0),
          decoration: BoxDecoration(
            color: widget.active
                ? (light ? palette.accentWash : const Color(0x1AF6F1E4))
                : const Color(0x00F6F1E4),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: widget.active
                  ? (light ? palette.chipBorder : const Color(0x66D9D9BA))
                  : const Color(0x00D9D9BA),
            ),
          ),
          alignment: Alignment.center,
          child: Transform.rotate(
            angle: -9 * math.pi / 180,
            child: const EraserGlyph(),
          ),
        ),
      ),
    );
  }
}

/// 毡面纹理：细竖纹 + 顶沿反光，让板擦不像一块塑料。
class _FeltPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final stripe = Paint()
      ..color = const Color(0x55AA8D93)
      ..strokeWidth = 0.9;
    for (var x = 2.0; x < size.width; x += 2.6) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), stripe);
    }
    canvas.drawLine(
      const Offset(0, 0.6),
      Offset(size.width, 0.6),
      Paint()
        ..color = const Color(0x40FFFFFF)
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 粉笔头：不规则端面 + 轻微磨损，不用规则圆点冒充粉笔。
class _ChalkStickPainter extends CustomPainter {
  final Color color;
  final int seed;

  _ChalkStickPainter({required this.color, required this.seed});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final rect = Rect.fromLTWH(0.5, 1.0, w - 1.0, h - 2.0);
    final radius = math.min(1.6, w * 0.34);
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    // 粉笔是搁在槽上的实体：先落一层短投影，再画粉笔。
    canvas.drawShadow(
        path.shift(const Offset(0, 1.2)), const Color(0x66000000), 1.6, false);
    final shade = Color.lerp(color, const Color(0xFF000000), 0.10)!;
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color, shade],
        ).createShader(rect),
    );

    // 侧面暗边 + 顶部磨出的斜切高光（不是撕纸边）。
    canvas.save();
    canvas.clipPath(path);
    canvas.drawRect(
      Rect.fromLTWH(w * 0.80, 0, w * 0.22, h),
      Paint()..color = const Color(0x14000000),
    );
    canvas.drawPath(
      Path()
        ..moveTo(w * 0.06, h * 0.13)
        ..lineTo(w * 0.92, h * 0.03)
        ..lineTo(w * 0.92, h * 0.10)
        ..lineTo(w * 0.06, h * 0.20)
        ..close(),
      Paint()..color = const Color(0x26FFFFFF),
    );
    // 磨损端：斜切一小片浅色，暗示被写过。
    final rnd = math.Random(seed * 97 + 13);
    for (var i = 0; i < 4; i++) {
      final dy = h * (0.14 + rnd.nextDouble() * 0.7);
      canvas.drawCircle(
        Offset(w * (0.2 + rnd.nextDouble() * 0.5), dy),
        0.55,
        Paint()..color = const Color(0x33FFFFFF),
      );
    }
    canvas.drawLine(
      Offset(w * 0.12, h * 0.95),
      Offset(w * 0.88, h * 0.95),
      Paint()
        ..color = const Color(0x2E000000)
        ..strokeWidth = 0.9,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ChalkStickPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.seed != seed;
}
