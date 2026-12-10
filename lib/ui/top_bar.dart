import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import 'chalk_theme.dart';

/// 画布的安静顶栏：只保留三层语义——
/// 黑板柜（导航）、标题/板信息（文档）、更多（次级动作）。
///
/// 撤销/板擦属于高频创作，归底部工具坞；分享/清空/设置属于低频文档动作，
/// 归「更多」。六类动作不再并排等权。
class TopBar extends StatelessWidget {
  final String title;

  /// 标题下方的一行小板信息（第 N 块 · 共 M 块 / 无限画布 · 37%）。
  /// 板号、缩放、模式都收进这里，底部不再常驻板号牌。
  final String subtitle;
  final VoidCallback onCabinet;
  final VoidCallback onTitleTap;
  final VoidCallback onMore;

  const TopBar({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onCabinet,
    required this.onTitleTap,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: SizedBox(
        height: 56,
        child: Row(
          children: [
            _iconButton(
              key: const Key('top-cabinet'),
              icon: CupertinoIcons.square_grid_2x2,
              label: '打开黑板柜',
              onTap: onCabinet,
              size: 19,
            ),
            Expanded(
              child: Center(
                child: Semantics(
                  button: true,
                  label: '$title，打开黑板与模式',
                  child: GestureDetector(
                    key: const Key('top-title'),
                    behavior: HitTestBehavior.opaque,
                    onTap: onTitleTap,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: ChalkColors.cream,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w400,
                                      letterSpacing: -0.2,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                const Icon(CupertinoIcons.chevron_down,
                                    size: 12, color: ChalkColors.muted),
                              ],
                            ),
                            const SizedBox(height: 1),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: ChalkColors.muted,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w400,
                                letterSpacing: 0.1,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _iconButton(
              key: const Key('top-more'),
              icon: CupertinoIcons.ellipsis,
              label: '更多黑板操作',
              onTap: onMore,
              size: 18,
            ),
          ],
        ),
      ),
    );
  }

  /// 44×44 命中；视觉无底、无描边——顶栏是「安静」的。
  Widget _iconButton({
    Key? key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    double size = 20,
  }) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, size: size, color: ChalkColors.cream),
        ),
      ),
    );
  }
}
