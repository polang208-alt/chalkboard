import 'package:cupertino_ui/cupertino_ui.dart';

import '../../app_version.dart';
import '../app_palette.dart';
import '../chrome/chrome.dart';
import '../readable_width.dart';

/// 关于 → 开源许可与技术说明。
///
/// 主设置页只保留版本、使用说明和本页入口，工程细节收在这里。
class AboutTechPage extends StatelessWidget {
  const AboutTechPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = AppPaletteScope.of(context);
    final headerStyle = TextStyle(
        color: p.tertiaryLabel, fontSize: 13, fontWeight: FontWeight.w600);
    final bodyStyle =
        TextStyle(color: p.secondaryLabel, fontSize: 14, height: 1.6);
    final titleStyle = TextStyle(color: p.label, fontSize: 16);
    final subStyle = TextStyle(color: p.secondaryLabel, fontSize: 13);
    return ChromePage(
      title: '开源许可与技术说明',
      backLabel: '设置',
      backKey: const Key('about-tech-back'),
      onBack: () => Navigator.of(context).maybePop(),
      child: ListView(
        children: [
          ReadableWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _section(
                  p,
                  '开源许可',
                  headerStyle: headerStyle,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        '誊写笔画中线数据取自 Make Me a Hanzi，字形源自 Arphic 字体，'
                        '按 Arphic Public License 1999 分发。\n'
                        'Flutter 及其余第三方组件遵循各自的开源许可。',
                        style: bodyStyle,
                      ),
                    ),
                  ],
                ),
                _section(
                  p,
                  '技术信息',
                  headerStyle: headerStyle,
                  children: [
                    CupertinoListTile(
                      title: Text('版本', style: titleStyle),
                      subtitle: Text('粉笔黑板 v$appVersion', style: subStyle),
                      backgroundColor: p.card,
                    ),
                    CupertinoListTile(
                      title: Text('引擎', style: titleStyle),
                      subtitle: Text('Flutter 3.50 · perfect-freehand（笔迹几何）',
                          style: subStyle),
                      backgroundColor: p.card,
                    ),
                    CupertinoListTile(
                      key: const Key('about-tech-source'),
                      title: Text('源码', style: titleStyle),
                      subtitle: Text('github.com/polang208-alt/chalkboard',
                          style: subStyle),
                      backgroundColor: p.card,
                    ),
                  ],
                ),
                _section(
                  p,
                  '数据与隐私',
                  headerStyle: headerStyle,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        '照片描摹与 OCR 在本机处理；AI 端点、模型与密钥只保存在本设备。'
                        '只有你主动使用 AI 时，请求才会发送到你填写的端点。',
                        style: bodyStyle,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 32),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _section(
    AppPalette p,
    String title, {
    required TextStyle headerStyle,
    required List<Widget> children,
  }) {
    return CupertinoListSection.insetGrouped(
      backgroundColor: p.page,
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(12),
      ),
      separatorColor: p.separator,
      hasLeading: false,
      header: Text(title, style: headerStyle),
      children: children,
    );
  }
}
