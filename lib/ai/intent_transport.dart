import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import 'ai_budget.dart';
import 'ai_config.dart';
import 'ai_dialect.dart';
import 'board_capture.dart';
import 'board_observation.dart' show BoardSnapshot;
import 'chalk_palette.dart';
import 'http_ai_transport.dart'
    show AiHttpException, AssistantText, extractAssistantText, normalizeChatUrl;
import 'intent_diagnostics.dart';
import 'intent_history.dart';
import 'intent_plan.dart';

/// 意图请求：用户一句话 + 板面截图（AI 的眼睛）+ 可选类别清单。
///
/// 类别清单默认不进入 prompt；只有 [includeCatalog] 为 true 时才带。
class IntentRequest {
  final String userText;
  final CapturedBoard? image;
  final ui.Rect? bounds;
  final List<(String name, String zh)> categories;

  /// 局部放大重读：附图只含用户指的那一块，要求模型重读并修订。
  final bool zoom;

  /// 板面结构摘要（笔画簇），让模型不必只靠视觉猜「这段」是哪几笔。
  final String? structure;

  /// v2：结构化板面快照（稳定区域 id + 修订号）。摘要由它派生。
  final BoardSnapshot? board;

  /// 重述模式：上一次输出不是 JSON，这次只要求 JSON（上限 1 次）。
  final bool repair;

  /// 本次请求的思考开关（null = 用配置里的设置）。
  /// 用于「模型只给推理」时自动关掉思考重试一次。
  final ThinkingMode? thinkingOverride;

  /// 智能完善（长按 AI）：没有用户话，模型自行判断目标。
  final bool enhance;

  /// 空板随机发挥时注入的指令（场景绘画 / 文字+配图）。
  final String? emptyDirective;

  /// 本次可选的粉笔色板（用户粉笔盒里与底色有足够对比度的粉笔）。
  final ChalkPalette palette;

  /// 最近几轮操作摘要（会话上下文，最多 3 轮）。
  final List<IntentTurn> history;

  /// 项目级观察摘要（几块板、当前页、模式、相机/可见区域）。
  final String? projectSummary;

  /// 多步循环：之前各步的结果摘要（第一轮为 null）。
  final String? stepFeedback;

  /// 覆盖本次请求的 max_tokens（测试/特殊端点用；null = 使用用户配置）。
  final int? maxTokensOverride;

  /// 精简重试：只输出 1–3 个动作、省略可选字段、短 SVG。
  final bool compact;

  /// 是否把 345 类涂鸦目录塞进 system prompt。
  ///
  /// 默认 false：AI 主路径用 draw_svg 自由作画，目录只增加输入、不约束输出；
  /// 仅「能画什么/本地 Quick Draw 兜底」等特殊请求才需要打开。
  final bool includeCatalog;

  const IntentRequest({
    required this.userText,
    required this.categories,
    this.image,
    this.bounds,
    this.zoom = false,
    this.structure,
    this.board,
    this.repair = false,
    this.thinkingOverride,
    this.enhance = false,
    this.emptyDirective,
    this.palette = ChalkPalette.builtin,
    this.history = const [],
    this.projectSummary,
    this.stepFeedback,
    this.maxTokensOverride,
    this.compact = false,
    this.includeCatalog = false,
  });

  IntentRequest copyWith(
          {bool? repair,
          ThinkingMode? thinkingOverride,
          int? maxTokensOverride,
          bool? compact,
          bool? includeCatalog}) =>
      IntentRequest(
        userText: userText,
        categories: categories,
        image: image,
        bounds: bounds,
        zoom: zoom,
        structure: structure,
        board: board,
        repair: repair ?? this.repair,
        thinkingOverride: thinkingOverride ?? this.thinkingOverride,
        enhance: enhance,
        emptyDirective: emptyDirective,
        palette: palette,
        history: history,
        projectSummary: projectSummary,
        stepFeedback: stepFeedback,
        maxTokensOverride: maxTokensOverride ?? this.maxTokensOverride,
        compact: compact ?? this.compact,
        includeCatalog: includeCatalog ?? this.includeCatalog,
      );
}

/// 用户主动取消意图请求。
class IntentCancelled implements Exception {
  const IntentCancelled();
  @override
  String toString() => '已取消';
}

