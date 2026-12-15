import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import 'ai_config.dart';
import 'board_capture.dart';
import 'board_observation.dart' show BoardSnapshot;
import 'chalk_palette.dart';
import 'http_ai_transport.dart'
    show AiHttpException, AssistantText, extractAssistantText, normalizeChatUrl;
import 'intent_history.dart';
import 'intent_plan.dart';

/// 意图请求：用户一句话 + 板面截图（AI 的眼睛）+ 可用类别清单。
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
  });

  IntentRequest copyWith({bool? repair, ThinkingMode? thinkingOverride}) =>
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
      // 端点能力不一：依次退让（每次只在 400/415/422/501 时继续）：
      // 1) json + 思考字段  2) 去掉 response_format  3) 再去掉思考字段
      final mode = request.thinkingOverride ?? config.thinking;
      final variants = <(bool json, ThinkingMode thinking)>[
        (true, mode),
        (false, mode),
        (false, ThinkingMode.auto),
      ];
      (bool, ThinkingMode)? last;
      try {
        try {
          AiHttpException? lastErr;
          for (final v in variants) {
            if (last == v) continue;
            last = v;
            if (_cancelled) throw const IntentCancelled();
            try {
              return await _attempt(client, request,
                  jsonMode: v.$1, thinking: v.$2);
            } on AiHttpException catch (e) {
              final bad = e.status == 400 ||
                  e.status == 415 ||
                  e.status == 422 ||
                  e.status == 501;
              if (!bad) rethrow;
              lastErr = e;
            }
          }
          throw lastErr ?? const AiHttpException(-1, '端点拒绝了所有请求变体');
        } on AiHttpException {
          rethrow;
        }
      } on TimeoutException {
        if (_cancelled) throw const IntentCancelled();
        throw const AiHttpException(-1, '请求超时（模型或网络无响应）');
      } on http.ClientException catch (e) {
        if (_cancelled) throw const IntentCancelled();
        throw AiHttpException(-1, '网络错误：$e（web 端最常见原因：端点不支持浏览器 CORS 直连）');
      }
    } finally {
      client.close();
      if (identical(_client, client)) _client = null;
    }
  }

  Future<IntentPlan> _attempt(
    http.Client client,
    IntentRequest request, {
    required bool jsonMode,
    required ThinkingMode thinking,
  }) async {
    final res = await client
        .post(
          Uri.parse(normalizeChatUrl(config.endpoint)),
          headers: _headers,
          body: jsonEncode(buildIntentBody(config, request,
              jsonMode: jsonMode, thinking: thinking)),
        )
        .timeout(timeout);
    if (_cancelled) throw const IntentCancelled();
    if (res.statusCode != 200) {
      throw AiHttpException(res.statusCode,
          res.body.length > 300 ? res.body.substring(0, 300) : res.body);
    }
    final AssistantText text;
    try {
      text = extractAssistantText(res);
    } on FormatException catch (e) {
      // HTTP 200 但响应体不是 chat/completions JSON（代理返回 HTML、端点错路径等）：
      // 这是传输/端点问题，不是模型输出格式问题——必须归为 AiHttpException
      // 走「AI 不可用」分支（允许本地兜底），不能误报成「模型格式错」。
      throw AiHttpException(
          res.statusCode, '响应不是有效的 chat/completions JSON：${e.message}');
    }
    if (text.reasoningOnly) {
      throw IntentOutputError(IntentOutputKind.reasoningOnly);
    }
    return parseIntentPlan(text.content, request.image,
        palette: request.palette);
  }

  Map<String, String> get _headers {
    final h = <String, String>{'Content-Type': 'application/json'};
    if (config.apiKey.isNotEmpty) {
      h['Authorization'] = 'Bearer ${config.apiKey}';
    }
    return h;
  }
}

/// 组装意图请求体（纯函数，便于单测）。
///
/// [jsonMode] = true 时带 `response_format: json_object`——没有它模型很容易
/// 回散文而不是 JSON。端点不支持时由调用方去掉后重试一次。
Map<String, dynamic> buildIntentBody(
  AiConfig config,
  IntentRequest request, {
  bool jsonMode = true,
  ThinkingMode? thinking,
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
  if (request.stepFeedback != null &&
      request.stepFeedback!.trim().isNotEmpty) {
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
  return <String, dynamic>{
    'model': config.model,
    // 推理型模型会把 token 全吃在推理上：留足预算，否则正文为空。
    'max_tokens': mode == ThinkingMode.on ? 4096 : 3072,
    'temperature': request.repair ? 0.0 : 0.2,
    if (jsonMode) 'response_format': <String, String>{'type': 'json_object'},
    ...thinkingRequestFields(mode),
    'messages': <Map<String, dynamic>>[
      {
        'role': 'system',
        'content': intentSystemPrompt(
          userText: request.userText,
          categories: request.categories,
          img: img,
          bounds: request.bounds,
          zoom: request.zoom,
          enhance: request.enhance,
          emptyDirective: request.emptyDirective,
          hasOwnInk: request.board?.regions.any((r) => r.hasAi) ?? false,
          palette: request.palette,
        ),
      },
      {'role': 'user', 'content': userContent},
    ],
  };
}
