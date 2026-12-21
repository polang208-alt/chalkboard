import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'ai_config.dart';
import 'ai_dialect.dart';
import 'ai_storage.dart' as kv;
import 'board_skill.dart';
import 'http_ai_transport.dart' show AiHttpException, normalizeChatUrl;
import 'intent_transport.dart' show IntentCancelled;

/// 模型发起的一次工具调用。
class ToolCall {
  const ToolCall({
    required this.id,
    required this.name,
    required this.arguments,
  });

  final String id;

  /// 工具名（技能注册表里的 type）。
  final String name;

  /// 参数（JSON 字符串）。
  final String arguments;
}

/// 一轮模型回复：文字 + 工具调用。
class ToolTurn {
  const ToolTurn({
    required this.content,
    required this.calls,
    required this.message,
    this.finishReason,
  });

  final String content;
  final List<ToolCall> calls;

  /// assistant 消息原文：回传时原样带上（保留 tool_calls 等字段）。
  final Map<String, dynamic> message;

  final String? finishReason;

  bool get hasCalls => calls.isNotEmpty;
}

/// 端点不支持工具调用（`tools` 字段被拒）。调用方改走 JSON 计划（兼容模式）。
class ToolUnsupported implements Exception {
  const ToolUnsupported(this.reason);
  final String reason;
}

/// 工具调用通道是否启用（默认开；`--dart-define=TOOL_AGENT=false` 可关掉回到 JSON 计划）。
const bool kToolAgentEnabled =
    bool.fromEnvironment('TOOL_AGENT', defaultValue: true);

/// 工具调用通道：一轮对话 = 发消息 → 拿回文字与工具调用。
abstract class ToolTransport {
  Future<ToolTurn> turn(List<Map<String, dynamic>> messages);
  void cancel();
}

/// 工具定义（OpenAI function calling 格式），由技能注册表生成。
/// [skills] 缺省 = 全部对模型开放的技能；画图 / 图解这类只发文字的运行只传板书技能。
List<Map<String, dynamic>> boardToolDefinitions({Iterable<BoardSkill>? skills}) =>
    [
      for (final s in skills ?? exposedBoardSkills)
        {
          'type': 'function',
          'function': {
            'name': s.type,
            'description': s.description,
            'parameters': {
              'type': 'object',
              'properties': <String, dynamic>{
                'color': {'type': 'string'},
                ...s.properties,
              },
              'required': s.required,
              'additionalProperties': false,
            },
          },
        },
    ];

/// 解析 chat/completions 响应里的 assistant 消息与 tool_calls（纯函数，可单测）。
ToolTurn parseToolTurn(http.Response res) {
  final Map<String, dynamic> data;
  try {
    data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  } catch (_) {
    throw const FormatException('响应不是 JSON');
  }
  final choices = data['choices'];
  if (choices is! List || choices.isEmpty || choices.first is! Map) {
    throw const FormatException('响应无 choices');
  }
  final first = choices.first as Map;
  final finish = first['finish_reason']?.toString();
  if (finish == 'length') {
    throw const AiHttpException(-1, '模型输出被截断（finish_reason=length）');
  }
  final msg = first['message'];
  if (msg is! Map) throw const FormatException('响应没有 message');
  final rawContent = msg['content'];
  final content = rawContent == null
      ? ''
      : (rawContent is String ? rawContent : rawContent.toString());
  final calls = <ToolCall>[];
  final raw = msg['tool_calls'];
  if (raw is List) {
    for (final c in raw) {
      if (c is! Map) continue;
      final fn = c['function'];
      if (fn is! Map) continue;
      final args = fn['arguments'];
      calls.add(ToolCall(
        id: c['id']?.toString() ?? 'call_${calls.length}',
        name: fn['name']?.toString() ?? '',
        arguments: args is String ? args : jsonEncode(args ?? const {}),
      ));
    }
  }
  final message = Map<String, dynamic>.from(msg);
  message['role'] = 'assistant';
  if (message['content'] == null) message['content'] = content;
  return ToolTurn(
    content: content,
    calls: calls,
    message: message,
    finishReason: finish,
  );
}

/// 组装带工具的请求体（纯函数，可单测）。
Map<String, dynamic> buildToolBody(
  AiConfig config,
  List<Map<String, dynamic>> messages, {
  int? budget,
  bool temperature = true,
  bool thinkingFields = true,
  MaxTokensField budgetField = MaxTokensField.maxTokens,
  Iterable<BoardSkill>? skills,
}) {
  final body = <String, dynamic>{
    'model': config.model,
    'messages': messages,
    'tools': boardToolDefinitions(skills: skills),
    'tool_choice': 'auto',
  };
  if (temperature) body['temperature'] = 0.2;
  if (budget != null) {
    if (budgetField == MaxTokensField.maxTokens) {
      body['max_tokens'] = budget;
    } else if (budgetField == MaxTokensField.maxCompletionTokens) {
      body['max_completion_tokens'] = budget;
    }
  }
  if (thinkingFields) body.addAll(thinkingRequestFields(config.thinking));
  return body;
}

/// 400 响应是否在说「输出预算字段不被接受」。
bool _looksLikeBudgetError(AiHttpException e) {
  final body = e.body.toLowerCase();
  return body.contains('max_tokens') ||
      body.contains('max_completion_tokens') ||
      body.contains('max_output_tokens');
}

