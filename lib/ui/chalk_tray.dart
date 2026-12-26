import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/stroke.dart';
import 'app_palette.dart';
import 'chalk_presets.dart';
import 'chalk_theme.dart';
import 'chrome/chrome_types.dart';
import 'pressable.dart';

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
      child: CustomPaint(
        key: const Key('chalk-tray-surface'),
        painter: _ChalkTrayPainter(light: light),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 9, 8, 7),
          // 「＋」固定在右侧、不参与滚动：粉笔再多它也始终完整可见；
          // 粉笔列表放得下就居中，放不下才横向滚动。
          child: Row(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints:
                          BoxConstraints(minWidth: constraints.maxWidth),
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
      child: Pressable(
        key: ValueKey('chalk-$i'),
        haptic: false,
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
                  ? (light ? p.accentWash : const Color(0x16F6F1E4))
                  : const Color(0x00F6F1E4),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected
                    ? (light
                        ? p.accent.withValues(alpha: 0.45)
                        : const Color(0x36F6F1E4))
                    : const Color(0x00F6F1E4),
                width: 1,
              ),
              boxShadow: selected && !light
                  ? const [
                      BoxShadow(
                        color: Color(0x24000000),
                        blurRadius: 6,
                        offset: Offset(0, 2),
                      ),
                    ]
                  : null,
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
      child: Pressable(
        key: const Key('chalk-add'),
        haptic: false,
        onTap: onAddChalk,
        child: SizedBox(
          width: 44,
          height: 72,
          child: Column(
            children: [
              const SizedBox(height: 5),
              Expanded(
                child: Center(
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: light
                          ? const Color(0x0F000000)
                          : const Color(0x10FFFFFF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: light
                            ? const Color(0x26000000)
                            : const Color(0x2EF6F1E4),
                      ),
                    ),
                    child: Icon(Icons.add,
                        size: 18,
                        color: light ? p.icon : const Color(0xB3F6F1E4)),
                  ),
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

/// 粉笔盒内托：拉丝板面 + 凹槽 + 槽内粉笔灰，像一只搁在画布上的实体粉笔盒。
class _ChalkTrayPainter extends CustomPainter {
  _ChalkTrayPainter({required this.light});

  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rr = RRect.fromRectAndRadius(
        rect.deflate(1), const Radius.circular(14));
    canvas.save();
    canvas.clipRRect(rr);

    // 盒身：上亮下暗的哑光漆面（深色是墨绿漆，浅色是暖木/象牙色）。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: light
              ? const [Color(0xFFF8F5ED), Color(0xFFEFEADD), Color(0xFFE5DFD0)]
              : const [Color(0xFF303F35), Color(0xFF28362D), Color(0xFF1D2922)],
          stops: const [0, 0.58, 1],
        ).createShader(rect),
    );

    // 细微横向拉丝/木纹。
    final grain = Paint()
      ..strokeWidth = 1
      ..color = (light ? const Color(0xFF7A6F58) : const Color(0xFFFFFFFF))
          .withValues(alpha: light ? 0.045 : 0.026);
    for (var y = 6.0; y < size.height; y += 9.0) {
      final dy = math.sin(y * 0.37) * 0.7;
      canvas.drawLine(
          Offset(10, y + dy), Offset(size.width - 10, y - dy), grain);
    }

    // 顶沿一线反光。
    canvas.drawLine(
      const Offset(10, 2),
      Offset(size.width - 10, 2),
      Paint()
        ..strokeWidth = 1
        ..color =
            light ? const Color(0xB3FFFFFF) : const Color(0x18FFFFFF),
    );

    // 凹槽：粉笔搁在这里，槽底比盒面略深，上沿内阴影 + 下沿亮边。
    final grooveTop = size.height * 0.455;
    final grooveBottom = size.height * 0.635;
    final grooveRect = Rect.fromLTWH(
        10, grooveTop, size.width - 20, grooveBottom - grooveTop);
    final grr =
        RRect.fromRectAndRadius(grooveRect, const Radius.circular(5));
    canvas.drawRRect(
      grr,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: light
              ? const [Color(0xFFCEC6B5), Color(0xFFDED8CA)]
              : const [Color(0xFF0F1813), Color(0xFF1B2720)],
        ).createShader(grooveRect),
    );
    canvas.drawLine(
      Offset(14, grooveTop + 0.8),
      Offset(size.width - 14, grooveTop + 0.8),
      Paint()
        ..strokeWidth = 1.6
        ..color = const Color(0x5C000000),
    );
    canvas.drawLine(
      Offset(14, grooveBottom - 0.7),
      Offset(size.width - 14, grooveBottom - 0.7),
      Paint()
        ..strokeWidth = 1.1
        ..color =
            light ? const Color(0xB3FFFFFF) : const Color(0x22FFFFFF),
    );

    // 槽里零星的粉笔灰与短屑。
    final rand = math.Random(29);
    final dust = Paint();
    for (var i = 0; i < 30; i++) {
      final x = 16 + rand.nextDouble() * (size.width - 32);
      final y =
          grooveTop + 2 + rand.nextDouble() * (grooveBottom - grooveTop - 4);
      final base = light ? 0.16 : 0.18;
      dust.color = const Color(0xFFF6F1E4)
          .withValues(alpha: base + rand.nextDouble() * (light ? 0.14 : 0.18));
      canvas.drawCircle(Offset(x, y), 0.42 + rand.nextDouble() * 0.82, dust);
    }

    // 底角淡淡的粉笔灰雾。
    for (final corner in [0.0, size.width]) {
      final r = size.height * 0.42;
      canvas.drawCircle(
        Offset(corner, size.height * 0.86),
        r,
        Paint()
          ..shader = RadialGradient(colors: [
            const Color(0xFFF6F1E4)
                .withValues(alpha: light ? 0.10 : 0.07),
            const Color(0xFFF6F1E4).withValues(alpha: 0),
          ]).createShader(Rect.fromCircle(
              center: Offset(corner, size.height * 0.86), radius: r)),
      );
    }
    canvas.restore();

    // 内沿细线，收住盒子的边。
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color =
            light ? const Color(0x1A000000) : const Color(0x14F6F1E4),
    );
  }

  @override
  bool shouldRepaint(covariant _ChalkTrayPainter oldDelegate) =>
      oldDelegate.light != light;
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

/// 粉笔：圆柱明暗、磨出的粉笔面、侧边小缺口与细粉笔灰。
class _ChalkStickPainter extends CustomPainter {
  final Color color;
  final int seed;

  _ChalkStickPainter({required this.color, required this.seed});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final rect = Rect.fromLTWH(0.5, 1.0, w - 1.0, h - 2.0);
    final radius = math.min(w * 0.42, 2.0);
    var path = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    final rnd = math.Random(seed * 97 + 13);

    // 用过的小缺口：从侧边扣掉一粒，暗示不是全新塑料条。
    if (w >= 4.8) {
      final chipR = math.min(w * 0.22, 1.1);
      final chipX = rnd.nextBool()
          ? rect.right - chipR * 0.35
          : rect.left + chipR * 0.35;
      final chipY = rect.top + rect.height * (0.3 + rnd.nextDouble() * 0.36);
      final chip = Path()
        ..addOval(Rect.fromCircle(
            center: Offset(chipX, chipY), radius: chipR));
      path = Path.combine(PathOperation.difference, path, chip);
    }

    // 搁在槽上的短投影。
    canvas.drawShadow(path.shift(const Offset(0.3, 1.4)),
        const Color(0x70000000), 2.1, false);

    // 圆柱体横向明暗：左缘压暗、偏左一条亮带、右缘收暗。
    final lit = Color.lerp(color, const Color(0xFFFFFFFF), 0.26)!;
    final shade = Color.lerp(color, const Color(0xFF000000), 0.30)!;
    final edgeShade = Color.lerp(color, const Color(0xFF000000), 0.16)!;
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [edgeShade, lit, color, shade],
          stops: const [0.0, 0.24, 0.58, 1.0],
        ).createShader(rect),
    );

    canvas.save();
    canvas.clipPath(path);

    // 下半部圆弧暗部。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: const [Color(0x00000000), Color(0x26000000)],
          stops: const [0.55, 1.0],
        ).createShader(rect),
    );

    // 顶端书写磨面：不规则的斜切浅色端，不是统一圆角。
    final tipH = math.max(2.0, rect.height * (0.085 + rnd.nextDouble() * 0.04));
    final tip = Path()
      ..moveTo(rect.left - 1, rect.top - 1)
      ..lineTo(rect.right + 1, rect.top - 1)
      ..lineTo(rect.right + 1, rect.top + tipH * (0.58 + rnd.nextDouble() * 0.3))
      ..lineTo(rect.left + rect.width * 0.55, rect.top + tipH)
      ..lineTo(rect.left - 1, rect.top + tipH * (0.68 + rnd.nextDouble() * 0.26))
      ..close();
    canvas.drawPath(
      tip,
      Paint()
        ..color = Color.lerp(color, const Color(0xFFFFFFFF), 0.42)!
            .withValues(alpha: 0.78),
    );
    canvas.drawLine(
      Offset(rect.left, rect.top + tipH * 0.96),
      Offset(rect.right, rect.top + tipH * 0.9),
      Paint()
        ..color = const Color(0x16000000)
        ..strokeWidth = 0.8,
    );

    // 圆柱高光细线。
    final glint = rect.left + rect.width * 0.29;
    canvas.drawLine(
      Offset(glint, rect.top + tipH + 1.4),
      Offset(glint, rect.bottom - rect.height * 0.22),
      Paint()
        ..color = const Color(0x38FFFFFF)
        ..strokeWidth = math.max(0.55, w * 0.085)
        ..strokeCap = StrokeCap.round,
    );

    // 磨损细屑 / 粉笔灰颗粒（细粉笔不画，避免糊成脏点）。
    if (w >= 4.8) {
      final speck = Paint();
      for (var i = 0; i < 6; i++) {
        final x = rect.left + rect.width * (0.18 + rnd.nextDouble() * 0.64);
        final y = rect.top + tipH +
            2 + rnd.nextDouble() * math.max(0.5, rect.height - tipH - 4);
        speck.color = (i.isEven
                ? const Color(0x33FFFFFF)
                : const Color(0x1F000000))
            .withValues(alpha: i.isEven ? 0.2 : 0.12);
        canvas.drawCircle(Offset(x, y), 0.35 + rnd.nextDouble() * 0.32, speck);
      }
    }

    // 底部一点接地暗边。
    canvas.drawLine(
      Offset(rect.left + rect.width * 0.18, rect.bottom - 0.55),
      Offset(rect.right - rect.width * 0.18, rect.bottom - 0.55),
      Paint()
        ..color = const Color(0x30000000)
        ..strokeWidth = 0.9,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ChalkStickPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.seed != seed;
}
