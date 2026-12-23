import 'dart:convert';
import 'dart:ui' as ui;

import 'board_capture.dart';
import 'board_skill.dart';
import 'chalk_palette.dart';
import 'composition_presets.dart';
import 'http_ai_transport.dart'
    show
        clampPointTo,
        clampRectTo,
        extractJsonBlock,
        parsePointField,
        parseRectField;

// 动作种类定义在技能注册表里；这里继续导出，旧代码 import 本文件不用改。
export 'board_skill.dart' show IntentKind;

/// 意图目标分类（封闭枚举）。
///
/// 这是「AI 看黑板 → 识别意图」的核心：先定目标，才谈得上路由、兜底与校验。
/// 每个目标声明三件事：需要读板吗（[needsReadback]）、允许哪些动作
/// （[allowedKinds]）、AI 不可用时本地能不能兜底（[hasLocalFallback]）。
enum IntentGoal {
  /// 画一个/多个物体：AI 主路径 draw_svg 自由作画；draw 仅本地兜底。
  drawObject('画物体', allowed: {IntentKind.draw, IntentKind.drawSvg}),

  /// 写一段文字。
  writeText('写文字', allowed: {IntentKind.write}),

  /// 续写/补全（含算式）——必须先读清板上内容。
  continueWork('续写',
      allowed: {
        IntentKind.write,
        IntentKind.box,
        IntentKind.underline,
        IntentKind.arrow,
      },
      needsReadback: true),

  /// 回答板上的问题——必须先读清板上内容。
  answer('解答',
      allowed: {
        IntentKind.write,
        IntentKind.box,
        IntentKind.underline,
        IntentKind.arrow,
      },
      needsReadback: true),

  /// 强调：框重点/下划线/箭头。
  emphasize('强调重点', allowed: {
    IntentKind.box,
    IntentKind.underline,
    IntentKind.arrow,
  }),

  /// 整理布局：移动/分隔线。
  reorganize('整理布局', allowed: {
    IntentKind.move,
    IntentKind.divide,
    IntentKind.box,
    IntentKind.underline,
  }),

  /// 纠错：指出并改正——必须先读清板上内容。
  correct('纠错',
      allowed: {
        IntentKind.write,
        IntentKind.box,
        IntentKind.underline,
        IntentKind.arrow,
      },
      needsReadback: true),

  /// 智能完善（长按 AI）：模型自己判断该做什么，允许全部动作；必须读清板面。
  enhance('智能完善',
      allowed: {
        IntentKind.write,
        IntentKind.draw,
        IntentKind.drawSvg,
        IntentKind.move,
        IntentKind.box,
        IntentKind.underline,
        IntentKind.arrow,
        IntentKind.divide,
        IntentKind.switchBoard,
        IntentKind.addBoard,
        IntentKind.focusRegion,
        IntentKind.fitBoard,
      },
      needsReadback: true),

  /// 切换/调整视图：切板、加板、聚焦、适配画面。
  navigate('视图导航', allowed: {
    IntentKind.switchBoard,
    IntentKind.addBoard,
    IntentKind.focusRegion,
    IntentKind.fitBoard,
  }),

  /// 没看懂/信息不足：不落笔，反问一句。
  unclear('没看懂', allowed: const {}),

  /// 完成：多步任务收工，actions 必须为空。
  done('完成', allowed: const {});

  final String label;
  final Set<IntentKind> allowed;
  final bool needsReadback;

  /// JSON 契约里的 canonical 名称（snake_case）；enum.name 是 camelCase。
  String get apiName => switch (this) {
        IntentGoal.drawObject => 'draw_object',
        IntentGoal.writeText => 'write_text',
        IntentGoal.continueWork => 'continue_work',
        IntentGoal.answer => 'answer',
        IntentGoal.emphasize => 'emphasize',
        IntentGoal.reorganize => 'reorganize',
        IntentGoal.correct => 'correct',
        IntentGoal.enhance => 'enhance',
        IntentGoal.navigate => 'navigate',
        IntentGoal.unclear => 'unclear',
        IntentGoal.done => 'done',
      };

  /// AI 不可用时本地是否有兜底能力。只有「画物体」有——
  /// 其余目标**不许**用别的兜底糊弄，必须明说需要模型。
  bool get hasLocalFallback => this == IntentGoal.drawObject;

  const IntentGoal(
    this.label, {
    required this.allowed,
    this.needsReadback = false,
  });

  static IntentGoal? parse(String raw) {
    final t = raw.toLowerCase().trim().replaceAll('_', '').replaceAll('-', '');
    return switch (t) {
      'drawobject' ||
      'draw' ||
      'drawsvg' ||
      '画物体' ||
      '画' =>
        IntentGoal.drawObject,
      'writetext' || 'write' || '写文字' || '写' => IntentGoal.writeText,
      'continuework' || 'continue' || '续写' => IntentGoal.continueWork,
      'answer' || '解答' || '回答' => IntentGoal.answer,
      'emphasize' || '强调' || '强调重点' => IntentGoal.emphasize,
      'reorganize' || '整理' || '整理布局' => IntentGoal.reorganize,
      'correct' || '纠错' || '改错' => IntentGoal.correct,
      'unclear' || '没看懂' || 'clarify' => IntentGoal.unclear,
      'enhance' || '智能完善' || '完善' => IntentGoal.enhance,
      'navigate' || '导航' || '视图' || '视图导航' => IntentGoal.navigate,
      'done' || '完成' || 'finished' || '结束' => IntentGoal.done,
      _ => null,
    };
  }
}

