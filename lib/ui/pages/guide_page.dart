import 'package:cupertino_ui/cupertino_ui.dart';

import '../chalk_theme.dart';

/// 使用说明：设置页里各功能的解释文字都搬到这里，设置页只留控件。
///
/// 顶栏与设置页同款：返回按钮与标题同一行。
class GuidePage extends StatelessWidget {
  const GuidePage({super.key});

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: ChalkColors.cabinet,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _header(context),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                    20, 8, 20, 32 + MediaQuery.paddingOf(context).bottom),
                children: const [
                  _GuideSection(
                    '图片描摹模式',
                    '临摹：整图骨架化描摹，保留你的字迹形态（适合涂鸦、图形、签名，'
                    '受照片质量影响）。iOS 端默认应用内推理（离线，随包内置模型）。\n'
                    '誊写重写：自动识别文字行，汉字按标准板书笔顺重写为工整粉笔字'
                    '（标点与数字用自绘笔画；未检出文字行时自动按临摹处理）。\n'
                    '描摹不依赖任何字体；iOS 端除 OCR 外完全离线。',
                  ),
                  _GuideSection(
                    '誊写 OCR 语言',
                    '默认模型覆盖中文、英文与日文；韩文需切换到随包韩文模型。'
                    '切换只影响照片誊写，手写临摹不受影响。',
                  ),
                  _GuideSection(
                    '笔触粗细',
                    '临摹与誊写共用的粉笔笔画粗细。默认 1.0× 匹配原图检测到的'
                    '笔画粗细（临摹用距离变换、誊写复用同一来源）；若字迹细、笔画'
                    '粘连，往「细」调。下方预览用真实渲染管线画出当前设置下的笔触，'
                    '切换「AI 与描摹的笔刷」时预览会跟着变。',
                  ),
                  _GuideSection(
                    'AI 与描摹的笔刷',
                    'AI 落笔、照片描摹、涂鸦导入的笔画用哪种笔刷渲染：'
                    '「细腻」是原有观感，「粗糙」边缘毛糙、带石板孔隙、轻重有浓淡。'
                    '只影响新写的笔画；手写粉笔在黑板的粉笔盒里长按某支粉笔单独设置。',
                  ),
                  _GuideSection(
                    'AI 配置 · 真实模型',
                    '配置后 AI 助理走真实模型：单击 AI 钮说一句话（写字、画物体、'
                    '加框等），长按智能完善当前黑板。请求会附上整板截图，模型需支持'
                    '图片输入（多模态）；模型只返回语义动作，笔画与几何由本地执行。'
                    '失败或超时只落本地规则，不会换别的服务再试。\n'
                    'web 端浏览器直连要求端点支持 CORS：OpenRouter ✓ / '
                    'SiliconFlow ✓ / OpenAI 官方端点 ✗；iOS 无此限制。'
                    '端点由你自己填，配置只保存在本设备。',
                  ),
                  _GuideSection(
                    '思考（reasoning）',
                    '推理型模型（nemotron / o 系列 / Qwen3-thinking / GLM 等）'
                    '常把 token 花在推理上，正文为空——此时会提示「只返回了推理」。'
                    '选「关闭」会发 reasoning.enabled=false 与 '
                    'chat_template_kwargs.enable_thinking=false；'
                    '端点忽略这两项时仍然无效，那就换个非推理模型。',
                  ),
                  _GuideSection(
                    '粉笔盒',
                    '黑板底部的粉笔盒长按某支粉笔可以改颜色、粗细档位、备注名和笔刷；'
                    '最多 12 支。这里只说明，设置里不再单独放一份。',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            Semantics(
              button: true,
              label: '返回设置',
              child: GestureDetector(
                key: const Key('guide-back'),
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).maybePop(),
                child: const SizedBox(
                  width: 44,
                  height: 44,
                  child: Icon(CupertinoIcons.chevron_back,
                      size: 19, color: ChalkColors.cream),
                ),
              ),
            ),
            const Expanded(
              child: Text(
                '使用说明',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ChalkColors.cream,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 44),
          ],
        ),
      ),
    );
  }
}

class _GuideSection extends StatelessWidget {
  final String title;
  final String body;

  const _GuideSection(this.title, this.body);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(title,
                style: const TextStyle(
                    color: Color(0xFFA4B09D),
                    fontSize: 12,
                    fontWeight: FontWeight.w600)),
          ),
          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: const Color(0xFF2C3E33),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: const Color(0x24F6F1E4)),
            ),
            child: Text(body,
                style: const TextStyle(
                    color: Color(0xFFB3C0A9), fontSize: 13, height: 1.6)),
          ),
        ],
      ),
    );
  }
}