/// 模型给了**坏计划**（不自洽 / 该读板却没读 / 目标无法识别）。
///
/// 与「AI 不可用」严格区分：坏计划**不许落本地兜底**——
/// 否则会用本地规则画出用户根本没要求的东西。
class IntentRejected implements Exception {
  final String reason;
  const IntentRejected(this.reason);
  @override
  String toString() => reason;
}

/// 这个需求本地没有兜底能力，必须靠模型（读板/写字/整理等）。
class IntentNeedsModel implements Exception {
  final String goalLabel;
  const IntentNeedsModel(this.goalLabel);
  @override
  String toString() => '「$goalLabel」需要模型';
}

/// 意图传输通道。
abstract class IntentTransport {
  Future<IntentPlan> planFor(IntentRequest request);

  /// 取消进行中的请求（用户点「算了」）。实现必须让 planFor 抛 [IntentCancelled]。
  void cancel();
}

/// 真实意图通道：OpenAI 兼容 chat/completions（端点由用户在设置里自配）。
///
/// - 只在用户已配置端点且主动触发时才会发请求；本类不内置任何默认端点。
/// - 失败/超时/解析失败一律抛出，由调用方落本地规划器——**绝不自动重试远程**。
/// - 支持取消：取消后立即放弃响应，不写板。
class HttpIntentTransport implements IntentTransport {
  final AiConfig config;
  final Duration timeout;

  /// 可注入的 client 工厂（单测用假上游；生产恒为真实 client）。
  final http.Client Function() clientFactory;

  HttpIntentTransport(
    this.config, {
    this.timeout = const Duration(seconds: 45),
    http.Client Function()? clientFactory,
  }) : clientFactory = clientFactory ?? http.Client.new;

  http.Client? _client;
  bool _cancelled = false;

  @override
  void cancel() {
    _cancelled = true;
    _client?.close();
    _client = null;
  }

  @override
  Future<IntentPlan> planFor(IntentRequest request) async {
    // 取消是黏性的：同一 transport 实例一旦 cancel()，之后的任何重试/重述/
    // 放大重读都直接抛 IntentCancelled（取消要贯穿整个 run，不能重试时自愈）。
    if (_cancelled) throw const IntentCancelled();
    final client = _client = clientFactory();
    try {
      final mode = request.thinkingOverride ?? config.thinking;
      // 端点能力不一：从「学到的方言」开始（没学过则从最完整的 json_schema
      // 试起），每次只在 400/415/422/501（字段不被接受）时沿降级链退一档，
      // 成功后把实际能用的组合写进缓存，下次不再反复试错。
      final cached = AiDialectCache.get(config.endpoint, config.model);
      final base = cached ?? const AiDialect(json: JsonResponseMode.schema);
      final requested = request.maxTokensOverride ?? config.maxOutputTokens;
      final options = dialectFallbacks(base);
      // 没有预算字段时只尝试真实不同的请求，也不要把「没尝试」缓存成「不支持」。
      final variants = requested == null
          ? options.map((d) => d.copyWith(maxTokens: base.maxTokens)).toSet()
          : options;
      final cachedBudget = AiBudgetCache.get(config.endpoint, config.model);
      final startBudget = requested != null &&
              cachedBudget != null &&
              cachedBudget < requested
          ? cachedBudget
          : requested;
      final budgets = startBudget == null
          ? const <int?>[null]
          : _budgetCandidates(startBudget);
      AiHttpException? lastErr;
      IntentPlan? deferredNoBudget;
      var attempt = 0;
      try {
        for (final budget in budgets) {
          var budgetRejected = false;
          for (final d in variants) {
            if (_cancelled) throw const IntentCancelled();
            attempt++;
            try {
              final plan = await _attempt(
                client,
                request.copyWith(maxTokensOverride: budget),
                dialect: d,
                thinking: mode,
                attempt: attempt,
              );
              // 已经因为预算被拒时，不要被“去掉预算字段后成功”骗过去：
              // 先记住它，继续试更小的预算；都失败再退回这个无预算结果。
              if (budget != null &&
                  d.maxTokens == MaxTokensField.none &&
                  budgetRejected) {
                deferredNoBudget = plan;
                continue;
              }
              // 成功值 = 端点实际接受的上限：下次直接从这里开始。
              // 用户主动设了更小的值时不要拿它覆盖端点上限（requested == budget）。
              if (budget != null &&
                  d.maxTokens != MaxTokensField.none &&
                  (cachedBudget == null ||
                      (budget < cachedBudget && requested! > budget))) {
                AiBudgetCache.put(config.endpoint, config.model, budget);
              }
              return plan;
            } on AiHttpException catch (e) {
              final bad = e.status == 400 ||
                  e.status == 415 ||
                  e.status == 422 ||
                  e.status == 501;
              if (!bad) rethrow;
              lastErr = e;
              if (_looksLikeBudgetError(e)) budgetRejected = true;
            }
          }
          // 只有“预算过大”才继续降档；schema/字段错误降预算也没用。
          if (budgetRejected && budget != null && budget > 8192) continue;
          break;
        }
        if (deferredNoBudget != null) return deferredNoBudget;
        // 所有变体都被 4xx 拒绝：清掉学到的方言/预算，下次从头探测
        // （端点/代理可能换了实现；缓存也可能已过时）。
        AiDialectCache.remove(config.endpoint, config.model);
        AiBudgetCache.remove(config.endpoint, config.model);
        throw lastErr ?? const AiHttpException(-1, '端点拒绝了所有请求变体');
      } on TimeoutException {
        if (_cancelled) throw const IntentCancelled();
        const err = AiHttpException(-1, '请求超时（模型或网络无响应）');
        IntentDiagnostics.failure(
          endpoint: config.endpoint,
          model: config.model,
          attempt: 0,
          error: err,
        );
        throw err;
      } on http.ClientException catch (e) {
        if (_cancelled) throw const IntentCancelled();
        final err = AiHttpException(-1, '网络错误：$e（web 端最常见原因：端点不支持浏览器 CORS 直连）');
        IntentDiagnostics.failure(
          endpoint: config.endpoint,
          model: config.model,
          attempt: 0,
          error: err,
        );
        throw err;
      }
    } finally {
      client.close();
      if (identical(_client, client)) _client = null;
    }
  }

