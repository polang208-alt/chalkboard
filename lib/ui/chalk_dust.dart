import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';

import '../engine/stroke.dart';

/// 粉笔屑的生成与物理模拟（纯逻辑，不依赖 Widget，便于测试）。
///
/// 视觉层，不写进文档、不进撤销栈；粉笔抬起后粒子会继续下落并淡出。
/// 只在真人粉笔书写时产生（AI 执笔和板擦不产生）。
class ChalkDustField {
  ChalkDustField({math.Random? random, this.maxParticles = 160})
      : _rng = random ?? math.Random(11);

  final math.Random _rng;
  final int maxParticles;
  final List<ChalkDustParticle> particles = [];

  Stroke? _tracked;
  int _seen = 0;
  ui.Offset? _last;
  double _along = 0;

  void clear() {
    particles.clear();
    _tracked = null;
    _seen = 0;
    _last = null;
    _along = 0;
  }

  void _resetStroke() {
    _tracked = null;
    _seen = 0;
    _last = null;
    _along = 0;
  }

  /// 同步引擎当前的活跃笔画；随笔画增长沿途生成粉笔屑。
  void sync(
    Stroke? active,
    ui.Offset Function(ui.Offset point) toScreen,
  ) {
    if (active == null ||
        active.style.eraser ||
        active.author != StrokeAuthor.human ||
        active.points.isEmpty) {
      if (_tracked != null) _resetStroke();
      return;
    }
    if (!identical(active, _tracked)) {
      _tracked = active;
      _seen = active.points.length;
      _last = toScreen(active.points.last.pos);
      _along = 0;
      return;
    }
    final points = active.points;
    if (points.length <= _seen) {
      if (points.length < _seen) {
        _seen = points.length;
        _last = toScreen(points.last.pos);
      }
      return;
    }
    final size = active.style.size.clamp(2.0, 20.0);
    final spacing = math.max(3.4, 7.4 - size * 0.34);
    var prev = _last;
    for (var i = _seen; i < points.length; i++) {
      final cur = toScreen(points[i].pos);
      if (prev != null) {
        final d = cur - prev;
        final len = d.distance;
        if (len > 0.5) {
          _along += len;
          while (_along >= spacing) {
            _along -= spacing;
            final t = _rng.nextDouble();
            _spawn(prev + d * t, d, active.style, size);
            if (_rng.nextDouble() < 0.32 &&
                particles.length < maxParticles) {
              _spawn(prev + d * _rng.nextDouble(), d, active.style, size);
            }
          }
        }
      }
      prev = cur;
    }
    _seen = points.length;
    _last = prev;
  }

  void _spawn(ui.Offset point, ui.Offset segment, StrokeStyle style, double s) {
    if (particles.length >= maxParticles) return;
    final len = segment.distance;
    final dir = len > 0.001 ? segment / len : ui.Offset.zero;
    final along = (_rng.nextDouble() - 0.5) * s * 0.55;
    final across = (_rng.nextDouble() - 0.5) * s * 0.78;
    final r3 = _rng.nextDouble();
    final r4 = _rng.nextDouble();
    final size = 0.55 + r3 * r3 * 1.55 * (0.8 + s / 20.0);
    particles.add(ChalkDustParticle(
      pos: ui.Offset(
        point.dx + dir.dx * along - dir.dy * across,
        point.dy + dir.dy * along + dir.dx * across + s * 0.12,
      ),
      vel: ui.Offset(
        dir.dx * 22 + (_rng.nextDouble() - 0.5) * 34,
        12 + r3 * 38 + math.max(0.0, dir.dy) * 18,
      ),
      size: size,
      age: 0,
      life: 0.45 + r4 * 0.55,
      color: style.color,
      alpha: 0.36 + _rng.nextDouble() * 0.44,
      elongated: _rng.nextDouble() < 0.22,
      rotation: _rng.nextDouble() * math.pi,
    ));
  }

  /// 推进粒子物理并移除已淡出的粒子；返回是否仍有存活粒子。
  bool update(double dt) {
    if (particles.isEmpty) return false;
    final drag = math.exp(-1.6 * dt);
    for (final p in particles) {
      p.age += dt;
      p.vel = ui.Offset(p.vel.dx * drag, p.vel.dy + 165 * dt);
      p.pos += p.vel * dt;
    }
    particles.removeWhere((p) => p.age >= p.life);
    return particles.isNotEmpty;
  }
}

/// 画布上的粉笔屑层：监听引擎 + 自带 ticker 让粒子在抬笔后继续下落淡出。
///
/// 只做视觉叠加；尊重系统「减弱动态效果」。分页与无限画布共用。
class ChalkDustOverlay extends StatefulWidget {
  final Listenable engine;