/// 用户指代的目标区域（"这段""这道题"）。
class IntentTarget {
  final ui.Rect? rect;
  final String? note;
  const IntentTarget({this.rect, this.note});
}

class IntentAction {
  final IntentKind kind;

  /// write/draw：目标区域；box/underline：被装饰区域；move：源区域。
  final ui.Rect? rect;

  /// move：目标中心点。
  final ui.Offset? to;

  /// write：文本（可含换行）。
  final String? text;

  /// draw：类别词（可能是别名或未收录词，由执行器解析并告警）。
  final String? category;

  final String? label;
  final ui.Offset? arrowFrom;
  final ui.Offset? arrowTo;
  final double? at;

  /// 模型为这个动作挑的粉笔色（色板内）；null = 用默认 AI 色。
  final ui.Color? color;

  /// 模型写的色名（状态条展示用）；null = 没给或色板外。
  final String? colorName;

  /// draw_svg：标准 SVG path 的 `d` 字符串（M/L/H/V/C/Q/Z 等命令）。
  final String? svg;

  /// switch_board：目标板下标（0-based）。
  final int? board;

  /// 非 JSON 计划动作的附加数据（板书步骤：lesson_step 的解析结果）。
  final Object? payload;

  const IntentAction({
    required this.kind,
    this.rect,
    this.to,
    this.text,
    this.category,
    this.svg,
    this.board,
    this.label,
    this.arrowFrom,
    this.arrowTo,
    this.at,
    this.color,
    this.colorName,
    this.payload,
  });

  /// 卡片上给用户看的一句话（不含坐标；带颜色时附色名）。
  String get summary {
    final base = switch (kind) {
      IntentKind.write => '写：${_clip(text ?? '')}',
      IntentKind.draw => '画：${_clip(category ?? '')}',
      IntentKind.drawSvg => '画：${_clip(label ?? '图形')}',
      IntentKind.move => '移动一块内容${label == null ? '' : '（$label）'}',
      IntentKind.box => '加框${label == null ? '' : '（$label）'}',
      IntentKind.underline => '加下划线',
      IntentKind.arrow => '画箭头',
      IntentKind.divide => '加分隔线',
      IntentKind.switchBoard => '切到第 ${(board ?? 0) + 1} 块',
      IntentKind.addBoard => '新增一块黑板',
      IntentKind.focusRegion => '聚焦一块区域',
      IntentKind.fitBoard => '适配画面',
      IntentKind.lessonStep => '板书一步',
    };
    final n = colorName;
    return n == null ? base : '$base · $n';
  }

  static String _clip(String s) {
    final t = s.replaceAll('\n', ' ').trim();
    return t.length > 14 ? '${t.substring(0, 14)}…' : t;
  }
}

/// 一次意图计划的完整结果。
class IntentPlan {
  /// 计划格式版本。v2 起要求 `version` 字段 + 判别式 action；
  /// v1（无 version）仍兼容解析，避免旧模型/旧缓存直接失效。
  final int version;

  /// 目标分类（模型必须先给目标，再给动作）。
  final IntentGoal goal;

  /// 模型把它**读到的东西**原文写出来（需要读板的目标必填）。
  /// 用户靠它判断 AI 有没有读错潦草手写；没有它就不许执行读板类目标。
  final String? readback;

  /// 用户指代的目标区域（放大重读用）。
  final List<IntentTarget> targets;

  /// 模型自报「我理解你要什么」——用户靠它判断是否瞎编。
  final String understanding;
  final String note;

  /// goal == unclear 时的反问。
  final String? question;

  /// 本地归一化阶段产生的告警（未收录类别、越界丢弃等），必须展示。
  final List<String> warnings;
  final List<IntentAction> actions;

  const IntentPlan({
    this.version = kIntentPlanVersion,
    required this.goal,
    required this.understanding,
    required this.note,
    required this.actions,
    this.readback,
    this.targets = const [],
    this.question,
    this.warnings = const [],
  });

  bool get isEmpty => actions.isEmpty;

  IntentPlan copyWith({
    List<IntentAction>? actions,
    List<String>? warnings,
  }) =>
      IntentPlan(
        version: version,
        goal: goal,
        readback: readback,
        targets: targets,
        understanding: understanding,
        note: note,
        question: question,
        actions: actions ?? this.actions,
        warnings: warnings ?? this.warnings,
      );
}

/// 本地一致性校验：返回 null = 可执行；否则是**拒绝理由**（不执行、不兜底）。
///
/// 这是防「无限打补丁」的关键闸门：
/// 1. goal 与 actions 的类型必须对得上（说「续写」却给 draw → 拒）；
/// 2. 需要读板的目标必须带 readback（没读清就不许编）；
/// 3. unclear 不许带动作（该反问而不是乱画）。
String? validateIntentPlan(IntentPlan plan, {bool boardEmpty = false}) {
  if (plan.goal == IntentGoal.done) {
    if (plan.actions.isNotEmpty) {
      return '模型说完成了，却仍给了动作';
    }
    return null;
  }
  if (plan.goal == IntentGoal.unclear) {
    if (plan.actions.isNotEmpty) {
      return '模型说没看懂，却仍给了动作';
    }
    return null;
  }
  if (plan.actions.isEmpty) {
    // 智能完善允许「什么都不做」：板面已经很完善时，模型只给说明即可。
    if (plan.goal == IntentGoal.enhance) return null;
    return '模型没有给出任何动作';
  }
  for (final a in plan.actions) {
    if (!plan.goal.allowed.contains(a.kind)) {
      return '目标「${plan.goal.label}」不允许动作「${a.kind.name}」';
    }
  }
  if (plan.goal.needsReadback &&
      !boardEmpty &&
      (plan.readback == null || plan.readback!.trim().isEmpty)) {
    return '「${plan.goal.label}」需要先读清板上的内容，模型没给出读到的内容';
  }
  return null;
}