  Future<IntentPlan> _attempt(
    http.Client client,
    IntentRequest request, {
    required AiDialect dialect,
    required ThinkingMode thinking,
    required int attempt,
  }) async {
    final body =
        buildIntentBody(config, request, thinking: thinking, dialect: dialect);
    final budget = body['max_tokens'] ?? body['max_completion_tokens'];
    final budgetMissing = budget == null &&
        (request.maxTokensOverride ?? config.maxOutputTokens) != null;
    final budgetField = body.containsKey('max_tokens')
        ? 'max_tokens'
        : body.containsKey('max_completion_tokens')
            ? 'max_completion_tokens'
            : 'none';
    final msgs = body['messages'] as List;
    final systemChars = ((msgs[0] as Map)['content'] as String).length;
    final userContent = (msgs[1] as Map)['content'];
    // 有截图时 content 是 [text, image_url]；不要为了日志 jsonEncode 整张 base64。
    final userChars = userContent is String
        ? userContent.length
        : (userContent as List).fold<int>(
            0,
            (n, p) =>
                n +
                (p is Map && p['text'] is String
                    ? (p['text'] as String).length
                    : 0),
          );
    IntentDiagnostics.request(
      endpoint: config.endpoint,
      model: config.model,
      dialect: dialect,
      thinking: thinking,
      budget: budget is num ? budget.toInt() : null,
      budgetField: budgetField,
      attempt: attempt,
      compact: request.compact,
      systemChars: systemChars,
      userChars: userChars,
      hasImage: request.image != null,
    );
    final res = await client
        .post(
          Uri.parse(normalizeChatUrl(config.endpoint)),
          headers: _headers,
          body: jsonEncode(body),
        )
        .timeout(timeout);
    if (_cancelled) throw const IntentCancelled();
    if (res.statusCode != 200) {
      final err = AiHttpException(res.statusCode,
          res.body.length > 300 ? res.body.substring(0, 300) : res.body);
      IntentDiagnostics.failure(
        endpoint: config.endpoint,
        model: config.model,
        attempt: attempt,
        status: res.statusCode,
        error: err,
      );
      throw err;
    }
    final AssistantText text;
    try {
      text = extractAssistantText(res);
    } on FormatException catch (e) {
      // HTTP 200 但响应体不是 chat/completions JSON（代理返回 HTML、端点错路径等）：
      // 这是传输/端点问题，不是模型输出格式问题——必须归为 AiHttpException
      // 走「AI 不可用」分支（允许本地兜底），不能误报成「模型格式错」。
      final err = AiHttpException(
          res.statusCode, '响应不是有效的 chat/completions JSON：${e.message}');
      IntentDiagnostics.failure(
        endpoint: config.endpoint,
        model: config.model,
        attempt: attempt,
        status: res.statusCode,
        error: err,
      );
      throw err;
    }
    // 端点在协议层接受了这套方言（HTTP 200 且响应体可读）：记住它。
    // 即使模型内容格式之后还要重述，请求字段本身已经验证可用。
    AiDialectCache.put(config.endpoint, config.model, dialect);

    void logResponse(String outcome, {int? actions}) {
      IntentDiagnostics.response(
        endpoint: config.endpoint,
        model: config.model,
        status: res.statusCode,
        finishReason: text.finishReason,
        promptTokens: text.promptTokens,
        completionTokens: text.completionTokens,
        totalTokens: text.totalTokens,
        contentChars: text.content.length,
        reasoningChars: text.reasoning.length,
        outcome: outcome,
        actions: actions,
      );
    }

    if (text.reasoningOnly) {
      logResponse('reasoningOnly');
      final err = IntentOutputError(
          IntentOutputKind.reasoningOnly,
          text.truncated ? 'finish_reason=length：思考耗尽输出预算，正文为空' : null,
          budgetMissing);
      IntentDiagnostics.failure(
        endpoint: config.endpoint,
        model: config.model,
        attempt: attempt,
        kind: err.kind.name,
        budgetMissing: err.budgetMissing,
        error: err,
      );
      throw err;
    }
    // 有正文但 finish_reason=length：JSON 很可能被截断。
    // 只有用户设了额度却因兼容性未发送时才标记 budgetMissing。
    final likelyTruncated = text.finishReason == null &&
        budget is num &&
        text.completionTokens != null &&
        text.completionTokens! >= (budget * 0.98);
    if (text.truncated || likelyTruncated) {
      logResponse('truncated');
      final err = IntentOutputError(
          IntentOutputKind.truncated,
          likelyTruncated
              ? 'finish_reason 缺失，但 completion_tokens=${text.completionTokens} 接近预算 $budget'
              : null,
          budgetMissing);
      IntentDiagnostics.failure(
        endpoint: config.endpoint,
        model: config.model,
        attempt: attempt,
        kind: err.kind.name,
        budgetMissing: err.budgetMissing,
        error: err,
      );
      throw err;
    }
    try {
      final plan = parseIntentPlan(text.content, request.image,
          palette: request.palette);
      logResponse('ok', actions: plan.actions.length);
      return plan;
    } on IntentOutputError catch (err) {
      logResponse(err.kind.name);
      IntentDiagnostics.failure(
        endpoint: config.endpoint,
        model: config.model,
        attempt: attempt,
        kind: err.kind.name,
        budgetMissing: err.budgetMissing,
        error: err,
      );
      rethrow;
    }
  }

