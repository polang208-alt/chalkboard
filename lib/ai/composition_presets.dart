/// 作品预设：长按「智能完善」时，AI 要把板面上散落的元素补足、排版成一件
/// **内容丰富、有意义的完整作品**，而不是机械地新增几个元素。
///
/// 类型、风格与排版规则在这里定好；模型只负责选一个最贴切的类型并照着执行。
class CompositionPreset {
  const CompositionPreset({
    required this.name,
    required this.when,
    required this.layout,
    required this.style,
  });

  /// 作品类型名（黑板报 / 绘本页 / 小诗…）。
  final String name;

  /// 什么内容适合用它。
  final String when;

  /// 排版规则：标题在哪、分几块、每块放什么、怎么连接。
  final String layout;

  /// 风格与配色。
  final String style;
}

const List<CompositionPreset> kCompositionPresets = [
  CompositionPreset(
    name: '黑板报',
    when: '内容是几个并列的主题、知识点，或要介绍/宣传一件事',
    layout: '顶部居中一行大标题；下方 2–4 个栏目块，每块 = 小标题 + 2–4 行短句'
        ' + 1 个小插图（draw_svg）；块与块之间用分隔线或留白；角落可点缀花边或小图标；'
        '直接排在整块画布上，不画黑板外框或底色',
    style: '标题用黄、正文用白、点缀用蓝/绿/粉；线条利落，字距均匀',
  ),
  CompositionPreset(
    name: '绘本页',
    when: '内容是一个场景、一个角色，或一小段故事',
    layout: '主图占板面一半以上（draw_svg：主体 + 1–2 个配角 + 简单背景，'
        '天空在上、地面在下）；主图下方 1–2 句旁白；四周留白，不画边框',
    style: '线条圆润、造型夸张可爱；颜色柔和（白 + 少量黄/蓝/粉）',
  ),
  CompositionPreset(
    name: '小诗',
    when: '内容是几句有节奏的话、歌词，或一段抒情文字',
    layout: '题目小字在上；正文 4–8 行，按节奏分行，整体居中或错落；'
        '一侧配 1 个小意象图（月、树、窗、船…）；不画边框，留白大',
    style: '字距宽松、行距明显大于字高；主色白，意象图用黄或蓝',
  ),
  CompositionPreset(
    name: '知识卡',
    when: '内容是一个概念、公式，或需要记住的要点',
    layout: '上方标题；中间是核心内容（可用 \$...\$ 数学式或竖式）；'
        '下方 1–2 条注释；重点用框、下划线或箭头标出',
    style: '层次分明；标题黄、核心白、注释用小字',
  ),
  CompositionPreset(
    name: '思维导图',
    when: '内容是围绕一个主题的若干关键词',
    layout: '中心写主题；3–5 个分支关键词环绕，用箭头连到中心；'
        '每个分支最多再带 1–2 个子词',
    style: '中心大、分支小；每条分支用一种颜色；连线用箭头',
  ),
  CompositionPreset(
    name: '流程图',
    when: '内容是有先后顺序的步骤',
    layout: '标题在上；3–5 个步骤框自上而下或自左向右排列，框内 1–2 个词，框间用箭头',
    style: '框用 box、箭头用 arrow；起止步骤可用不同颜色',
  ),
];

/// 写进系统提示的预设清单（智能完善专用）。
String compositionPresetPrompt() {
  final rows = [
    for (final p in kCompositionPresets)
      '· ${p.name}：${p.when}。排版：${p.layout}。风格：${p.style}。',
  ];
  return '可选的作品类型（必须选一个最贴切的；都不贴切时选「自由画面」并说明理由）：\n'
      '${rows.join('\n')}\n'
      '· 自由画面：围绕现有元素补足成一个有主题、有构图、有层次的整体。\n';
}

/// 画布就是黑板：所有提示词共用的一条硬规则。
///
/// 模型很容易把「画一幅黑板报」理解成「在画布里画一块黑板」，得明说。
const String kCanvasIsBlackboardRule =
    '画布本身就是一整块黑板，内容直接落在画布上。'
    '绝不要在画布里再画一块黑板：不画黑板外框、黑板底色、墙面、边框、标题栏、挂绳或投影。'
    '「黑板报」「板书」「海报」都指把内容直接排在这块画布上。';
