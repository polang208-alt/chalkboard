import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

/// 设置页（占位 + 关于）：真实信息（版本/引擎/仓库），其余随功能落地。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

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
                  const Text('设置',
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
                  _section('粉笔盒'),
                  _card('预设粉笔', '7 支（颜色 × 粗细）+ 刷子。\n自定义预设即将上线。'),
                  const SizedBox(height: 12),
                  _section('通用'),
                  _card('外观', '深色石板 · 跟随系统（更多主题随版本到来）'),
                  _card('触觉反馈', '真机书写/切板时轻微震动（落地中）'),
                  const SizedBox(height: 12),
                  _section('关于'),
                  _card('版本', '粉笔黑板 v0.2.0'),
                  _card('引擎', 'Flutter 3.50 · perfect-freehand（笔迹几何）'),
                  _card('源码', 'github.com/polang208-alt/chalkboard'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8, top: 4),
      child: Text(title,
          style: const TextStyle(
              color: Colors.white38, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }

  Widget _card(String title, String body) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xF01F1E1B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0x2EFFFFFF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(
                  color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(body,
              style:
                  const TextStyle(color: Colors.white54, fontSize: 12, height: 1.5)),
        ],
      ),
    );
  }
}