  Map<String, String> get _headers {
    final h = <String, String>{'Content-Type': 'application/json'};
    if (config.apiKey.isNotEmpty) {
      h['Authorization'] = 'Bearer ${config.apiKey}';
    }
    return h;
  }
}

/// 预算降档候选：从当前起点开始，只往下试 16K/8K；不会比用户/端点更小。
List<int> _budgetCandidates(int start) {
  final out = <int>[start];
  for (final b in const [16384, 8192]) {
    if (b < start && !out.contains(b)) out.add(b);
  }
  return out;
}

/// 400 响应是否在说「输出预算太大」。
///
/// 只在明确提到 max_tokens / 输出 token 上限时降档；schema/字段错误降预算
/// 没有意义，反而会多打请求。
bool _looksLikeBudgetError(AiHttpException e) {
  final body = e.body.toLowerCase();
  return body.contains('max_tokens') ||
      body.contains('max_completion_tokens') ||
      body.contains('max_output_tokens') ||
      body.contains('output token limit') ||
      body.contains('too many output tokens') ||
      body.contains('maximum number of tokens');
}

const Map<String, dynamic> _rectSchema = <String, dynamic>{
  'type': 'array',
  'items': <String, dynamic>{'type': 'number'},
  'minItems': 4,
  'maxItems': 4,
};