/// 是否该触发「局部放大重读」（受限循环的唯一一步）。
///
/// 条件：目标需要读板，且模型指出了用户指代的目标区域。
/// 硬上限由调用方保证（只允许 1 次额外往返）。
bool shouldZoomReadback(IntentPlan plan) {
  if (!plan.goal.needsReadback) return false;
  if (plan.targets.isEmpty) return false;
  final t = plan.targets.first.rect;
  return t != null && t.width >= 8 && t.height >= 8;
}

/// 本地粗分类（关键词）：**只用于提示与兜底决策**，不参与 AI 路径。
///
/// AI 不可用时：猜到「画物体」才走本地规划器；猜到别的目标就明说需要模型，
/// 而不是甩一句「换个词试试」。
IntentGoal? localGoalGuess(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  bool has(List<String> keys) => keys.any(t.contains);
  if (has(['续写', '接着写', '写下去', '补全', '补完', '算完', '解出来'])) {
    return IntentGoal.continueWork;
  }
  if (has(['为什么', '怎么算', '解答', '回答', '等于多少', '答案是'])) {
    return IntentGoal.answer;
  }
  if (has(['改错', '纠错', '错了', '不对'])) return IntentGoal.correct;
  if (has([
    '切到第',
    '切换到第',
    '换到第',
    '切板',
    '切换黑板',
    '第几块板',
    '下一块板',
    '上一块板',
    '新建一块板',
    '新增黑板',
    '聚焦',
    '放大画面',
    '适配画面',
    '适合画面',
  ])) {
    return IntentGoal.navigate;
  }
  if (has(['框', '重点', '强调', '下划线', '箭头'])) return IntentGoal.emphasize;
  if (has(['整理', '排版', '分区', '对齐', '挪'])) return IntentGoal.reorganize;
  if (has(['写', '补一句', '加一句'])) return IntentGoal.writeText;
  if (has(['画', '涂鸦', '来一只', '来一个'])) return IntentGoal.drawObject;
  return null;
}

/// 模型输出**格式**层面的失败（与「计划不自洽」区分）。
enum IntentOutputKind {
  /// 只有推理内容，没有正文（reasoning 型模型没吐 JSON）。
  reasoningOnly,

  /// 正文里找不到 JSON 对象。
  noJson,

  /// 有 JSON 但解析不了（语法错误）。
  badJson,

  /// goal 缺失/不认识。
  badGoal,

  /// 输出被长度上限截断（finish_reason = length：思考/正文共用 max_tokens，
  /// 预算被思考用尽时正文会是空串或不完整的 JSON）。
  truncated,
}

class IntentOutputError extends FormatException {
  final IntentOutputKind kind;

  /// 端点没有接受任何输出预算字段（max_tokens / max_completion_tokens）。
  /// 此时“加大预算”不可能生效，调用方应直接给出可操作提示。
  final bool budgetMissing;

  IntentOutputError(this.kind, [String? message, this.budgetMissing = false])
      : super(message ?? kind.name);
}

/// 当前意图计划格式版本。v2：顶层 `version` + 判别式 action。
const int kIntentPlanVersion = 2;

/// 动作数量上限（防止模型刷一堆动作把板子糊掉）。
const int kMaxIntentActions = 8;

/// 单个 write 动作的字符上限（超出截断并告警，不静默丢）。
const int kMaxWriteChars = 60;

/// 单个 draw_svg 动作的路径长度上限（超出截断并告警）。
const int kMaxSvgChars = 8192;

