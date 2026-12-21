/// 画板技能（工具）注册表：模型只能通过这些技能操作画板。
///
/// 这里是「模型能做什么」的唯一真源——协议里的 type、别名、JSON schema、提示词里的
/// 动作说明、作用范围都从这张表生成；本地校验与执行按 [IntentKind] 分派
/// （`IntentExecutor` / `BoardTransform` / Home 的导航）。
///
/// 阶段一目标：零行为变化。后续 agent 化时，工具定义也直接取自这张表。
library;

/// AI 意图动作：模型只给语义，几何与笔画全部本地执行。
enum IntentKind {
  /// 在指定区域写一段文字（本地走 TextStrokes 字形）。
  write,

  /// 在指定区域画一个物体（本地走 Quick Draw 真实笔顺；仅离线兜底用）。
  draw,

  /// 在指定区域画一个物体/图形：模型出 SVG path，本地采样成粉笔笔画。
  drawSvg,

  /// 把一块已有内容移到新位置（本地按分组平移）。
  move,

  /// 给一块已有内容加框。
  box,

  /// 给一块已有内容加下划线。
  underline,

  /// 从起点到终点画一个箭头。
  arrow,

  /// 在指定高度画一条横向分隔线。
  divide,

  /// 切换当前板（0-based，见技能参数 index）。
  switchBoard,

  /// 新增一块空板并切过去。
  addBoard,

  /// 无限画布：把区域聚焦到视野（板组 no-op）。
  focusRegion,

  /// 无限画布：把当前内容适配到视野（板组 no-op）。
  fitBoard,

  /// 板书的一步（标题 + 说明 + 图元）：只在工具调用里出现，不进 JSON 计划。
  lessonStep,
}

/// 技能的作用范围：决定本地怎么处理。
enum SkillScope {
  /// 新增内容：会被空位规划挪动，避开已有笔迹。
  content,

  /// 指向已有内容的修饰或重排：绝不会被空位规划挪动。
  decoration,

  /// 视图 / 板组操作：不落笔，不进撤销栈。
  view,
}

class BoardSkill {
  const BoardSkill({
    required this.kind,
    required this.type,
    required this.description,
    required this.scope,
    this.required = const [],
    this.properties = const {},
    this.aliases = const [],
    this.exposed = true,
    this.inPlan = true,
  });

  final IntentKind kind;

  /// 协议里的 canonical 名称（snake_case）。
  final String type;

  /// 给模型的一句话说明（工具定义用）。
  final String description;

  final SkillScope scope;

  /// 必填参数名。
  final List<String> required;

  /// 参数的 JSON schema（键序即提示词里的书写顺序）。
  final Map<String, dynamic> properties;

  /// 模型常写成别的名字的别名（解析时容错）。
  final List<String> aliases;

  /// 是否对模型开放（false = 只给本地兜底用）。
  final bool exposed;

  /// 是否出现在 JSON 计划的 schema 与动作清单里
  /// （板书步骤只在工具调用里出现，所以是 false）。
  final bool inPlan;

  /// 提示词里的写法：`write{text,rect}`。
  String get promptToken => properties.isEmpty
      ? type
      : '$type{${properties.keys.join(',')}}';
}

/// 板书步骤工具的 type（画图 / 图解与「当前板」agent 共用）。
const String lessonStepToolType = 'lesson_step';

const Map<String, dynamic> kRectSchema = {
  'type': 'array',
  'items': {'type': 'number'},
  'minItems': 4,
  'maxItems': 4,
};

const Map<String, dynamic> kPointSchema = {
  'type': 'array',
  'items': {'type': 'number'},
  'minItems': 2,
  'maxItems': 2,
};

const Map<String, dynamic> _string = {'type': 'string'};
const Map<String, dynamic> _number = {'type': 'number'};
const Map<String, dynamic> _integer = {'type': 'integer'};

/// 板书图元列表（lesson_step 的 marks 参数）。
const Map<String, dynamic> _lessonMarksSchema = {
  'type': 'array',
  'minItems': 1,
  'maxItems': 6,
  'items': {
    'type': 'object',
    'required': ['kind', 'color', 'points'],
    'properties': {
      'kind': {
        'type': 'string',
        'enum': ['line', 'arrow', 'label', 'ellipse', 'curve'],
      },
      'color': {
        'type': 'string',
        'enum': ['white', 'yellow', 'blue'],
      },
      'points': {
        'type': 'array',
        'items': {
          'type': 'array',
          'items': {'type': 'number'},
          'minItems': 2,
          'maxItems': 2,
        },
      },
      'text': {'type': 'string'},
    },
  },
};

