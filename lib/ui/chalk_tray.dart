import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/stroke.dart';
import 'app_palette.dart';
import 'board_tone.dart';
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
        child: CustomPaint(
          painter: _ChalkStickPainter(color: color, seed: seed),
        ),
      ),
    );
  }
}

/// 毡面板擦的实体外形。紧凑工具坞和展开的粉笔盒共用，避免两处长得不一样。
///
/// 参照实物：粉红毛毡擦面（细竖纹 + 顶沿高光 + 圆润倒角），下接灰色多孔
/// 海绵底，整体带一点贴地投影。
class EraserGlyph extends StatelessWidget {
  final double width;
  final double height;

  const EraserGlyph({super.key, this.width = 32, this.height = 22});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        boxShadow: const [
          BoxShadow(
            color: Color(0x8A000000),
            offset: Offset(0, 2.5),
            blurRadius: 0,
          ),
          BoxShadow(
            color: Color(0x55000000),
            blurRadius: 6,
            offset: Offset(0, 4),
          ),
        ],
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0x2EFFFFFF), width: 0.7),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3.4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 13,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFFE7B6BE),
                      Color(0xFFD29BA5),
                      Color(0xFFB87E8A),
                    ],
                    stops: [0.0, 0.58, 1.0],
                  ),
                ),
                child: CustomPaint(
                  painter: _FeltPainter(),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
            // 毡面与海绵之间的压合缝：上暗下亮，有一点厚度。
            Container(
              height: math.max(1.4, height * 0.075),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xAA8A5A68),
                    Color(0x669C7F84),
                    Color(0x40A6A095),
                  ],
                ),
              ),
            ),
            Expanded(
              flex: 7,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF958F84),
                      Color(0xFF807A6F),
                      Color(0xFF69645C),
                    ],
                  ),
                ),
                child: CustomPaint(
                  painter: _SpongePainter(),
                  child: const SizedBox.expand(),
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
/// 参照图里的胶囊托盘：一排直立的圆柱粉笔，各自脚下有一小堆同色粉笔灰；
/// 选中的一支有抬起的圆角卡片与底部短白线；右侧竖分隔线后是圆形「＋」。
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

  static const double _buttonHeight = 84;

  @override
  Widget build(BuildContext context) {
    final labels = chalkShortLabels(presets);
    final p = AppPaletteScope.of(context);
    final light = ChromeSurfaceTone.of(context) == Brightness.light;
    final tone = boardTone.value;
    return Semantics(
      container: true,
      label: '粉笔盒，${presets.length} 支粉笔，选一支开始写；长按可编辑',
      child: CustomPaint(
        key: const Key('chalk-tray-surface'),
        painter: _ChalkTrayPainter(light: light, panel: tone.panel),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 7, 6, 7),
          // 「＋」固定在右侧、不参与滚动：粉笔再多它也始终完整可见；
          // 粉笔列表放得下就居中，放不下才横向滚动。
          child: Row(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: constraints.maxWidth,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (var i = 0; i < presets.length; i++)
                            _chalkButton(i, labels[i], p, light, tone),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (onAddChalk != null) ...[
                _trayDivider(p, light),
                _addButton(p, light, tone),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _chalkButton(
    int i,
    String label,
    AppPalette p,
    bool light,
    BoardTone tone,
  ) {
    final preset = presets[i];
    final selected = tool == Tool.chalk && i == activeChalk;
    final w = chalkStickWidth(preset);
    final h = chalkStickHeight(preset);
    final labelColor = selected
        ? (light ? p.label : ChalkColors.cream)
        : (light ? p.secondaryLabel : const Color(0xFFC3CBC8));
    return Semantics(
      button: true,
      selected: selected,
      label:
          '${preset.name}，${chalkSizeText(preset)}，${selected ? '已选中' : '未选中'}，长按编辑',
      child: Pressable(
        key: ValueKey('chalk-$i'),
        haptic: false,
        onTap: () => onPickChalk(i),
        onLongPress: () => onEditChalk(i),
        child: SizedBox(
          width: 44,
          height: _buttonHeight,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 170),
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              color: selected
                  ? (light ? p.accentWash : tone.panelRaised)
                  : const Color(0x00000000),
              borderRadius: BorderRadius.circular(17),
              border: Border.all(
                color: selected
                    ? (light
                          ? p.accent.withValues(alpha: 0.45)
                          : const Color(0x40FFFFFF))
                    : const Color(0x00FFFFFF),
                width: 0.9,
              ),
              boxShadow: selected && !light
                  ? const [
                      BoxShadow(
                        color: Color(0x3D000000),
                        blurRadius: 10,
                        offset: Offset(0, 3),
                      ),
                    ]
                  : null,
            ),
            child: Column(
              children: [
                const SizedBox(height: 4),
                Expanded(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: AnimatedSlide(
                      duration: const Duration(milliseconds: 170),
                      curve: Curves.easeOut,
                      offset: selected ? const Offset(0, -0.05) : Offset.zero,
                      child: _ChalkWithDust(
                        color: preset.color,
                        width: w,
                        height: h,
                        angle: chalkStickAngle(i),
                        seed: i,
                        highlighted: selected,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 5),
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
                const SizedBox(height: 3),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 170),
                  width: selected ? 16 : 0,
                  height: 2.5,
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

  Widget _trayDivider(AppPalette p, bool light) {
    return Container(
      width: 1,
      height: 42,
      margin: const EdgeInsets.symmetric(horizontal: 2),
      color: light
          ? p.separator.withValues(alpha: 0.65)
          : const Color(0x2BFFFFFF),
    );
  }

  Widget _addButton(AppPalette p, bool light, BoardTone tone) {
    return Semantics(
      button: true,
      label: '添加一支粉笔',
      child: Pressable(
        key: const Key('chalk-add'),
        haptic: false,
        onTap: onAddChalk,
        child: SizedBox(
          width: 44,
          height: _buttonHeight,
          child: Center(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: light
                    ? p.chip
                    : Color.lerp(tone.panel, const Color(0xFFFFFFFF), 0.07),
                border: Border.all(
                  color: light ? p.chipBorder : const Color(0x3DFFFFFF),
                  width: 1,
                ),
                boxShadow: light
                    ? null
                    : const [
                        BoxShadow(
                          color: Color(0x2E000000),
                          blurRadius: 5,
                          offset: Offset(0, 2),
                        ),
                      ],
              ),
              child: Icon(
                Icons.add,
                size: 21,
                color: light ? p.icon : const Color(0xD9F6F1E4),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 粉笔 + 脚下的一小堆粉笔灰。灰堆放在粉笔后面，底座附近自然散开。
class _ChalkWithDust extends StatelessWidget {
  const _ChalkWithDust({
    required this.color,
    required this.width,
    required this.height,
    required this.angle,
    required this.seed,
    required this.highlighted,
  });

  final Color color;
  final double width;
  final double height;
  final double angle;
  final int seed;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 38,
      height: 54,
      child: Stack(
        alignment: Alignment.bottomCenter,
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 13,
            child: CustomPaint(
              painter: _ChalkDustPainter(
                color: color,
                seed: seed,
                highlighted: highlighted,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: ChalkStick(
              color: color,
              width: width,
              height: math.min(height, 50),
              angle: angle,
              seed: seed,
            ),
          ),
        ],
      ),
    );
  }
}

/// 毡面板擦按钮：按下时下沉 1pt，选中时留出圆角浅底。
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
    final tone = boardTone.value;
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
                ? (light ? palette.accentWash : tone.panelRaised)
                : const Color(0x00000000),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: widget.active
                  ? (light ? palette.chipBorder : const Color(0x40FFFFFF))
                  : const Color(0x00000000),
              width: 0.9,
            ),
          ),
          alignment: Alignment.center,
          child: Transform.rotate(
            angle: -10 * math.pi / 180,
            child: const EraserGlyph(),
          ),
        ),
      ),
    );
  }
}

/// 粉笔盒的玻璃表面叠层：顶部柔光、极淡横向拉丝与内沿高光。
/// 容器本身（随黑板色变化的深色胶囊、边框和投影）由 [ChromeGlass] 负责。
class _ChalkTrayPainter extends CustomPainter {
  _ChalkTrayPainter({required this.light, required this.panel});

  final bool light;
  final Color panel;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rr = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular(size.height / 2),
    );
    canvas.save();
    canvas.clipRRect(rr);

    // 上亮下暗的玻璃高光，让胶囊有一点体积。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: light
              ? const [Color(0x14FFFFFF), Color(0x00FFFFFF), Color(0x14000000)]
              : const [Color(0x14FFFFFF), Color(0x00FFFFFF), Color(0x24000000)],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(rect),
    );

    // 极淡的横向拉丝纹（不像之前的木盒/绿漆，只是一点点磨砂质感）。
    final grain = Paint()
      ..strokeWidth = 1
      ..color = light ? const Color(0x0D000000) : const Color(0x0AFFFFFF);
    for (var y = 6.0; y < size.height; y += 7.0) {
      final dy = math.sin(y * 0.43) * 0.5;
      canvas.drawLine(
        Offset(14, y + dy),
        Offset(size.width - 14, y - dy),
        grain,
      );
    }

    // 底部回光：与面板同色系的一点柔和提亮，避免纯黑压边。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -0.15),
          radius: 0.9,
          colors: [
            panel.withValues(alpha: 0.0),
            Color.lerp(
              panel,
              const Color(0xFF000000),
              0.3,
            )!.withValues(alpha: 0.16),
          ],
        ).createShader(rect),
    );
    canvas.restore();

    // 内沿一圈细高光，顶部稍亮、底部收暗。
    canvas.drawRRect(
      rr.deflate(0.7),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: light
              ? const [Color(0x66FFFFFF), Color(0x1A000000)]
              : const [Color(0x38FFFFFF), Color(0x14FFFFFF)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _ChalkTrayPainter oldDelegate) =>
      oldDelegate.light != light || oldDelegate.panel != panel;
}

/// 粉笔脚下的粉笔灰：一个柔和的灰堆 + 有疏密变化的颗粒。
class _ChalkDustPainter extends CustomPainter {
  _ChalkDustPainter({
    required this.color,
    required this.seed,
    required this.highlighted,
  });

  final Color color;
  final int seed;
  final bool highlighted;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final rand = math.Random(seed * 131 + 47);
    final centerX = w / 2;
    final baseY = h - 1.5;
    final dustColor = Color.lerp(color, const Color(0xFFF7F2E7), 0.35)!;

    // 底部柔和的灰堆（中间厚、两边薄）。
    final mound = Rect.fromCenter(
      center: Offset(centerX, baseY - 1.6),
      width: w * 0.72,
      height: h * 0.46,
    );
    canvas.drawOval(
      mound,
      Paint()
        ..color = dustColor.withValues(alpha: highlighted ? 0.19 : 0.14)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.8),
    );

    // 细颗粒：一部分落在堆上，一部分向左右散开。
    final particle = Paint();
    for (var i = 0; i < 30; i++) {
      final spread = (rand.nextDouble() + rand.nextDouble() - 1.0);
      final x = centerX + spread * w * 0.44;
      final lift = rand.nextDouble();
      final y = baseY - lift * lift * (h * 0.48) - rand.nextDouble() * 0.6;
      final r = 0.28 + rand.nextDouble() * 0.62;
      final bright = rand.nextBool();
      final baseAlpha = highlighted ? 0.30 : 0.24;
      final alpha = (baseAlpha + rand.nextDouble() * 0.34)
          .clamp(0.0, 0.78)
          .toDouble();
      particle.color =
          (bright
                  ? dustColor
                  : Color.lerp(dustColor, const Color(0xFF000000), 0.28)!)
              .withValues(alpha: alpha);
      canvas.drawCircle(Offset(x, y), r, particle);
    }
  }

  @override
  bool shouldRepaint(covariant _ChalkDustPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.seed != seed ||
      oldDelegate.highlighted != highlighted;
}

/// 毡面纹理：细竖纹 + 顶沿反光 + 底部微暗，让板擦不像一块塑料。
class _FeltPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final stripe = Paint()
      ..color = const Color(0x33A36F7C)
      ..strokeWidth = 0.8;
    for (var x = 1.2; x < size.width; x += 2.2) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), stripe);
    }
    // 顶部柔和高光。
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, math.min(2.4, size.height * 0.36)),
      Paint()
        ..shader =
            LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: const [Color(0x6BFFFFFF), Color(0x00FFFFFF)],
            ).createShader(
              Rect.fromLTWH(
                0,
                0,
                size.width,
                math.min(2.4, size.height * 0.36),
              ),
            ),
    );
    // 左侧一点倒角亮边。
    canvas.drawLine(
      const Offset(0.6, 1.4),
      Offset(0.6, size.height - 1),
      Paint()
        ..color = const Color(0x26FFFFFF)
        ..strokeWidth = 0.8,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 海绵底：灰底上的深浅孔洞。
class _SpongePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rand = math.Random(71);
    for (var i = 0; i < 34; i++) {
      final x = rand.nextDouble() * size.width;
      final y = rand.nextDouble() * size.height;
      final dark = rand.nextBool();
      final r = 0.35 + rand.nextDouble() * 0.62;
      canvas.drawCircle(
        Offset(x, y),
        r,
        Paint()
          ..color = (dark ? const Color(0x59000000) : const Color(0x33FFFFFF))
              .withValues(alpha: dark ? 0.26 : 0.16),
      );
    }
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
    final radius = math.min(w * 0.42, 2.4);
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    final rnd = math.Random(seed * 97 + 13);

    // 搁在托盘上的短投影。
    canvas.drawShadow(
      path.shift(const Offset(0.3, 1.5)),
      const Color(0x66000000),
      2.4,
      false,
    );

    // 圆柱体横向明暗：左缘压暗、偏左一条亮带、右缘收暗。
    final lit = Color.lerp(color, const Color(0xFFFFFFFF), 0.28)!;
    final shade = Color.lerp(color, const Color(0xFF000000), 0.30)!;
    final edgeShade = Color.lerp(color, const Color(0xFF000000), 0.17)!;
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

    // 侧边磨损的浅凹：用同色系暗影而不是真的挖洞，避免露出背景像脏点。
    if (w >= 6.0) {
      final nickR = math.min(w * 0.16, 0.85);
      final nickX = rnd.nextBool()
          ? rect.right - nickR * 0.35
          : rect.left + nickR * 0.35;
      final nickY = rect.top + rect.height * (0.32 + rnd.nextDouble() * 0.32);
      canvas.drawCircle(
        Offset(nickX, nickY),
        nickR,
        Paint()
          ..color = Color.lerp(color, const Color(0xFF000000), 0.34)!
              .withValues(alpha: 0.45),
      );
    }

    // 顶端书写磨面：不规则的斜切浅色端，不是统一圆角。
    final tipH = math.max(2.2, rect.height * (0.075 + rnd.nextDouble() * 0.04));
    final tip = Path()
      ..moveTo(rect.left - 1, rect.top - 1)
      ..lineTo(rect.right + 1, rect.top - 1)
      ..lineTo(
        rect.right + 1,
        rect.top + tipH * (0.58 + rnd.nextDouble() * 0.3),
      )
      ..lineTo(rect.left + rect.width * 0.55, rect.top + tipH)
      ..lineTo(
        rect.left - 1,
        rect.top + tipH * (0.68 + rnd.nextDouble() * 0.26),
      )
      ..close();
    canvas.drawPath(
      tip,
      Paint()
        ..color = Color.lerp(
          color,
          const Color(0xFFFFFFFF),
          0.44,
        )!.withValues(alpha: 0.78),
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
      Offset(glint, rect.top + tipH + 1.6),
      Offset(glint, rect.bottom - rect.height * 0.22),
      Paint()
        ..color = const Color(0x40FFFFFF)
        ..strokeWidth = math.max(0.6, w * 0.09)
        ..strokeCap = StrokeCap.round,
    );

    // 磨损细屑 / 粉笔灰颗粒（细粉笔不画，避免糊成脏点）。
    if (w >= 4.8) {
      final speck = Paint();
      for (var i = 0; i < 7; i++) {
        final x = rect.left + rect.width * (0.18 + rnd.nextDouble() * 0.64);
        final y =
            rect.top +
            tipH +
            2 +
            rnd.nextDouble() * math.max(0.5, rect.height - tipH - 4);
        speck.color =
            (i.isEven ? const Color(0x33FFFFFF) : const Color(0x1F000000))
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