/// 解析模型输出为 [IntentPlan]。
///
/// [img] 非空时坐标按截图像素解析并映射回世界坐标（与既有变换指令同约定）。
/// 未知 type 不报错但进 warnings——绝不静默丢弃。
IntentPlan parseIntentPlan(String raw, CapturedBoard? img,
    {ChalkPalette palette = ChalkPalette.builtin}) {
  final String block;
  try {
    block = extractJsonBlock(raw);
  } on FormatException {
    throw IntentOutputError(IntentOutputKind.noJson, _excerpt(raw));
  }
  dynamic decoded;
  try {
    decoded = jsonDecode(block);
  } catch (_) {
    // 轻量修复：尾随逗号、中文引号——这两类在真实模型输出里很常见。
    try {
      decoded = jsonDecode(_repairJson(block));
    } catch (_) {
      throw IntentOutputError(IntentOutputKind.badJson, _excerpt(block));
    }
  }
  if (decoded is! Map) {
    throw IntentOutputError(IntentOutputKind.badJson, _excerpt(block));
  }

  // v2 起带 version；旧输出没有该字段时按 v1 兼容，不因此整份重试。
  final versionRaw = decoded['version'];
  final version = versionRaw == null
      ? 1
      : (versionRaw is num
          ? versionRaw.toInt()
          : int.tryParse(versionRaw.toString()));
  if (version == null || version < 1 || version > kIntentPlanVersion) {
    throw IntentOutputError(IntentOutputKind.badJson,
        '不支持的 IntentPlan 版本「$versionRaw」（当前 $kIntentPlanVersion）');
  }

  final goalRaw = (decoded['goal'] ?? '').toString();
  final goal = IntentGoal.parse(goalRaw);
  if (goal == null) {
    throw IntentOutputError(
        IntentOutputKind.badGoal, '缺少可识别的 goal（收到「$goalRaw」）');
  }
  final understanding = (decoded['understanding'] ?? '').toString().trim();
  final note = (decoded['note'] ?? '').toString().trim();
  final readbackRaw = (decoded['readback'] ?? '').toString().trim();
  final questionRaw = (decoded['question'] ?? '').toString().trim();
  final rawActions = decoded['actions'];
  final List rawActionList;
  if (rawActions is List) {
    rawActionList = rawActions;
  } else if (rawActions == null &&
      (goal == IntentGoal.done ||
          goal == IntentGoal.unclear ||
          goal == IntentGoal.enhance)) {
    // 模型常把「空数组」直接省略：这三个目标本来就允许 0 动作，
    // 容错为空列表（否则整份计划被当成 badJson，白白要求重述）。
    rawActionList = const [];
  } else {
    throw IntentOutputError(
        IntentOutputKind.badJson, '缺少 actions 数组：${_excerpt(block)}');
  }

  final warnings = <String>[];
  final modelWarnings = decoded['warnings'];
  if (modelWarnings is List) {
    for (final w in modelWarnings.take(4)) {
      final t = w.toString().trim();
      if (t.isNotEmpty) warnings.add(t);
    }
  }

  final bounds = img == null
      ? null
      : ui.Rect.fromLTWH(0, 0, img.pxW.toDouble(), img.pxH.toDouble());

  // 目标区域（"这段""这道题"）：供放大重读使用。
  final targets = <IntentTarget>[];
  final rawTargets = decoded['targets'];
  if (rawTargets is List) {
    for (final e in rawTargets.take(4)) {
      if (e is! Map) continue;
      var r = parseRectField(e, 'rect') ?? parseRectField(e, 'around');
      if (bounds != null) r = clampRectTo(r, bounds);
      targets.add(IntentTarget(
        rect: (r == null || img == null)
            ? r
            : ui.Rect.fromPoints(
                img.toWorld(r.topLeft), img.toWorld(r.bottomRight)),
        note: e['note']?.toString(),
      ));
    }
  }

  final actions = <IntentAction>[];
  for (final e in rawActionList) {
    if (actions.length >= kMaxIntentActions) {
      warnings.add('动作超过 $kMaxIntentActions 条，多余的已忽略');
      break;
    }
    if (e is! Map) {
      warnings.add('有一个动作不是 JSON 对象，已跳过');
      continue;
    }
    final a = _parseIntentAction(e, bounds, warnings, palette);
    if (a == null) continue;
    actions.add(img == null ? a : _mapToWorld(a, img));
  }

  return IntentPlan(
    version: version,
    goal: goal,
    readback: readbackRaw.isEmpty ? null : readbackRaw,
    targets: targets,
    understanding: understanding.isEmpty ? '（模型未说明理解）' : understanding,
    note: note.isEmpty ? '（模型未说明操作）' : note,
    question: questionRaw.isEmpty ? null : questionRaw,
    actions: actions,
    warnings: warnings.take(6).toList(),
  );
}

IntentAction? _parseIntentAction(
    Map e, ui.Rect? bounds, List<String> warnings, ChalkPalette palette) {
  final typeRaw = (e['type'] ?? '').toString().toLowerCase().trim();
  final svgRaw = e['svg'] ?? e['path'] ?? e['d'];
  final hasSvg = svgRaw is String && svgRaw.trim().isNotEmpty;
  final skill = boardSkillForType(typeRaw, hasSvg: hasSvg);
  if (skill == null) {
    warnings.add('未识别的动作类型「$typeRaw」已跳过');
    return null;
  }
  final kind = skill.kind;
  return _buildIntentAction(kind, e, bounds, warnings, palette);
}

/// 工具调用参数 → 动作（与 JSON 计划共用同一套字段解析、上限与坐标映射）。
///
/// [img] 非空时把图片像素坐标映射回世界坐标。返回 null 时 [warnings] 里是给模型的原因。
IntentAction? parseToolAction(
  BoardSkill skill,
  Map args,
  CapturedBoard? img,
  ChalkPalette palette,
  List<String> warnings,
) {
  final bounds = img == null
      ? null
      : ui.Rect.fromLTWH(0, 0, img.pxW.toDouble(), img.pxH.toDouble());
  final a = _buildIntentAction(skill.kind, args, bounds, warnings, palette);
  if (a == null) return null;
  return img == null ? a : _mapToWorld(a, img);
}