const Map<String, dynamic> _pointSchema = <String, dynamic>{
  'type': 'array',
  'items': <String, dynamic>{'type': 'number'},
  'minItems': 2,
  'maxItems': 2,
};

Map<String, dynamic> _actionVariant(
  String type,
  List<String> required, [
  Map<String, dynamic> properties = const {},
]) =>
    <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'type': <String, dynamic>{'const': type},
        'color': <String, dynamic>{'type': 'string'},
        ...properties,
      },
      'required': <String>['type', ...required],
      'additionalProperties': true,
    };

/// IntentPlan v2 的严格判别式 schema：顶层 version + goal 枚举，
/// actions 用 `oneOf` 按 `type` 区分（write/draw_svg/...）。
///
/// 仍保留 `additionalProperties: true` 与 `strict: false`：不同端点对
/// 严格 structured outputs 的支持差异很大，schema 负责“教形状”，
/// 真正的容错与拒绝在本地 parser 里完成。
final Map<String, dynamic> intentPlanJsonSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{
    'version': <String, dynamic>{
      'type': 'integer',
      'const': kIntentPlanVersion
    },
    'goal': <String, dynamic>{
      'type': 'string',
      'enum': IntentGoal.values.map((g) => g.apiName).toList(),
    },
    'readback': <String, dynamic>{'type': 'string'},
    'note': <String, dynamic>{'type': 'string'},
    'question': <String, dynamic>{'type': 'string'},
    'understanding': <String, dynamic>{'type': 'string'},
    'targets': <String, dynamic>{
      'type': 'array',
      'items': <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{'rect': _rectSchema},
        'additionalProperties': true,
      },
    },
    'actions': <String, dynamic>{
      'type': 'array',
      'items': <String, dynamic>{
        'oneOf': <Map<String, dynamic>>[
          _actionVariant('write', [
            'text',
            'rect'
          ], {
            'text': {'type': 'string'},
            'rect': _rectSchema
          }),
          _actionVariant('draw_svg', [
            'svg',
            'rect'
          ], {
            'svg': {'type': 'string'},
            'rect': _rectSchema,
            'label': {'type': 'string'},
          }),
          _actionVariant('move', ['from', 'to'],
              {'from': _rectSchema, 'to': _pointSchema}),
          _actionVariant('box', [
            'around'
          ], {
            'around': _rectSchema,
            'label': {'type': 'string'}
          }),
          _actionVariant('underline', ['around'], {'around': _rectSchema}),
          _actionVariant('arrow', ['from', 'to'],
              {'from': _pointSchema, 'to': _pointSchema}),
          _actionVariant('divide', [
            'at'
          ], {
            'at': {'type': 'number'}
          }),
          _actionVariant('switch_board', [
            'index'
          ], {
            'index': {'type': 'integer'}
          }),
          _actionVariant('add_board', const []),
          _actionVariant('focus_region', ['rect'], {'rect': _rectSchema}),
          _actionVariant('fit_board', const []),
        ],
      },
    },
  },
  'required': <String>['version', 'goal', 'actions'],
  'additionalProperties': true,
};

