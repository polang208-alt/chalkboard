import 'package:cupertino_ui/cupertino_ui.dart';

import '../app_palette.dart';
import '../chrome/chrome.dart';
import '../pressable.dart';
import '../readable_width.dart';

/// 使用说明：任务导向的短步骤，技术细节折叠在末尾。
///
/// 可从设置页的「关于」或画布「更多」直接进入；返回按钮回到调用方。
class GuidePage extends StatefulWidget {
  const GuidePage({super.key, this.backLabel = '设置'});

  final String backLabel;

  @override
  State<GuidePage> createState() => _GuidePageState();
}

class _GuidePageState extends State<GuidePage> {
  bool _showTech = false;

  @override
  Widget build(BuildContext context) {
    final p = AppPaletteScope.of(context);
    final headerStyle = TextStyle(
        color: p.tertiaryLabel, fontSize: 13, fontWeight: FontWeight.w600);
    final bodyStyle =
        TextStyle(color: p.secondaryLabel, fontSize: 14, height: 1.6);
    return ChromePage(
      title: '使用说明',
      backLabel: widget.backLabel,
      backKey: const Key('guide-back'),
      onBack: () => Navigator.of(context).maybePop(),
      child: ListView(
        // padding 留空：自动消费导航栏与底部安全区。
        children: [
          ReadableWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                  child: Text('按想做的事找步骤即可，不用从头读。',
                      style: TextStyle(color: p.tertiaryLabel, fontSize: 13)),
                ),
                for (final section in _guideSections)
                  _section(
                    p,
                    section.title,
                    headerStyle: headerStyle,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0; i < section.steps.length; i++) ...[
                              if (i > 0) const SizedBox(height: 10),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 24,
                                    child: Text('${i + 1}',
                                        style: TextStyle(
                                            color: p.accent,
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            height: 1.6)),
                                  ),
                                  Expanded(
                                    child: Text(section.steps[i],
                                        style: bodyStyle),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                _section(
                  p,
                  '技术说明（一般不用看）',
                  headerStyle: headerStyle,
                  children: [
                    Semantics(
                      button: true,
                      label: '技术说明（一般不用看）',
                      value: _showTech ? '已展开' : '已收起',
                      child: Pressable(
                        key: const Key('guide-tech-toggle'),
                        onTap: () => setState(() => _showTech = !_showTech),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 14),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text('展开技术细节',
                                    style: TextStyle(
                                        color: p.label,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500)),
                              ),
                              Icon(
                                _showTech
                                    ? CupertinoIcons.chevron_up
                                    : CupertinoIcons.chevron_down,
                                size: 16,
                                color: p.secondaryLabel,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (_showTech)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final line in _techNotes)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text('· $line',
                                    style: TextStyle(
                                        color: p.secondaryLabel,
                                        fontSize: 13,
                                        height: 1.55)),
                              ),
                          ],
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

class _GuideSection {
  const _GuideSection(this.title, this.steps);

  final String title;
  final List<String> steps;
}

const List<_GuideSection> _guideSections = <_GuideSection>[
  _GuideSection('打开就能写画', [
    '手指或 Apple Pencil 直接在黑板上写、画。',
    '底部工具坞可换粉笔、板擦与撤销 / 重做；点粉笔打开粉笔盒。',
    '点左上角「我的黑板」新建或切换黑板；点顶部标题切换板与模式。',
    '顶栏右侧有设置、分享与「更多」：设置调整外观，分享导出当前板；「更多」里可以照片描摹、清空当前板或查看使用说明。',
  ]),
  _GuideSection('想画一张图 / 做黑板报', [
    '点底部 AI 按钮，输入想画的内容，比如「画一只橘猫」「做一张关于春天的黑板报」。',
    '确认类型（画图 / 图解 / 当前板）后发送。画图与图解只发送文字，内容逐步落在当前板。',
    '长按 AI 按钮，或在对话里选「当前板」，可以让 AI 整理并完善当前画面；「当前板」会发送板面截图。',
    'AI 正在画时可以停止；结果不满意可用工具坞的撤销。',
  ]),
  _GuideSection('想描摹照片或画作', [
    '点「更多 → 照片描摹」，从相册选择图片。',
    '默认「自动」会按图片内容选临摹、誊写或线稿，也可以在面板顶部手动改：'
        '临摹照着原图轮廓画；誊写识别文字并用工整粉笔字重写；线稿把照片或画作转成线条（可选线条或带明暗的素描）。',
    '预览满意后点「放到当前板」。识别文字需要几秒钟，全部在本机完成。',
  ]),
  _GuideSection('换外观、笔触和粉笔', [
    '设置 → 外观：切换跟随系统 / 浅色 / 深色、黑板颜色（黑色 / 墨绿色 / 深绿色 / 中灰色，带细腻板面纹理）、画布顶栏（画布始终是深色黑板：「适配黑板」固定用深色顶栏与浅色文字图标，浅色外观下也清晰；「跟随外观」让顶栏随主题变浅或变深），以及粉笔黄、蓝、绿、橙四种强调色。',
    '设置 → 描摹与笔触：调整描摹方式、线稿风格、识别语言、笔触粗细和 AI / 描摹笔刷，改动即时生效。',
    '长按底部粉笔盒里的某支粉笔，可改颜色、粗细、备注名和笔刷。',
  ]),
  _GuideSection('连不上 AI 或结果不理想', [
    '先到 设置 → 高级 · AI 配置，确认端点、模型（以及需要时的 API Key）已填写，再点「测试连接」。',
    '若提示「只返回了推理」，把「思考」选为「关闭」，或换一个非推理模型。',
    '画图 / 图解只需要文字能力；使用「当前板」需要支持图片输入的模型。',
    '照片描摹和 OCR 在本机运行，不需要联网。',
  ]),
];

const List<String> _techNotes = <String>[
  '设置与密钥只保存在本设备；使用 AI 时，请求会直接发送到你填写的端点。',
  '输出上限选「自动」时由模型端点决定；选具体档位后才会发送 token 上限。',
  '「思考 → 关闭」会发送 reasoning.enabled=false 与 '
      'chat_template_kwargs.enable_thinking=false；端点忽略这两项时，仍可能把 token 花在推理上。',
  '网页版从浏览器直连端点需要端点支持 CORS（如 OpenRouter、SiliconFlow）；iOS 无此限制。',
  '意图路由 · JEV 是可选的 System One 端点：只预判任务类型、发送范围与 agent 角色，'
      '不读板面也不画图；未填 Token 或请求失败时自动回到本地规则。',
  '誊写笔画中线数据取自 Make Me a Hanzi，字形源自 Arphic 字体，'
      '按 Arphic Public License 1999 分发。',
];