/// 已知动作种类 + 字段表 → 动作；字段缺失/无效时写 [warnings] 并返回 null。
IntentAction? _buildIntentAction(
  IntentKind kind,
  Map e,
  ui.Rect? bounds,
  List<String> warnings,
  ChalkPalette palette,
) {
  final label = e['label']?.toString();
  final colorRaw = e['color'];
  final color = palette.parse(colorRaw);
  final colorName = color == null ? null : palette.nameOf(color);
  if (colorRaw != null && color == null) {
    warnings.add('未识别的颜色「${colorRaw.toString().trim()}」已用默认色');
  }
  var rect = parseRectField(e, 'rect') ??
      parseRectField(e, 'around') ??
      parseRectField(e, 'from');
  var to = parsePointField(e, 'to');
  var arrowFrom = parsePointField(e, 'from');
  var arrowTo = parsePointField(e, 'to');
  var at = (e['at'] is num) ? (e['at'] as num).toDouble() : null;

  if (bounds != null) {
    rect = clampRectTo(rect, bounds);
    to = clampPointTo(to, bounds);
    arrowFrom = clampPointTo(arrowFrom, bounds);
    arrowTo = clampPointTo(arrowTo, bounds);
    if (at != null) at = at.clamp(bounds.top, bounds.bottom).toDouble();
  }

  switch (kind) {
    case IntentKind.write:
      var text = (e['text'] ?? '').toString();
      if (text.trim().isEmpty) {
        warnings.add('写字动作缺少文本，已跳过');
        return null;
      }
      if (text.length > kMaxWriteChars) {
        text = text.substring(0, kMaxWriteChars);
        warnings.add('单段文字超过 $kMaxWriteChars 字，已截断');
      }
      if (rect == null || rect.width < 8 || rect.height < 8) {
        warnings.add('写字动作缺少有效区域，已跳过');
        return null;
      }
      return IntentAction(
          kind: kind,
          rect: rect,
          text: text,
          label: label,
          color: color,
          colorName: colorName);

    case IntentKind.drawSvg:
      var svg = (e['svg'] ?? e['path'] ?? e['d'] ?? '').toString().trim();
      if (svg.isEmpty) {
        warnings.add('画图动作缺少 svg 路径，已跳过');
        return null;
      }
      if (svg.length > kMaxSvgChars) {
        warnings.add('SVG 路径超过 $kMaxSvgChars 字符，已跳过该动作（不切半条路径）');
        return null;
      }
      if (rect == null || rect.width < 8 || rect.height < 8) {
        warnings.add('画图动作缺少有效区域，已跳过');
        return null;
      }
      return IntentAction(
          kind: kind,
          rect: rect,
          svg: svg,
          label: label,
          color: color,
          colorName: colorName);

    case IntentKind.draw:
      final cat = (e['category'] ?? e['object'] ?? '').toString().trim();
      if (cat.isEmpty) {
        warnings.add('画图动作缺少类别，已跳过');
        return null;
      }
      if (rect == null || rect.width < 8 || rect.height < 8) {
        warnings.add('画图动作缺少有效区域，已跳过');
        return null;
      }
      return IntentAction(
          kind: kind,
          rect: rect,
          category: cat,
          label: label,
          color: color,
          colorName: colorName);

    case IntentKind.move:
      if (rect == null || to == null || rect.width < 4 || rect.height < 4) {
        warnings.add('移动动作缺少区域或目标位置（或区域太小），已跳过');
        return null;
      }
      return IntentAction(
          kind: kind,
          rect: rect,
          to: to,
          label: label,
          color: color,
          colorName: colorName);

    case IntentKind.box:
    case IntentKind.underline:
      if (rect == null || rect.width < 4 || rect.height < 2) {
        warnings.add('${kind == IntentKind.box ? '画框' : '下划线'}动作缺少有效区域，已跳过');
        return null;
      }
      return IntentAction(
          kind: kind,
          rect: rect,
          label: label,
          color: color,
          colorName: colorName);

    case IntentKind.arrow:
      if (arrowFrom == null || arrowTo == null) {
        if (rect != null && arrowTo != null) {
          arrowFrom = rect.center;
        } else {
          warnings.add('箭头动作缺少起点或终点，已跳过');
          return null;
        }
      }
      return IntentAction(
          kind: kind,
          arrowFrom: arrowFrom,
          arrowTo: arrowTo,
          label: label,
          color: color,
          colorName: colorName);

    case IntentKind.divide:
      if (at == null) {
        warnings.add('分隔线动作缺少位置（at），已跳过');
        return null;
      }
      return IntentAction(
          kind: kind, at: at, label: label, color: color, colorName: colorName);

    case IntentKind.switchBoard:
      final raw = e['index'] ?? e['board'];
      final b = raw is num ? raw.toInt() : int.tryParse('${raw ?? ''}');
      if (b == null) {
        warnings.add('切换黑板缺少 index，已跳过');
        return null;
      }
      return IntentAction(kind: kind, board: b, label: label);

    case IntentKind.addBoard:
      return IntentAction(kind: kind, label: label);

    case IntentKind.focusRegion:
      if (rect == null || rect.width < 8 || rect.height < 8) {
        warnings.add('聚焦动作缺少有效区域，已跳过');
        return null;
      }
      return IntentAction(kind: kind, rect: rect, label: label);

    case IntentKind.fitBoard:
      return IntentAction(kind: kind, label: label);

    case IntentKind.lessonStep:
      // 板书步骤只在工具调用里出现；JSON 计划里出现就跳过并告警。
      warnings.add('JSON 计划不支持 lesson_step（板书步骤只在工具调用里出现），已跳过');
      return null;
  }
}

IntentAction _mapToWorld(IntentAction a, CapturedBoard img) {
  ui.Rect? rect(ui.Rect? r) => r == null
      ? null
      : ui.Rect.fromPoints(img.toWorld(r.topLeft), img.toWorld(r.bottomRight));
  ui.Offset? point(ui.Offset? p) => p == null ? null : img.toWorld(p);
  return IntentAction(
    kind: a.kind,
    rect: rect(a.rect),
    to: point(a.to),
    text: a.text,
    category: a.category,
    svg: a.svg,
    board: a.board,
    label: a.label,
    color: a.color,
    colorName: a.colorName,
    arrowFrom: point(a.arrowFrom),
    arrowTo: point(a.arrowTo),
    at: a.at == null ? null : img.toWorld(ui.Offset(0, a.at!)).dy,
    payload: a.payload,
  );
}

