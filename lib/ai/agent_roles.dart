import 'board_skill.dart';

/// agent 角色：把「模型能做什么」按职责拆开，每个角色只拿到自己那几样工具。
///
/// 路由在本地完成（[routeAgentRole]），不额外发请求；拿不准或多意图的请求
/// 交给全能 agent，行为与拆分前一致。
enum AgentRole { drawer, writer, organizer, explainer, general }

class AgentRoleSpec {
  const AgentRoleSpec({
    required this.role,
    required this.label,
    required this.duty,
    required this.boundary,
    this.tools,
  });

  final AgentRole role;

  /// 角色名（画师 / 写手 / 整理者 / 讲解者 / 全能）。
  final String label;

  /// 这个角色负责什么。
  final String duty;

  /// 明确不做什么（交给别的角色）。
  final String boundary;

  /// 这个角色能用的工具（技能 type）；null = 全部对模型开放的工具。
  final List<String>? tools;

  /// 对应的技能（null = 全部）。
  List<BoardSkill>? get skills =>
      tools == null ? null : [for (final t in tools!) boardSkillForType(t)!];

  /// 写进系统提示的角色说明；全能 agent 不加。
  String? get promptNote => tools == null
      ? null
      : '**你的角色：$label。**$duty$boundary'
          '你只能使用上面列出的工具；需要别的角色才能完成的部分不要勉强，画完后用一句话说明。\n';
}

const Map<AgentRole, AgentRoleSpec> kAgentRoles = {
  AgentRole.drawer: AgentRoleSpec(
    role: AgentRole.drawer,
    label: '画师',
    duty: '把用户要的东西画出来：物体、场景、图形，或分步骤的简笔画。',
    boundary: '不写大段文字，不移动或框选已有内容——那些由写手 / 整理者负责。',
    tools: ['draw_svg', lessonStepToolType],
  ),
  AgentRole.writer: AgentRoleSpec(
    role: AgentRole.writer,
    label: '写手',
    duty: '在黑板上写字：标题、句子、算式、答案、续写。',
    boundary: '不画图，不移动或框选已有内容。',
    tools: ['write'],
  ),
  AgentRole.organizer: AgentRoleSpec(
    role: AgentRole.organizer,
    label: '整理者',
    duty: '整理和强调已有内容：移动、分区、框选、下划线、箭头、调整视图。',
    boundary: '不新增文字或图画——只动已有的。',
    tools: [
      'move',
      'divide',
      'box',
      'underline',
      'arrow',
      'focus_region',
      'fit_board',
    ],
  ),
  AgentRole.explainer: AgentRoleSpec(
    role: AgentRole.explainer,
    label: '讲解者',
    duty: '用板书分步骤讲清一件事：每步一个标题、一句说明和必要的图元。',
    boundary: '不写长文，不做整理和强调。',
    tools: [lessonStepToolType],
  ),
  AgentRole.general: AgentRoleSpec(
    role: AgentRole.general,
    label: '全能',
    duty: '综合处理：可以同时写字、画图、整理和分步讲解。',
    boundary: '',
  ),
};

final _draw = RegExp(r'画|绘制|素描|勾勒|涂鸦|简笔画');
final _write = RegExp(r'写|标题|算式|竖式|解答|答案|续写|补一句|加一句|列出');
final _organize =
    RegExp(r'整理|排版|对齐|挪|移动|分区|分隔|框|圈|重点|强调|下划线|箭头|连接|放大|聚焦|适配');
final _explain =
    RegExp(r'讲解|解释|讲清|讲明白|为什么|为何|怎么推导|如何推导|证明|图解|分步');

/// 本地路由：按用户的话判断该交给哪个角色；拿不准或多意图返回 null（= 全能 agent）。
///
/// 只做「范围判断」，不联网、不替用户决定要画什么；真正的理解仍由模型完成。
AgentRole? routeAgentRole(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  final hit = <AgentRole>[
    if (_explain.hasMatch(t)) AgentRole.explainer,
    if (_draw.hasMatch(t)) AgentRole.drawer,
    if (_write.hasMatch(t)) AgentRole.writer,
    if (_organize.hasMatch(t)) AgentRole.organizer,
  ];
  // 命中一类才收窄；多意图（「画只猫并把重点框出来」）或都没命中 → 全能。
  return hit.length == 1 ? hit.single : null;
}
