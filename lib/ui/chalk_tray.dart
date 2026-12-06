import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/stroke.dart';
import 'chalk_theme.dart';

/// 七支粉笔的元信息；顺序与 [Home] 里的预设绑定。
///
/// 这支粉笔在粉笔盒、紧凑工具坞和语义标签里必须是同一个名字和同一种颜色，
/// 所以元信息只定义在这一处。
typedef ChalkInfo = ({
  String name,
  String short,
  String colorWord,
  String? widthWord,
  double angle,
});

const List<ChalkInfo> chalkMeta = [
  (name: '白粉笔 · 细', short: '细', colorWord: '白', widthWord: '细', angle: -4),
  (name: '白粉笔 · 中', short: '中', colorWord: '白', widthWord: '中', angle: 2),
  (name: '白粉笔 · 粗', short: '粗', colorWord: '白', widthWord: '粗', angle: -2),
  (name: '黄粉笔', short: '黄', colorWord: '黄', widthWord: null, angle: 4),
  (name: '粉色粉笔', short: '粉', colorWord: '粉', widthWord: null, angle: -3),
  (name: '蓝粉笔', short: '蓝', colorWord: '蓝', widthWord: null, angle: 2),
  (name: '绿粉笔', short: '绿', colorWord: '绿', widthWord: null, angle: -3),
];

const List<double> chalkStickWidth = [5, 9, 14, 10, 10, 10, 10];
const List<double> chalkStickHeight = [23, 31, 39, 30, 33, 31, 34];

String chalkWidthWord(int i) => switch (i) {
      0 => '细',
      1 => '中',
      2 => '粗',
      _ => '',
    };

String chalkSizeText(StrokeStyle st) =>
    '${st.size.toStringAsFixed(st.size % 1 == 0 ? 0 : 1)} 画布单位';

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

/// 展开的粉笔盒：七支可辨认的实体粉笔。
///
/// 它不再常驻画布，只在用户点当前粉笔/工具坞时浮出；选完立刻收起。
class ChalkTray extends StatelessWidget {
  final Tool tool;
  final List<StrokeStyle> chalks;
  final int activeChalk;
  final ValueChanged<int> onPickChalk;

  const ChalkTray({
    super.key,
    required this.tool,
    required this.chalks,
    required this.activeChalk,
    required this.onPickChalk,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: '粉笔盒，七支粉笔，选一支开始写',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [ChalkColors.shelfTop, ChalkColors.shelf],
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: ChalkColors.shelfEdge),
          boxShadow: const [
            BoxShadow(
                color: Color(0x400E160F), blurRadius: 18, offset: Offset(0, 8)),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < chalks.length && i < chalkMeta.length; i++)
              _chalkButton(i),
          ],
        ),
      ),
    );
  }

  Widget _chalkButton(int i) {
    final selected = tool == Tool.chalk && i == activeChalk;
    final m = chalkMeta[i];
    final st = chalks[i];
    final w = chalkStickWidth[i];
    final h = chalkStickHeight[i];
    return Semantics(
      button: true,
      selected: selected,
      label: '${m.name}，${i < 3 ? '${chalkWidthWord(i)}，' : ''}'
          '${chalkSizeText(st)}，${selected ? '已选中' : '未选中'}',
      child: GestureDetector(
        key: ValueKey('chalk-$i'),
        behavior: HitTestBehavior.opaque,
        onTap: () => onPickChalk(i),
        child: SizedBox(
          width: 44,
          height: 72,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              color: selected ? const Color(0x12F6F1E4) : const Color(0x00F6F1E4),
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
                        color: st.color,
                        width: w,
                        height: h,
                        angle: m.angle,
                        seed: i,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  m.short,
                  style: TextStyle(
                    color:
                        selected ? ChalkColors.cream : const Color(0xFFC1CAB7),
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
                    color: ChalkColors.cream,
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
                ? const Color(0x1AF6F1E4)
                : const Color(0x00F6F1E4),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: widget.active
                  ? const Color(0x66D9D9BA)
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