/// 轻量 JSON 修复（字符串感知）：字符串外的中文引号换成英文引号、
/// 去掉 `}`/`]` 前的尾随逗号；**字符串内部原样保留**——
/// readback/note/text 里的 “…” 不能被篡改（否则文本被改坏或二次解析仍失败）。
String _repairJson(String s) {
  final out = StringBuffer();
  // null = 字符串外；`"` = ASCII 引号开启的字符串；`cjk` = 中文引号开启的字符串。
  String? quote;
  var i = 0;
  while (i < s.length) {
    final c = s[i];
    if (quote != null) {
      if (c == '\\' && i + 1 < s.length) {
        out.write(c);
        out.write(s[i + 1]);
        i += 2;
        continue;
      }
      if (quote == '"') {
        if (c == '"') quote = null;
        out.write(c); // 字符串内的中文引号/逗号原样保留
      } else {
        // 中文引号开启的字符串：对应中文引号识别为结束，内部其它字符原样保留。
        if (c == '\u201d' || c == '\u201c') {
          quote = null;
          out.write('"');
        } else {
          out.write(c);
        }
      }
      i++;
      continue;
    }
    if (c == '"') {
      quote = '"';
      out.write(c);
      i++;
      continue;
    }
    if (c == '\u201c' || c == '\u201d') {
      quote = 'cjk';
      out.write('"');
      i++;
      continue;
    }
    if (c == '\u2018' || c == '\u2019') {
      out.write("'");
      i++;
      continue;
    }
    if (c == ',') {
      // 字符串外：后随（可含空白）`}` 或 `]` → 尾逗号，丢弃。
      var j = i + 1;
      while (j < s.length) {
        final n = s[j];
        if (n == ' ' || n == '\n' || n == '\r' || n == '\t') {
          j++;
        } else {
          break;
        }
      }
      if (j < s.length && (s[j] == '}' || s[j] == ']')) {
        i++;
        continue;
      }
    }
    out.write(c);
    i++;
  }
  return out.toString();
}

String _excerpt(String s) {
  final t = s.trim();
  if (t.isEmpty) return '(模型返回了空内容)';
  return t.length > 200 ? '${t.substring(0, 200)}…' : t;
}

