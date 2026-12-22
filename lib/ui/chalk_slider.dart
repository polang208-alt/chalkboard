import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';

import 'app_palette.dart';

/// 带渐变轨道的轻量滑条。
///
/// 原生 [CupertinoSlider] 的轨道只有单一 activeColor，无法表达
/// “色相 / 饱和度 / 明度”的差异；这里用一条渐变轨道 + 小圆点 thumb，
/// 既保留拖动/点按/分档，又让用户一眼看出当前调的是哪一维。
class ChalkSlider extends StatelessWidget {
  final double value;
  final double min;
  final double max;
  final ValueChanged<double>? onChanged;
  final int? divisions;
  final List<Color> gradient;
  final String? semanticLabel;
  final String? valueLabel;
  final double height;

  const ChalkSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.gradient,
    this.onChanged,
    this.divisions,
    this.semanticLabel,
    this.valueLabel,
    this.height = 44,
  });

  double _snap(double raw) {
    var v = raw.clamp(min, max).toDouble();
    final d = divisions;
    if (d != null && d > 0) {
      final step = (max - min) / d;
      v = min + ((v - min) / step).round() * step;
    }
    return v.clamp(min, max).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPaletteScope.of(context);
    final t = ((value.clamp(min, max) - min) / (max - min)).clamp(0.0, 1.0);
    const thumb = 22.0;
    const trackH = 6.0;

    return Semantics(
      label: semanticLabel,
      value: valueLabel,
      child: LayoutBuilder(builder: (context, constraints) {
        final width =
            constraints.hasBoundedWidth ? constraints.maxWidth : 220.0;
        final usable = math.max(1.0, width - thumb);
        final x = thumb / 2 + usable * t;

        void update(Offset local) {
          if (onChanged == null) return;
          final raw = ((local.dx - thumb / 2) / usable).clamp(0.0, 1.0);
          onChanged!(_snap(min + raw * (max - min)));
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => update(d.localPosition),
          onHorizontalDragStart: (d) => update(d.localPosition),
          onHorizontalDragUpdate: (d) => update(d.localPosition),
          child: SizedBox(
            width: width,
            height: height,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Positioned(
                  left: thumb / 2,
                  right: thumb / 2,
                  child: Container(
                    height: trackH,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: gradient),
                      borderRadius: BorderRadius.circular(trackH / 2),
                      border: Border.all(
                        color: p.separator.withValues(alpha: 0.85),
                        width: 0.5,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: x - thumb / 2,
                  child: Container(
                    width: thumb,
                    height: thumb,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFFFF),
                      shape: BoxShape.circle,
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x33000000),
                          blurRadius: 3,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }),
    );
  }
}
