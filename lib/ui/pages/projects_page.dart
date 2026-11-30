import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

/// 项目列表（占位页）：多项目空间将随持久化一起落地。
/// 当前展示真实会话数据，避免死 UI。
class ProjectsPage extends StatelessWidget {
  final int boardCount;
  final int pagedStrokes;
  final int infiniteStrokes;

  const ProjectsPage({
    super.key,
    required this.boardCount,
    required this.pagedStrokes,
    required this.infiniteStrokes,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1B2620),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 16, 0),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(CupertinoIcons.chevron_left,
                        color: Colors.white70, size: 24),
                  ),
                  const Text('项目',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                children: [
                  _card(
                    icon: CupertinoIcons.doc_text,
                    title: '本次会话',
                    body: '板组 $boardCount 块 · 无限画布 1 张\n'
                        '粉笔笔画 ${pagedStrokes + infiniteStrokes} 条（未持久化）',
                  ),
                  const SizedBox(height: 12),
                  _card(
                    icon: CupertinoIcons.folder,
                    title: '多项目空间 · 即将上线',
                    body: '每个项目拥有独立的板组与无限画布。\n'
                        '创建、切换、归档将随持久化一起到来。',
                  ),
                  const SizedBox(height: 12),
                  _card(
                    icon: CupertinoIcons.info,
                    title: '小贴士',
                    body: '双指轻点画布任意位置，可随时呼出/隐藏工具。',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card({required IconData icon, required String title, required String body}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xF01F1E1B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x2EFFFFFF)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: const Color(0xFFF6F1E4), size: 22),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Text(body,
                    style:
                        const TextStyle(color: Colors.white54, fontSize: 12.5, height: 1.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