/// 系统提示：**先定目标，再给动作**。
///
/// [categories] 是可选类别清单（英文类名 + 中文名）。普通 AI 路径不传，
/// 因为 draw_svg 是自由作画；只有“能画什么/Quick Draw 兜底”才需要。
///
/// [zoomRect] 非空时是「局部放大重读」：附图只包含该区域，模型要重新读并修订。
String intentSystemPrompt({
  required String userText,
  required List<(String name, String zh)> categories,
  CapturedBoard? img,
  ui.Rect? bounds,
  bool zoom = false,
  bool enhance = false,
  String? emptyDirective,
  bool hasOwnInk = false,
  ChalkPalette palette = ChalkPalette.builtin,
  bool compact = false,

  /// 普通请求把用户话放在 user message（避免 system/user 各一份）；
  /// 直接调用本函数做提示词测试/特殊通道时保留。
  bool includeUserText = true,
}) {
  final coord = img != null
      ? '随附图片是用户当前黑板的${zoom ? '局部放大' : ''}截图，'
          '尺寸 ${img.pxW}x${img.pxH} 像素。'
          '所有坐标使用【图片像素坐标】：左上角 (0,0)，右下角 (${img.pxW},${img.pxH})。'
          '${zoom ? '' : '这张图覆盖的就是**允许落笔的整个区域**——落笔区域必须落在这张图之内。'}'
      : '本次没有截图。坐标使用世界坐标，内容范围 '
          'x${bounds?.left.round()}~${bounds?.right.round()} '
          'y${bounds?.top.round()}~${bounds?.bottom.round()}。';
  final catalog = categories.map((c) => '${c.$1}(${c.$2})').join('、');
  final catalogNote =
      categories.isEmpty ? '' : '常见物体名（仅供理解用户要画什么；draw_svg 不限于这些）：$catalog\n';
  final zoomNote = zoom
      ? '\n**这是局部放大重读**：附图只包含用户指的那一块，请重新仔细读一遍，'
          '然后给出修订后的完整 JSON（不要只说"看清楚了"）。\n'
      : '';
  final opening = enhance
      ? '你是智能黑板上的 AI 执笔者。用户**长按了 AI 按钮、没有说话**，'
          '意思是「让黑板上的想法变得更完整、更清晰、更容易理解」。'
      : '你是智能黑板上的 AI 执笔者。用户正在黑板上写写画画。'
          '${includeUserText ? '用户对你说：「$userText」。' : ''}';
  final enhanceNote = enhance
      ? '\n**本次是「智能完善」**：goal 必须固定输出 "enhance"，不要输出别的 goal。'
          '目标不是「多画几个东西」，而是把板面上散落的元素补足、排版成一件'
          '**内容丰富、有意义的完整作品**（或者在已有作品上更进一步）。\n'
          '先在 note 里用一行写清：作品类型（预设名）+ 整体构图（标题在哪、分几块、每块放什么）；'
          '再给动作（写字、draw_svg、移动、框选、下划线、箭头、分隔线都可以）。\n'
          '${compositionPresetPrompt()}'
          '执行要求：\n'
          '· 现有元素是作品的种子：围绕它们补足，必要时用 move 重排、'
          '用 divide/box/underline/arrow 分区与连接；'
          '不要把用户写的内容当成错误去纠正或大幅改写。\n'
          '· 每个新增元素都要服务于主题和构图（标题、栏目、插图、旁白、连线），不要机械地堆元素。\n'
          '· 颜色分工：标题与重点用黄，正文用白，点缀用蓝/绿/粉；同一块内不超过三种颜色。\n'
          '· 留白与对齐：块与块之间留出间距，同一层级的元素对齐，不要互相压住。\n'
          '${hasOwnInk ? '· 摘要里标为「你上一轮画的」的簇是你自己之前画的内容：'
              '可以在它上面继续补充、美化，但不要大幅改写；已经很完整就少动或不动\n' : ''}'
          '· 只有板面已经是完整作品、几乎没有空白时，才可以不给动作（actions 为空）并在 note 里说明原因；'
          '只要还有明显空白（板面结构里给出了空白比例），就必须按所选作品类型补足到完整。\n'
          '${emptyDirective != null ? '· 板面是空的：$emptyDirective\n' : ''}'
          '只要板面不是空的，就必须先在 readback 里原文转写你读到的内容；'
          '板面为空时 readback 可以省略。\n'
      : '';
  final example = enhance
      ? '{"version":2,"goal":"enhance","readback":"关键词：猫、房子",'
          '"actions":[{"type":"write","text":"猫住在房子里","rect":[40,60,320,90],"color":"黄"},'
          '{"type":"draw_svg","svg":"M 10 90 L 50 10 L 90 90 Z",'
          '"rect":[60,180,180,180],"label":"山","color":"白"}]}\n'
      : '{"version":2,"goal":"continue_work","readback":"10^{22} + 3^4",'
          '"actions":[{"type":"write","text":"= \$10^{22}+81\$",'
          '"rect":[340,30,300,120]}]}\n';
  final compactNote = compact
      ? '**本次是预算精简重试**：只输出 1–3 个动作；省略 understanding/note/targets/warnings；'
          'draw_svg 只画轮廓，不要阴影/纹理/重复描边，单条 svg ≤1200 字符；不要解释。${String.fromCharCode(10)}'
      : '';
  return '$opening$coord$zoomNote$enhanceNote${String.fromCharCode(10)}$compactNote'
      '$kCanvasIsBlackboardRule\n'
      '你要**接过画笔**帮用户完成这件事，但只输出【语义动作 JSON】——'
      '实际笔画与几何全部由应用在本地执行（文字用真实笔顺字形，物体用真实手绘笔顺）。\n'
      '输出格式固定为 `{"version":2,"goal":"...","actions":[...]}`；version 必须是 2。\n'
      '**先判断用户要什么**：如果用户是在要求切换黑板、新建黑板、聚焦/放大某块区域、或适配画面'
      '（例如「切到第 2 块」「看下一块板」「新建一块板」「放大这一块」「把画面适配一下」），'
      'goal 必须是 navigate，只输出 switch_board / add_board / focus_region / fit_board，'
      '**绝对不要**用 write / draw_svg 去代替，也不要去画东西。\n'
      'goal 只能是：draw_object（画物体｜draw_svg）、write_text（写文字｜只能 write）、'
      'continue_work（续写/补全｜write+装饰，必须 readback）、'
      'answer（解答板上问题｜write+装饰，必须 readback）、'
      'emphasize（强调｜box/underline/arrow）、'
      'reorganize（整理｜move/divide+装饰）、'
      'correct（纠错｜write+装饰，必须 readback）、'
      'navigate（视图导航｜switch_board/add_board/focus_region/fit_board）、'
      'unclear（读不清板面｜actions 必须为空，用 question 反问）、'
      'enhance（智能完善｜全部动作可用，必须 readback）、'
      'done（完成｜actions 必须为空，多步任务收工）。\n'
      'goal 的取值必须是上面列出的英文名之一（画东西写 draw_object，不要写成动作名 draw_svg / draw）。\n'
      '${boardActionPromptLine()}\n'
      'actions 字段始终是数组（没有动作也要写 "actions":[]）；'
      'understanding/note/targets/warnings 都可省略，不要为了凑字段而写。\n'
      'switch_board 的 index 从 0 开始（第 1 块是 0，第 2 块是 1）；'
      'focus_region/fit_board 只在无限画布有效（板组会忽略）；'
      '视图动作在同一轮里先执行，再落笔——可以先 switch_board 再 write/draw_svg。\n'
      '颜色：color 只能从这些粉笔色名里选：${palette.names.join('、')}'
      '（用户粉笔盒里的粉笔；黑板是深色底，只有这些浅色）。'
      '不写或写了色板之外的颜色就用默认色。同一份内容的不同部分可以用不同颜色'
      '（例如标题用黄、过程用白、答案用绿、强调框用红）。\n'
      '画任何东西（物体、场景、图形）都用 draw_svg：svg 是标准 SVG path 的 d 字符串，'
      '可用 M/L/H/V/C/Q/T/S/A/Z 命令（A/a 弧线已支持），坐标 0~100 即可；'
      'rect=[x,y,宽,高] 是目标区域；已停用的 draw（Quick Draw）不要输出。\n'
      '$catalogNote'
      '写数学式用 \$...\$，只支持 \\frac{}{}、^{}、_{}、\\sqrt{}、\\sqrt[n]{} 与 '
      '\\times \\div \\pm \\le \\ge \\ne \\approx \\pi \\sum \\int \\infty。\n'
      '列竖式用 \\vadd{123}{45}、\\vsub{123}{45}、\\vmul{123}{45}、'
      '\\vdiv{288}{12}（仅非负整数；用户说「列竖式/竖式计算」时才用）。\n'
      '坐标系写 \$\\axes{-3}{3}{-2}{2}\$；几何图写 \$\\circle{1.2}\$、'
      '\$\\triangle{3}{2}\$（两条直角边）、\$\\square{2}\$（单位 em）。\n'
      '读黑板上的数学式时，readback 必须逐字符转写数字、字母与运算符'
      '（+ - × ÷ =、x、y、?），不许只挑两个数字相加；'
      '看不清的字符写 ? 并在 question 里说明。\n'
      '画场景（多个物体）时：天空类靠上、地面类靠下，近处大、远处小，'
      '物体之间留出空隙；最多 6 个主要元素，不要把细节拆成十几个动作。\n'
      '任务需要多步（换板、补画、聚焦…）时可以只给当前一步：应用执行后会把结果附在下一轮开头，'
      '再让你决定下一步；全部完成时输出 {"goal":"done","actions":[]}。\n'
      '约束：绝不输出 strokes/points 笔画坐标；不要为了谨慎而反问——读不清才反问；'
      '摘要若列出「已擦除区域」，那是用户主动擦掉的内容，不要主动复原，'
      '除非用户明确要求重写；'
      'actions ≤ $kMaxIntentActions 条，单段 write ≤ $kMaxWriteChars 字；'
      '落笔区域避开已有内容、不超出截图范围；读不清才反问，'
      '否则直接按最可能的理解画。\n'
      '示例（照这个形状输出）：\n'
      '$example'
      '视图操作示例：{"version":2,"goal":"navigate",'
      '"actions":[{"type":"switch_board","index":1}]}\n'
      '现在只输出这个 JSON 对象本身：不要 markdown 围栏、不要解释、不要任何前后缀。';
}

