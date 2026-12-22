import 'package:cupertino_ui/cupertino_ui.dart';

import '../app_palette.dart';
import '../chrome/chrome.dart';

/// 使用说明：设置页里各功能的解释文字都搬到这里，设置页只留控件。
class GuidePage extends StatelessWidget {
  const GuidePage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = AppPaletteScope.of(context);
    final headerStyle = TextStyle(
        color: p.tertiaryLabel, fontSize: 12, fontWeight: FontWeight.w600);
    final bodyStyle =
        TextStyle(color: p.secondaryLabel, fontSize: 13, height: 1.6);
    return ChromePage(
      title: '使用说明',
      backLabel: '设置',
      backKey: const Key('guide-back'),
      onBack: () => Navigator.of(context).maybePop(),
      child: ListView(
        // padding 留空：自动消费导航栏与底部安全区。
        children: [
          for (final (title, body) in _sections)
            CupertinoListSection.insetGrouped(
              backgroundColor: p.page,
              decoration: BoxDecoration(
                color: p.card,
                borderRadius: BorderRadius.circular(12),
              ),
              hasLeading: false,
              header: Text(title, style: headerStyle),
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(body, style: bodyStyle),
                ),
              ],
            ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

/// （标题, 正文）：标题与设置页的分组一致（粉笔盒在设置页没有独立分组）。
const List<(String, String)> _sections = <(String, String)>[
  (
    '图片描摹模式',
    '临摹：整图骨架化描摹，保留你的字迹形态（适合涂鸦、图形、签名，'
        '受照片质量影响）。iOS 端默认应用内推理（离线，随包内置模型）。\n'
        '誊写重写：自动识别文字行，汉字按标准板书笔顺重写为工整粉笔字'
        '（标点与数字用自绘笔画；未检出文字行时自动按临摹处理）。\n'
        '描摹不依赖任何字体；iOS 端除 OCR 外完全离线。',
  ),
  (
    '誊写 OCR 语言',
    '默认模型覆盖中文、英文与日文；韩文需切换到随包韩文模型。'
        '切换只影响照片誊写，手写临摹不受影响。',
  ),
  (
    '笔触粗细',
    '临摹与誊写共用的粉笔笔画粗细。默认 1.0× 匹配原图检测到的'
        '笔画粗细（临摹用距离变换、誊写复用同一来源）；若字迹细、笔画'
        '粘连，往「细」调。预览用真实渲染管线画出当前设置下的笔触，'
        '切换「AI 与描摹的笔刷」时预览会跟着变。',
  ),
  (
    'AI 与描摹的笔刷',
    'AI 落笔、照片描摹、涂鸦导入的笔画用哪种笔刷渲染：'
        '「细腻」是原有观感，「粗糙」边缘毛糙、带石板孔隙、轻重有浓淡。'
        '只影响新写的笔画；手写粉笔在黑板的粉笔盒里长按某支粉笔单独设置。',
  ),
  (
    'AI 配置 · 真实模型',
    '单击 AI 钮打开对话，输入需求后可确认或更改类型。画图和图解只发送文字，逐步画在当前板；'
        '只有选择「当前板」提交时才会发送板面截图和相关上下文，需要支持图片的模型。'
        '长按 AI 钮是「智能完善当前板」的快捷方式，面板里也有同一个动作。\n'
        '「思考」对应推理型模型（nemotron / o 系列 / Qwen3-thinking / GLM 等）：'
        '它们常把 token 花在推理上，正文为空——此时会提示「只返回了推理」；'
        '选「关闭」会发 reasoning.enabled=false 与 '
        'chat_template_kwargs.enable_thinking=false，'
        '端点忽略这两项时仍然无效，那就换个非推理模型。\n'
        '「输出上限」选自动时由模型端点决定；只有选了具体档位，应用才发送 token 上限。\n'
        'web 端浏览器直连要求端点支持 CORS：OpenRouter ✓ / '
        'SiliconFlow ✓ / OpenAI 官方端点 ✗；iOS 无此限制。'
        '端点由你自己填，配置只保存在本设备。',
  ),
  (
    '意图路由 · JEV（可选）',
    '可选的意图识别与 agent 角色路由端点（System One / JEV），只做判断，不画图、不读板面。\n'
        '没配 Token 时不发任何请求，全部走本地规则。\n'
        '配了之后：输入停顿时预判任务类型与发送范围，提交时决定 agent 角色；'
        '失败或拿不准自动回本地规则。',
  ),
  (
    '粉笔盒',
    '黑板底部的粉笔盒长按某支粉笔可以改颜色、粗细档位、备注名和笔刷；'
        '最多 12 支。设置里不再单独放一份。',
  ),
];
