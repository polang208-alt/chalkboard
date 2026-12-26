import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/widgets.dart' show Color;

import '../ai/ai_storage.dart' as kv;
import 'chalk_theme.dart';

/// 传统黑板色。画布始终是深色系，保证浅色粉笔与状态栏图标清晰。
enum BoardTone {
  /// 黑色：偏暖炭黑，像磨旧的石板黑。
  black('black', '黑色', Color(0xFF121615), Color(0xFF050807),
      Color(0xFF2C3530), 0x11),

  /// 墨绿色（默认）：沿用原来最熟悉的深绿黑板底色。
  inkGreen('ink_green', '墨绿色', ChalkColors.board, Color(0xFF0B130E),
      Color(0xFF35483B), 0x22),

  /// 深绿色：比墨绿更亮、更偏校园黑板绿。
  deepGreen('deep_green', '深绿色', Color(0xFF234233), Color(0xFF10241A),
      Color(0xFF446B54), 0x33),

  /// 中灰色：传统水泥灰/石英灰黑板。
  mediumGray('medium_gray', '中灰色', Color(0xFF505753), Color(0xFF2E3431),
      Color(0xFF77807A), 0x44);

  const BoardTone(
    this.id,
    this.label,
    this.base,
    this.edge,
    this.highlight,
    this.textureSeed,
  );

  /// 持久化用稳定标识（不要改已有值，否则旧设置读不回来）。
  final String id;
  final String label;

  /// 画布底色 / 顶栏与页面底色。
  final Color base;

  /// 暗角、边缘阴影与板擦沟槽阴影。
  final Color edge;

  /// 纹理高光、细尘与上光。
  final Color highlight;

  /// 纹理生成种子：同一底色也能得到不同的云斑/尘痕分布。
  final int textureSeed;

  /// 浮在黑板上的工具坞 / 粉笔盒表面：以中性炭灰为底、混入当前板色，
  /// 换黑板色时跟着变，同时保持深色表面让浅色粉笔与图标始终清晰。
  Color get panel => Color.lerp(base, const Color(0xFF3F4442), 0.42)!;

  /// 浮层上再抬升一级的胶囊 / 选中卡片（比 [panel] 略亮）。
  Color get panelRaised =>
      Color.lerp(panel, const Color(0xFFFFFFFF), 0.09)!;

  /// 浮层细描边：带一点当前板的高光色，随板色变化。
  Color get panelEdge =>
      Color.lerp(panel, highlight, 0.5)!.withValues(alpha: 0.34);
}

const String kBoardToneKey = 'appearance.board_tone.v1';

/// 当前黑板色；由 [loadBoardTone]（随 [loadAppearance]）启动读入。
final ValueNotifier<BoardTone> boardTone =
    ValueNotifier<BoardTone>(BoardTone.inkGreen);

void loadBoardTone() {
  final saved = kv.read(kBoardToneKey);
  boardTone.value = BoardTone.values.firstWhere(
    (t) => t.id == saved,
    orElse: () => BoardTone.inkGreen,
  );
}

/// 落盘并立刻生效；画布、顶栏、缩略图监听 [boardTone] 跟着换。
void saveBoardTone(BoardTone tone) {
  boardTone.value = tone;
  kv.write(kBoardToneKey, tone.id);
}
