import 'dart:math' as math;
import 'dart:ui' as ui;

import 'doodle_router.dart' show DoodleMatch, DoodleRouter, DoodleSeed;

/// 本地场景规划（纯离线）：一句中文 → 多个元素 + 落点区域。
///
/// 这是 AI 意图规划的**本地底座**，也是 AI 不可用时的唯一兜底：
/// 不发任何请求、不调用模型。规则很朴素——把句子里能识别的物体按出现顺序
/// 排进一行或两行网格，天空类元素（上移）与地面类元素（下移）做轻微错位。
class DoodleScenePlanner {
  DoodleScenePlanner._();

  /// 场景元素上限：手机竖屏超过 5 个会挤成一团。
  static const int maxItems = 5;

  /// 天空类元素（往上偏）；其余按地面处理。
  static const Set<String> _sky = {
    'sun',
    'moon',
    'star',
    'cloud',
    'rain',
    'airplane',
    'bird',
    'kite',
    'rainbow',
  };

  /// 一句 → 元素列表（已按槽位排好）。返回空 = 一个词都没识别出来。
  static List<SceneItem> plan({
    required String query,
    required DoodleRouter router,
    required ui.Rect box,
    required int seed,
  }) {
    final matches = router.resolveAll(query, maxItems: maxItems);
    if (matches.isEmpty) return const [];
    final n = matches.length;
    // 单个元素占位：1 个时大一些，多个时按行数收窄。
    final cols = n <= 3 ? n : (n + 1) ~/ 2;
    final rows = n <= 3 ? 1 : 2;
    final cellW = box.width / cols;
    final cellH = box.height / rows;
    final size = math.min(cellW, cellH) * (n == 1 ? 0.72 : 0.78);
    final rng = math.Random(seed);
    final out = <SceneItem>[];
    for (var i = 0; i < n; i++) {
      final m = matches[i];
      final col = i % cols;
      final row = i ~/ cols;
      final cx = box.left + cellW * (col + 0.5);
      var cy = box.top + cellH * (row + 0.5);
      // 天空类上移、其余略下移：同一行里形成前后景层次。
      cy += _sky.contains(m.name) ? -cellH * 0.06 : cellH * 0.05;
      // 轻微抖动，避免机械对齐（可复现）。
      final jx = (rng.nextDouble() * 2 - 1) * cellW * 0.04;
      final jy = (rng.nextDouble() * 2 - 1) * cellH * 0.04;
      final rect = ui.Rect.fromCenter(
        center: ui.Offset(cx + jx, cy + jy),
        width: size,
        height: size,
      );
      out.add(SceneItem(
        match: m,
        rect: rect,
        seed: DoodleSeed(DoodleSeed.hash(m.name, roll: seed + i)),
      ));
    }
    return out;
  }
}

/// 场景里的一个元素：类别 + 落点区域 + 可复现种子。
class SceneItem {
  final DoodleMatch match;
  final ui.Rect rect;
  final DoodleSeed seed;

  const SceneItem({
    required this.match,
    required this.rect,
    required this.seed,
  });

  String get name => match.name;
  String get zh => match.zh;
}