/// 组装意图请求体（纯函数，便于单测）。
///
/// [jsonMode] = false 强制不带 response_format；true 时按 [dialect].json 决定
/// json_schema / json_object / 不带。[dialect] 是端点上「学到的方言」：
/// 控制 response_format、temperature、思考字段、max_tokens 字段名。
Map<String, dynamic> buildIntentBody(
  AiConfig config,
  IntentRequest request, {
  bool jsonMode = true,
  ThinkingMode? thinking,
  AiDialect dialect = const AiDialect(),
}) {
  final img = request.image;
  final userText = StringBuffer()
    ..writeln(request.enhance
        ? '用户长按了 AI 按钮（没有说话）：请按「智能完善」处理当前黑板。'
            '${request.emptyDirective != null ? '\n${request.emptyDirective}' : ''}'
        : '用户的话：${request.userText}')
    ..writeln(img != null
        ? (request.zoom
            ? '附图是你上一轮指出的区域的**局部放大**，请重新读并修订。'
            : '当前黑板截图见附图（已有内容请避开）。')
        : '本次没有截图。')
    ..writeln(request.structure ?? '板面结构：未提供');
  if (request.stepFeedback != null && request.stepFeedback!.trim().isNotEmpty) {
    userText.writeln('上一轮结果（供参考）：');
    userText.writeln(request.stepFeedback!.trim());
    userText.writeln(
        '如果还有下一步，请给出下一步的语义动作 JSON；全部完成时输出 {"goal":"done","actions":[]}。');
  }
  if (request.history.isNotEmpty) {
    userText.writeln('最近几轮操作（供参考：用户说「再改一下 / 大一点」时指的就是这些）：');
    for (var i = 0; i < request.history.length; i++) {
      userText.writeln('${i + 1}. ${request.history[i].promptLine}');
    }
  }
  if (request.projectSummary != null &&
      request.projectSummary!.trim().isNotEmpty) {
    userText.writeln(request.projectSummary!.trim());
  }
  if (request.board != null) {
    userText.writeln('板面快照：rev ${request.board!.revision}，'
        '${request.board!.regions.length} 个区域（id 见上方摘要）');
    if (request.board!.annotationSummary.isNotEmpty) {
      userText.writeln('区域标注：${request.board!.annotationSummary}');
    }
  }
  userText.writeln(request.repair
      ? '**你上一次的输出不是 JSON 对象。** 这次只输出一个 JSON 对象，'
          '不要任何解释、前后缀或 markdown 围栏。'
      : '请按系统指令输出语义动作 JSON。');
  final dynamic userContent = img != null
      ? <Map<String, dynamic>>[
          {'type': 'text', 'text': userText.toString()},
          {
            'type': 'image_url',
            'image_url': {'url': 'data:image/png;base64,${img.base64Png}'},
          },
        ]
      : userText.toString();
  final mode = thinking ?? request.thinkingOverride ?? config.thinking;
  final maxTokens = request.maxTokensOverride ?? config.maxOutputTokens;
  final body = <String, dynamic>{
    'model': config.model,
    'messages': <Map<String, dynamic>>[
      {
        'role': 'system',
        'content': intentSystemPrompt(
          userText: request.userText,
          categories: request.includeCatalog ? request.categories : const [],
          includeUserText: false,
          img: img,
          bounds: request.bounds,
          zoom: request.zoom,
          enhance: request.enhance,
          emptyDirective: request.emptyDirective,
          hasOwnInk: request.board?.regions.any((r) => r.hasAi) ?? false,
          palette: request.palette,
          compact: request.compact,
        ),
      },
      {'role': 'user', 'content': userContent},
    ],
  };
  // 输出预算字段名按方言：max_tokens（经典）→ max_completion_tokens（新推理模型）
  // → 不带（用端点默认）。
  if (maxTokens != null) {
    if (dialect.maxTokens == MaxTokensField.maxTokens) {
      body['max_tokens'] = maxTokens;
    } else if (dialect.maxTokens == MaxTokensField.maxCompletionTokens) {
      body['max_completion_tokens'] = maxTokens;
    }
  }
  if (dialect.temperature) {
    body['temperature'] = request.repair ? 0.0 : 0.2;
  }
  final json = jsonMode ? dialect.json : JsonResponseMode.none;
  if (json == JsonResponseMode.schema) {
    body['response_format'] = <String, dynamic>{
      'type': 'json_schema',
      'json_schema': <String, dynamic>{
        'name': 'intent_plan_v2',
        'strict': false,
        'schema': intentPlanJsonSchema,
      },
    };
  } else if (json == JsonResponseMode.object) {
    body['response_format'] = <String, String>{'type': 'json_object'};
  }
  if (dialect.thinkingFields) {
    body.addAll(thinkingRequestFields(mode));
  }
  return body;
}