/// 工具调用（function calling）模式的系统提示：模型通过技能注册表里的工具操作画板。
///
/// 与 [intentSystemPrompt] 的区别：不要求输出 JSON 计划，改用工具调用；
/// 工具清单由注册表生成，坐标约定、颜色与数学式写法与 JSON 模式保持一致。
String toolSystemPrompt({
  CapturedBoard? img,
  ui.Rect? bounds,
  ChalkPalette palette = ChalkPalette.builtin,
  bool enhance = false,
  Iterable<BoardSkill>? skills,
  String? roleNote,
}) {
  final coord = img != null
      ? '随附图片是用户当前黑板的截图，尺寸 ${img.pxW}x${img.pxH} 像素。'
          '所有坐标使用【图片像素坐标】：左上角 (0,0)，右下角 (${img.pxW},${img.pxH})。'
          '这张图覆盖的就是**允许落笔的整个区域**——落笔区域必须落在这张图之内。'
      : '本次没有截图。坐标使用世界坐标，内容范围 '
          'x${bounds?.left.round()}~${bounds?.right.round()} '
          'y${bounds?.top.round()}~${bounds?.bottom.round()}。';
  final tools = [
    for (final s in skills ?? exposedBoardSkills)
      '· ${s.type}：${s.description}（参数：${s.properties.keys.join('、')}）',
  ].join('\n');
  final enhanceNote = enhance
      ? '\n**本次是「智能完善」**：用户没有说话，意思是「让黑板上的想法变得更完整、更清晰、更容易理解」。'
          '目标不是「多画几个东西」，而是把板面上散落的元素补足、排版成一件'
          '**内容丰富、有意义的完整作品**。\n'
          '先在回复文字里用一行写清：作品类型（预设名）+ 整体构图（标题在哪、分几块、每块放什么）；再调用工具。\n'
          '${compositionPresetPrompt()}'
          '执行要求：\n'
          '· 现有元素是作品的种子：围绕它们补足，必要时用 move 重排、'
          '用 divide/box/underline/arrow 分区与连接；不要把用户写的内容当成错误去纠正或大幅改写。\n'
          '· 每个新增元素都要服务于主题和构图（标题、栏目、插图、旁白、连线），不要机械地堆元素。\n'
          '· 颜色分工：标题与重点用黄，正文用白，点缀用蓝/绿/粉；同一块内不超过三种颜色。\n'
          '· 留白与对齐：块与块之间留出间距，同一层级的元素对齐，不要互相压住。\n'
          '· 只要板面还有明显空白（板面结构里给出了空白比例），就必须按所选作品类型补足到完整；'
          '确实没有可补充的，就不调用工具、直接说明原因。\n'
      : '';
  return '你是智能黑板上的 AI 执笔者。用户正在黑板上写写画画，你通过工具接过画笔。\n'
      '$coord\n'
      '可用工具：\n$tools\n'
      '规则：\n'
      '· 实际笔画与几何全部由应用在本地执行；你不要输出笔画坐标。rect=[x,y,宽,高]，点=[x,y]。\n'
      '· $kCanvasIsBlackboardRule\n'
      '· 一次可以调用多个工具；每个工具执行后会告诉你结果（落笔数、告警、当前板面）。\n'
      '· 需要读板上已有内容时，先在回复文字里原文写出你读到的内容，再调用工具。\n'
      '· 只允许操作当前板：不要切换或新增黑板。\n'
      '· 颜色：color 只能从这些粉笔色名里选：${palette.names.join('、')}；不写就用默认色。\n'
      '· 画任何东西（物体、场景、图形）都用 draw_svg：svg 是标准 SVG path 的 d 字符串'
      '（M/L/H/V/C/Q/T/S/A/Z），坐标 0~100；rect 是目标区域。\n'
      '· 要分步骤讲清一件事或画一幅画时，用 $lessonStepToolType（title、caption、marks），'
      '每完成一步调用一次；同一轮板书的后一步只追加新笔迹，不重复描旧图。\n'
      '· 写数学式用 \$...\$，只支持 \\frac{}{}、^{}、_{}、\\sqrt{} 与 '
      '\\times \\div \\pm \\le \\ge \\ne \\approx \\pi \\sum \\int \\infty。\n'
      '· 全部做完后，不再调用工具，用一句话说明你做了什么。\n'
      '${roleNote ?? ''}$enhanceNote';
}
