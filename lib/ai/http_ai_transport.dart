import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import 'ai_config.dart';

/// AI HTTP 异常（状态码 + 响应体摘录）。
class AiHttpException implements Exception {
  final int status;
  final String body;
  const AiHttpException(this.status, this.body);

  @override
  String toString() => body.isEmpty ? 'HTTP $status' : 'HTTP $status: $body';
}

/// 真实 AI 通道：OpenAI 兼容 chat/completions
/// （OpenRouter / SiliconFlow / DeepSeek / Ollama / vLLM …通用）。
///
/// 意图链路（说一句话 / 智能完善）走 `intent_transport.dart`；这里只保留
/// 设置页的「测试连接」与两条链路共用的解析工具函数。
///
/// web 端浏览器直连要求端点支持 CORS（实测：OpenRouter ✓ SiliconFlow ✓
/// DeepSeek ✓ Moonshot ✓；OpenAI 官方端点非官方支持姿势）。iOS 无此限制。
class HttpAiTransport {
  final AiConfig config;
  HttpAiTransport(this.config);

  /// 设置页"测试连接"：最小请求验证端点/密钥/模型。
  Future<String> ping() async {
    final res = await _post(
      normalizeChatUrl(config.endpoint),
      <String, dynamic>{
        'model': config.model,
        'max_tokens': 16,
        'messages': [
          {'role': 'user', 'content': '连通性测试：只回复两个字符 OK'},
        ],
      },
      timeout: const Duration(seconds: 30),
    );
    return extractContent(res);
  }

  Future<http.Response> _post(String url, Map<String, dynamic> body,
      {required Duration timeout}) async {
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (config.apiKey.isNotEmpty) {
      headers['Authorization'] = 'Bearer ${config.apiKey}';
    }
    try {
      final res = await http
          .post(Uri.parse(url), headers: headers, body: jsonEncode(body))
          .timeout(timeout);
      if (res.statusCode != 200) {
        throw AiHttpException(res.statusCode,
            res.body.length > 300 ? res.body.substring(0, 300) : res.body);
      }
      return res;
    } on AiHttpException {
      rethrow;
    } on TimeoutException {
      throw const AiHttpException(-1, '请求超时（模型或网络无响应）');
    } on http.ClientException catch (e) {
      throw AiHttpException(-1, '网络错误：$e（web 端最常见原因：端点不支持浏览器 CORS 直连）');
    }
  }
}

// ---------------------------------------------------------------------------
// 以下纯函数（无副作用）——单测覆盖；生产路径与测试路径共用。
// ---------------------------------------------------------------------------

/// 端点归一化：基地址 → 完整 chat/completions URL。
String normalizeChatUrl(String endpoint) {
  var e = endpoint.trim();
  while (e.endsWith('/')) {
    e = e.substring(0, e.length - 1);
  }
  if (e.endsWith('/chat/completions')) return e;
  return '$e/chat/completions';
}

/// assistant 文本的细分结果，用于区分「模型只给了推理、没给正文」。
class AssistantText {
  /// 正文（可能为空）。
  final String content;

  /// 推理字段（reasoning / reasoning_content）。
  final String reasoning;

  /// choices[0].finish_reason（'length' = 输出预算用尽，正文被截断）。
  final String? finishReason;

  /// usage.completion_tokens（若端点返回）；用于 finish_reason 缺失时兜底判断截断。
  final int? completionTokens;

  /// usage.prompt_tokens / usage.total_tokens（诊断日志用，可能为 null）。
  final int? promptTokens;
  final int? totalTokens;

  const AssistantText(this.content, this.reasoning,
      {this.finishReason,
      this.completionTokens,
      this.promptTokens,
      this.totalTokens});

  /// content 为空、只有推理内容——JSON 契约必然不满足，需要明确报出来。
  bool get reasoningOnly =>
      content.trim().isEmpty && reasoning.trim().isNotEmpty;

  /// 输出被长度上限截断：推理与正文共用 max_tokens 的模型（DeepSeek V4.1 /
  /// Gemini 3.8 Flash）预算被思考用尽时正文为空或 JSON 不完整。
  bool get truncated => finishReason == 'length';
}

/// 从 chat/completions 响应提取 assistant 正文与推理文本。
AssistantText extractAssistantText(http.Response res) {
  final Map<String, dynamic> data;
  try {
    data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  } catch (_) {
    throw const FormatException('响应不是 JSON');
  }
  final choices = data['choices'];
  if (choices is! List || choices.isEmpty) {
    final err = data['error'];
    throw FormatException('响应无 choices${err != null ? '（$err）' : ''}');
  }
  final first = choices.first;
  if (first is! Map) {
    throw const FormatException('响应 choices[0] 不是 JSON 对象');
  }
  final finishReason = first['finish_reason']?.toString();
  final completionTokens =
      _tokenOf(data, const ['completion_tokens', 'output_tokens']);
  final promptTokens = _tokenOf(data, const ['prompt_tokens', 'input_tokens']);
  final totalTokens = _tokenOf(data, const ['total_tokens']);
  final msg = first['message'];
  if (msg is! Map) {
    return AssistantText('', '',
        finishReason: finishReason,
        completionTokens: completionTokens,
        promptTokens: promptTokens,
        totalTokens: totalTokens);
  }
  final content = msg['content'];
  if (content is List) {
    return AssistantText(
      [
        for (final p in content)
          if (p is Map && p['text'] != null) p['text'].toString()
      ].join(),
      _reasoningOf(msg),
      finishReason: finishReason,
      completionTokens: completionTokens,
      promptTokens: promptTokens,
      totalTokens: totalTokens,
    );
  }
  if (content != null && content.toString().trim().isNotEmpty) {
    return AssistantText(content.toString(), _reasoningOf(msg),
        finishReason: finishReason,
        completionTokens: completionTokens,
        promptTokens: promptTokens,
        totalTokens: totalTokens);
  }
  return AssistantText('', _reasoningOf(msg),
      finishReason: finishReason,
      completionTokens: completionTokens,
      promptTokens: promptTokens,
      totalTokens: totalTokens);
}

