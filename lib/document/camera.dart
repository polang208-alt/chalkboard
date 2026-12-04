import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// 世界 ↔ 屏幕相机。screen = (world - pan) * scale。
///
/// 模式1（板组）不用相机（恒等变换，一屏一板）；
/// 模式2（无限画布）持有可动相机。相机不知道文档存在。
class CanvasCamera extends ChangeNotifier {
  ui.Offset _pan = ui.Offset.zero; // 屏幕原点对应的世界坐标
  double _scale = 1.0;

  static const double minScale = 0.15;
  static const double maxScale = 6.0;

  ui.Offset get pan => _pan;
  double get scale => _scale;

  ui.Offset toScreen(ui.Offset world) => (world - _pan) * _scale;
  ui.Offset toWorld(ui.Offset screen) => screen / _scale + _pan;

  ui.Rect worldToScreen(ui.Rect world) {
    final a = toScreen(world.topLeft);
    final b = toScreen(world.bottomRight);
    return ui.Rect.fromLTRB(a.dx, a.dy, b.dx, b.dy);
  }

  ui.Rect visibleWorld(ui.Size viewport) {
    final a = toWorld(ui.Offset.zero);
    final b = toWorld(ui.Offset(viewport.width, viewport.height));
    return ui.Rect.fromLTRB(a.dx, a.dy, b.dx, b.dy);
  }

  /// 屏幕增量平移（手指向右拖，内容跟手 = 世界向右移）。
  void panBy(ui.Offset screenDelta) {
    _pan -= screenDelta / _scale;
    notifyListeners();
  }

  /// 以屏幕锚点为中心缩放（锚点下的世界坐标保持不动）。
  void zoomAt(ui.Offset screenAnchor, double newScale) {
    final anchorWorld = toWorld(screenAnchor);
    _scale = newScale.clamp(minScale, maxScale).toDouble();
    _pan = anchorWorld - screenAnchor / _scale;
    notifyListeners();
  }

  /// 内容适配视口（留边距，居中）。
  void fit(ui.Rect worldBounds, ui.Size viewport, {double padding = 56}) {
    if (worldBounds.isEmpty || viewport == ui.Size.zero) {
      reset();
      return;
    }
    final sw = (viewport.width - padding * 2) / math.max(1.0, worldBounds.width);
    final sh = (viewport.height - padding * 2) / math.max(1.0, worldBounds.height);
    _scale = math.min(sw, sh).clamp(minScale, 1.5).toDouble();
    final center = worldBounds.center;
    _pan = center - ui.Offset(viewport.width / 2, viewport.height / 2) / _scale;
    notifyListeners();
  }

  void reset() {
    _pan = ui.Offset.zero;
    _scale = 1.0;
    notifyListeners();
  }

  /// 恢复持久化的相机状态（项目加载）。scale 针制在合法域内；
  /// pan 不钳制（无限画布任意位置都合法）。
  void restore(ui.Offset newPan, double newScale) {
    _pan = newPan;
    _scale = newScale.clamp(minScale, maxScale).toDouble();
    notifyListeners();
  }
}