/// 端点是否因为不支持工具调用而拒绝（而不是鉴权、限流等真实失败）。
bool looksLikeToolUnsupported(int status, String body) {
  if (!const {400, 404, 405, 415, 422, 501}.contains(status)) return false;
  if (_looksLikeBudgetError(AiHttpException(status, body))) return false;
  return true;
}

/// 真实工具调用通道：OpenAI 兼容 chat/completions + `tools`。
class HttpToolTransport implements ToolTransport {
  HttpToolTransport(
    this.config, {
    this.timeout = const Duration(seconds: 45),
    this.skills,
    http.Client Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? http.Client.new;

  final AiConfig config;
  final Duration timeout;

  /// 这一轮只给模型哪些工具（角色收窄）；null = 全部对模型开放的工具。
  final Iterable<BoardSkill>? skills;
  final http.Client Function() _clientFactory;
  http.Client? _client;
  bool _cancelled = false;

  @override
  void cancel() {
    _cancelled = true;
    _client?.close();
    _client = null;
  }

  @override
  Future<ToolTurn> turn(List<Map<String, dynamic>> messages) async {
    // 取消是黏性的：一旦 cancel()，之后不再发任何请求。
    if (_cancelled) throw const IntentCancelled();
    final client = _client = _clientFactory();
    try {
      http.Response res;
      try {
        res = await _post(client, messages, budget: config.maxOutputTokens);
      } on AiHttpException catch (e) {
        if (config.maxOutputTokens != null && _looksLikeBudgetError(e)) {
          // 预算字段不被接受：去掉预算再试一次（只用端点默认）。
          res = await _post(client, messages, budget: null);
        } else if (looksLikeToolUnsupported(e.status, e.body)) {
          ToolSupportCache.markUnsupported(config.endpoint, config.model);
          throw ToolUnsupported(e.body);
        } else {
          rethrow;
        }
      }
      ToolSupportCache.markSupported(config.endpoint, config.model);
      return parseToolTurn(res);
    } on TimeoutException {
      if (_cancelled) throw const IntentCancelled();
      throw const AiHttpException(-1, '请求超时（模型或网络无响应）');
    } on http.ClientException catch (e) {
      if (_cancelled) throw const IntentCancelled();
      throw AiHttpException(
          -1, '网络错误：$e（web 端最常见原因：端点不支持浏览器 CORS 直连）');
    } finally {
      client.close();
      if (identical(_client, client)) _client = null;
    }
  }

  Future<http.Response> _post(
    http.Client client,
    List<Map<String, dynamic>> messages, {
    required int? budget,
  }) async {
    final dialect = AiDialectCache.get(config.endpoint, config.model);
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (config.apiKey.isNotEmpty) {
      headers['Authorization'] = 'Bearer ${config.apiKey}';
    }
    final res = await client
        .post(
          Uri.parse(normalizeChatUrl(config.endpoint)),
          headers: headers,
          body: jsonEncode(buildToolBody(
            config,
            messages,
            budget: budget,
            temperature: dialect?.temperature ?? true,
            thinkingFields: dialect?.thinkingFields ?? true,
            budgetField: dialect?.maxTokens ?? MaxTokensField.maxTokens,
            skills: skills,
          )),
        )
        .timeout(timeout);
    if (_cancelled) throw const IntentCancelled();
    if (res.statusCode != 200) {
      throw AiHttpException(
          res.statusCode, res.body.length > 300 ? res.body.substring(0, 300) : res.body);
    }
    return res;
  }
}

/// 端点是否支持工具调用：学到的结论按 endpoint|model 记住（kv + 内存）。
///
/// 不支持的端点第一次会被 400 拒绝，之后直接走 JSON 计划，不再反复吃 400。
class ToolSupportCache {
  static const String kvKey = 'chalkboard.ai.tools.v1';
  static Map<String, bool>? _mem;

  static String keyOf(String endpoint, String model) =>
      '${endpoint.trim().toLowerCase()}|${model.trim()}';

  static Map<String, bool> _load() {
    final cached = _mem;
    if (cached != null) return cached;
    final out = <String, bool>{};
    try {
      final raw = kv.read(kvKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final m = jsonDecode(raw);
        if (m is Map) {
          for (final e in m.entries) {
            if (e.value is bool) out[e.key.toString()] = e.value as bool;
          }
        }
      }
    } catch (_) {
      // 缓存损坏 → 按空处理
    }
    return _mem = out;
  }

  /// true = 已知不支持工具调用。
  static bool knownUnsupported(String endpoint, String model) =>
      _load()[keyOf(endpoint, model)] == false;

  static void markSupported(String endpoint, String model) =>
      _put(endpoint, model, true);

  static void markUnsupported(String endpoint, String model) =>
      _put(endpoint, model, false);

  static void _put(String endpoint, String model, bool supported) {
    final map = _load();
    final k = keyOf(endpoint, model);
    if (map[k] == supported) return;
    map[k] = supported;
    try {
      kv.write(kvKey, jsonEncode(map));
    } catch (_) {
      // 存储不可用：仅保留内存态
    }
  }

  /// 测试用：清空内存与持久化缓存。
  static void resetForTest() {
    _mem = null;
    try {
      kv.write(kvKey, '');
    } catch (_) {}
  }
}