  /// 当前活跃笔画（分页：`engine.active`；无限：`engine.doc.active`）。
  final Stroke? Function() readActive;

  /// 世界坐标 → 屏幕坐标（分页为恒等变换，无限画布走相机）。
  final ui.Offset Function(ui.Offset point) toScreen;

  const ChalkDustOverlay({
    super.key,
    required this.engine,
    required this.readActive,
    required this.toScreen,
  });

  @override
  State<ChalkDustOverlay> createState() => _ChalkDustOverlayState();
}

class _ChalkDustOverlayState extends State<ChalkDustOverlay>
    with SingleTickerProviderStateMixin {
  final ChalkDustField _field = ChalkDustField();
  late final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  late final ChalkDustPainter _painter;
  Ticker? _ticker;
  Duration _lastElapsed = Duration.zero;
  bool _enabled = true;

  @override
  void initState() {
    super.initState();
    _painter = ChalkDustPainter(particles: _field.particles, repaint: _frame);
    widget.engine.addListener(_onEngine);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disabled = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (disabled == !_enabled) return;
    _enabled = !disabled;
    if (!_enabled) {
      _field.clear();
      _frame.value++;
      _stopTicker();
    }
  }

  @override
  void didUpdateWidget(covariant ChalkDustOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.engine != widget.engine) {
      oldWidget.engine.removeListener(_onEngine);
      widget.engine.addListener(_onEngine);
      _field.clear();
      _frame.value++;
      _stopTicker();
    }
  }

  @override
  void dispose() {
    widget.engine.removeListener(_onEngine);
    _ticker?.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _stopTicker() {
    final t = _ticker;
    if (t != null && t.isActive) t.stop();
    _lastElapsed = Duration.zero;
  }

  void _ensureTicker() {
    final ticker = _ticker ??= createTicker(_onTick);
    if (!ticker.isActive) {
      _lastElapsed = Duration.zero;
      ticker.start();
    }
  }

  void _onEngine() {
    if (!_enabled) return;
    _field.sync(widget.readActive(), widget.toScreen);
    if (_field.particles.isNotEmpty) _ensureTicker();
  }

  void _onTick(Duration elapsed) {
    if (_field.particles.isEmpty) {
      _stopTicker();
      return;
    }
    final raw = (elapsed - _lastElapsed).inMicroseconds / 1000000.0;
    _lastElapsed = elapsed;
    if (raw <= 0) return;
    final alive = _field.update(math.min(raw, 0.05));
    _frame.value++;
    if (!alive) _stopTicker();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: IgnorePointer(
        child: CustomPaint(
          painter: _painter,
          size: ui.Size.infinite,
        ),
      ),
    );
  }
}

/// 一颗粉笔屑（屏幕坐标、逻辑像素/秒）。
class ChalkDustParticle {
  ChalkDustParticle({
    required this.pos,
    required this.vel,
    required this.size,
    required this.age,
    required this.life,
    required this.color,
    required this.alpha,
    required this.elongated,
    required this.rotation,
  });

  ui.Offset pos;
  ui.Offset vel;
  final double size;
  double age;
  final double life;
  final ui.Color color;
  final double alpha;
  final bool elongated;
  final double rotation;
}

/// 粉笔屑绘制器：小圆粒 + 少量短屑，随寿命淡出。
class ChalkDustPainter extends CustomPainter {
  final List<ChalkDustParticle> particles;

  ChalkDustPainter({required this.particles, required Listenable repaint})
      : super(repaint: repaint);

  @override
  void paint(ui.Canvas canvas, ui.Size size) {
    if (particles.isEmpty) return;
    final paint = ui.Paint()..isAntiAlias = true;
    for (final p in particles) {
      final t = (p.age / p.life).clamp(0.0, 1.0);
      final alpha = (p.alpha * (1.0 - t)).clamp(0.0, 1.0);
      if (alpha <= 0.01) continue;
      paint.color = p.color.withValues(alpha: alpha);
      final radius = p.size * (1.0 - 0.25 * t);
      if (p.elongated) {
        canvas.save();
        canvas.translate(p.pos.dx, p.pos.dy);
        canvas.rotate(p.rotation + t * 0.8);
        final rect = ui.Rect.fromCenter(
          center: ui.Offset.zero,
          width: radius * 2.8,
          height: radius * 1.15,
        );
        canvas.drawRRect(
          ui.RRect.fromRectAndRadius(rect, ui.Radius.circular(radius * 0.55)),
          paint,
        );
        canvas.restore();
      } else {
        canvas.drawCircle(p.pos, radius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant ChalkDustPainter oldDelegate) =>
      oldDelegate.particles != particles;
}