/// 全部画板技能。每个 [IntentKind] 恰好一个。
const List<BoardSkill> kBoardSkills = [
  BoardSkill(
    kind: IntentKind.write,
    type: 'write',
    description: '在指定区域写一段文字（本地用真实笔顺字形，支持中英日韩与数学式）',
    scope: SkillScope.content,
    required: ['text', 'rect'],
    properties: {'text': _string, 'rect': kRectSchema},
    aliases: ['text', '写', 'write_text'],
  ),
  BoardSkill(
    kind: IntentKind.drawSvg,
    type: 'draw_svg',
    description: '在指定区域画一个物体或图形：给 SVG path，本地采样成粉笔笔画',
    scope: SkillScope.content,
    required: ['svg', 'rect'],
    properties: {'svg': _string, 'rect': kRectSchema, 'label': _string},
    aliases: ['drawsvg', 'svg', 'sketch', 'svg_draw'],
  ),
  BoardSkill(
    kind: IntentKind.draw,
    type: 'draw',
    description: '按类别词画 Quick Draw 手绘物体（仅离线兜底，不对模型开放）',
    scope: SkillScope.content,
    exposed: false,
    aliases: ['doodle', 'object', '画', 'draw_object', 'drawobject'],
  ),
  BoardSkill(
    kind: IntentKind.move,
    type: 'move',
    description: '把一块已有内容移到新位置',
    scope: SkillScope.decoration,
    required: ['from', 'to'],
    properties: {'from': kRectSchema, 'to': kPointSchema},
    aliases: ['group'],
  ),
  BoardSkill(
    kind: IntentKind.box,
    type: 'box',
    description: '给一块已有内容加框',
    scope: SkillScope.decoration,
    required: ['around'],
    properties: {'around': kRectSchema, 'label': _string},
    aliases: ['rect', '框'],
  ),
  BoardSkill(
    kind: IntentKind.underline,
    type: 'underline',
    description: '给一块已有内容加下划线',
    scope: SkillScope.decoration,
    required: ['around'],
    properties: {'around': kRectSchema},
    aliases: ['line'],
  ),
  BoardSkill(
    kind: IntentKind.arrow,
    type: 'arrow',
    description: '从起点到终点画一个箭头',
    scope: SkillScope.decoration,
    required: ['from', 'to'],
    properties: {'from': kPointSchema, 'to': kPointSchema},
  ),
  BoardSkill(
    kind: IntentKind.divide,
    type: 'divide',
    description: '在指定高度画一条横向分隔线',
    scope: SkillScope.decoration,
    required: ['at'],
    properties: {'at': _number},
    aliases: ['separator', 'divider'],
  ),
  BoardSkill(
    kind: IntentKind.switchBoard,
    type: 'switch_board',
    description: '切换到第 index 块黑板（从 0 开始）',
    scope: SkillScope.view,
    required: ['index'],
    properties: {'index': _integer},
    aliases: ['switchboard', 'goto_board', '切板'],
  ),
  BoardSkill(
    kind: IntentKind.addBoard,
    type: 'add_board',
    description: '新增一块空黑板并切过去',
    scope: SkillScope.view,
    aliases: ['addboard', 'new_board'],
  ),
  BoardSkill(
    kind: IntentKind.focusRegion,
    type: 'focus_region',
    description: '把一块区域聚焦到视野（仅无限画布）',
    scope: SkillScope.view,
    required: ['rect'],
    properties: {'rect': kRectSchema},
    aliases: ['focusregion', 'focus', 'zoom_to'],
  ),
  BoardSkill(
    kind: IntentKind.fitBoard,
    type: 'fit_board',
    description: '把当前内容适配到视野（仅无限画布）',
    scope: SkillScope.view,
    aliases: ['fitboard', 'fit'],
  ),
  BoardSkill(
    kind: IntentKind.lessonStep,
    type: lessonStepToolType,
    description: '写一步板书：标题 + 一句说明 + 1–6 个图元（折线 / 箭头 / 标签 / 椭圆 / 曲线），'
        '画在板面上；讲题或画图都按步骤来',
    scope: SkillScope.content,
    inPlan: false,
    required: ['title', 'caption', 'marks'],
    properties: {
      'title': _string,
      'caption': _string,
      'marks': _lessonMarksSchema,
    },
  ),
];

/// 按动作种类查技能；注册表覆盖全部种类，理论上不会为 null。
BoardSkill? boardSkillFor(IntentKind kind) {
  for (final s in kBoardSkills) {
    if (s.kind == kind) return s;
  }
  return null;
}

/// 模型写的 type → 技能（大小写、首尾空白与别名都容错）。
///
/// [hasSvg] 为真且模型写的是 `draw` 一类名字时，按 `draw_svg` 处理
/// （模型常把画图动作的类型写成 draw / draw_object，却带了 svg 路径）。
BoardSkill? boardSkillForType(String raw, {bool hasSvg = false}) {
  final t = raw.toLowerCase().trim();
  for (final s in kBoardSkills) {
    if (t != s.type && !s.aliases.contains(t)) continue;
    if (s.kind == IntentKind.draw && hasSvg) {
      return boardSkillFor(IntentKind.drawSvg);
    }
    return s;
  }
  return null;
}

/// 对模型开放的技能（工具定义用；按协议里的固定顺序）。
Iterable<BoardSkill> get exposedBoardSkills =>
    kBoardSkills.where((s) => s.exposed);

/// JSON 计划里可以出现的动作（板书步骤只在工具调用里出现，不在此列）。
Iterable<BoardSkill> get planActionSkills =>
    kBoardSkills.where((s) => s.exposed && s.inPlan);

/// 一个技能的 JSON schema（判别式：type 是常量，color 可选，其余按技能参数）。
Map<String, dynamic> boardActionSchema(BoardSkill s) => {
      'type': 'object',
      'properties': <String, dynamic>{
        'type': <String, dynamic>{'const': s.type},
        'color': <String, dynamic>{'type': 'string'},
        ...s.properties,
      },
      'required': <String>['type', ...s.required],
      'additionalProperties': true,
    };

/// 提示词里的动作清单（由注册表生成）。
String boardActionPromptLine() =>
    '动作：${[for (final s in planActionSkills) s.promptToken].join('、')}；'
    'rect=[x,y,宽,高]；每个动作都可以加一个 color 字段。';