int? _tokenOf(Map data, List<String> keys) {
  final usage = data['usage'];
  if (usage is Map) {
    for (final k in keys) {
      final v = usage[k];
      if (v is num) return v.toInt();
    }
  }
  return null;
}

String _reasoningOf(Map msg) {
  for (final k in ['reasoning', 'reasoning_content']) {
    final v = msg[k];
    if (v != null && v.toString().trim().isNotEmpty) return v.toString();
  }
  return '';
}

/// 从 chat/completions 响应提取 assistant 文本。
/// 兼容：content 为分段数组（部分端点）、content 为空时退到 reasoning 文本。
String extractContent(http.Response res) {
  final t = extractAssistantText(res);
  if (t.content.trim().isNotEmpty) return t.content;
  return t.reasoning; // 兼容旧通道：没有正文时用推理文本
}

/// rect 解析容错：[x,y,w,h] 数组 / {"x","y","w","h"} / {"x","y","width","height"}。
/// 公开以便意图计划（intent_plan.dart）复用同一套容错解析。
ui.Rect? parseRectField(Map e, String key) {
  final v = e[key];
  if (v is List && v.length >= 4) {
    var ok = true;
    final n = <double>[];
    for (var i = 0; i < 4; i++) {
      if (v[i] is num) {
        n.add((v[i] as num).toDouble());
      } else {
        ok = false;
        break;
      }
    }
    if (ok && n[2] > 0 && n[3] > 0) {
      return ui.Rect.fromLTWH(n[0], n[1], n[2], n[3]);
    }
  }
  if (v is Map) {
    final x = _num(v, ['x', 'left']);
    final y = _num(v, ['y', 'top']);
    final w = _num(v, ['w', 'width']);
    final h = _num(v, ['h', 'height']);
    if (x != null && y != null && w != null && h != null && w > 0 && h > 0) {
      return ui.Rect.fromLTWH(x, y, w, h);
    }
  }
  return null;
}

/// 点解析容错：[x,y] / {"x","y"} / {"cx","cy"}。
/// 公开以便意图计划复用。
ui.Offset? parsePointField(Map e, String key) {
  final v = e[key];
  if (v is List && v.length >= 2 && v[0] is num && v[1] is num) {
    return ui.Offset((v[0] as num).toDouble(), (v[1] as num).toDouble());
  }
  if (v is Map) {
    final x = _num(v, ['x', 'cx']);
    final y = _num(v, ['y', 'cy']);
    if (x != null && y != null) return ui.Offset(x, y);
  }
  return null;
}

double? _num(Map m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v is num) return v.toDouble();
  }
  return null;
}

ui.Rect? clampRectTo(ui.Rect? r, ui.Rect bounds) {
  if (r == null) return null;
  final left = r.left.clamp(bounds.left - 8, bounds.right).toDouble();
  final top = r.top.clamp(bounds.top - 8, bounds.bottom).toDouble();
  final right = r.right.clamp(left + 1, bounds.right + 8).toDouble();
  final bottom = r.bottom.clamp(top + 1, bounds.bottom + 8).toDouble();
  if (right - left < 2 || bottom - top < 2) return null;
  return ui.Rect.fromLTRB(left, top, right, bottom);
}

ui.Offset? clampPointTo(ui.Offset? p, ui.Rect bounds) {
  if (p == null) return null;
  return ui.Offset(
    p.dx.clamp(bounds.left - 40, bounds.right + 40).toDouble(),
    p.dy.clamp(bounds.top - 40, bounds.bottom + 40).toDouble(),
  );
}

/// 从模型文本中提取 JSON 对象（剥 markdown 围栏/散文，字符串感知配对）。
String extractJsonBlock(String raw) {
  var s = raw.trim();
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```');
  final m = fence.firstMatch(s);
  if (m != null) s = m.group(1)!.trim();
  final start = s.indexOf('{');
  if (start < 0) {
    throw FormatException('输出中没有 JSON 对象：${_excerpt(s)}');
  }
  var depth = 0;
  var inStr = false;
  for (var i = start; i < s.length; i++) {
    final ch = s[i];
    if (inStr) {
      if (ch == r'\') {
        i++;
        continue;
      }
      if (ch == '"') inStr = false;
      continue;
    }
    if (ch == '"') {
      inStr = true;
    } else if (ch == '{') {
      depth++;
    } else if (ch == '}') {
      depth--;
      if (depth == 0) return s.substring(start, i + 1);
    }
  }
  throw FormatException('JSON 未闭合：${_excerpt(s)}');
}

String _excerpt(String s) {
  final t = s.trim();
  if (t.isEmpty) return '(模型返回了空内容)';
  return t.length > 200 ? '${t.substring(0, 200)}…' : t;
}
