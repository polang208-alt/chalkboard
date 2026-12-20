import 'dart:convert';

import 'ai_storage.dart';

/// 思考（reasoning）开关。
///
/// 推理型模型（nemotron / o-series / Qwen3-thinking / GLM 等）常把 token 全花在
/// 推理上，`content` 为空、只有 `reasoning_content`——JSON 契约必然不满足。
enum ThinkingMode {
  /// 不干预（默认）：不发任何思考相关字段。
  auto('自动'),

  /// 关闭思考：按常见约定发 `thinking.type=disabled`（DeepSeek 系）、
  /// `reasoning.enabled=false`（OpenRouter）、
  /// `chat_template_kwargs.enable_thinking=false`（vLLM/Qwen 系）。
  off('关闭'),

  /// 显式开启：`reasoning.enabled=true`。
  on('开启');

  final String label;
  const ThinkingMode(this.label);

  static ThinkingMode parse(String? raw) => switch ((raw ?? '').toLowerCase()) {
        'off' || 'false' || 'disabled' => ThinkingMode.off,
        'on' || 'true' || 'enabled' => ThinkingMode.on,
        _ => ThinkingMode.auto,
      };
}

/// 思考开关对应的请求字段（两条通道共用）。
///
/// 不同端点约定不同：
/// - DeepSeek（官方 / 方舟 / 腾讯云等）与部分国产模型：`thinking.type = enabled|disabled`
/// - OpenRouter：`reasoning.enabled`
/// - vLLM/Qwen 系：`chat_template_kwargs.enable_thinking`
/// 三个都带，端点忽略未知字段即可；若端点直接 400，由调用方去掉后重试。
Map<String, dynamic> thinkingRequestFields(ThinkingMode mode) => switch (mode) {
      ThinkingMode.auto => const {},
      ThinkingMode.off => const {
          'thinking': {'type': 'disabled'},
          'reasoning': {'enabled': false},
          'chat_template_kwargs': {'enable_thinking': false},
        },
      ThinkingMode.on => const {
          'thinking': {'type': 'enabled'},
          'reasoning': {'enabled': true},
        },
    };

/// 真实 AI 配置（OpenAI 兼容 chat/completions 端点）。
///
/// - endpoint：基地址或完整 URL。示例：
///   https://openrouter.ai/api/v1（支持浏览器 CORS 直连）
///   https://api.siliconflow.cn/v1
///   http://localhost:11434/v1（Ollama，仅本机 flutter run 可达）
/// - model：需为多模态模型（请求会附黑板截图），如
///   google/gemini-2.5-flash / anthropic/claude-sonnet-4.5 / Qwen2.5-VL 系列
/// - apiKey：本地模型可留空
///
/// 持久化在本设备（web = localStorage），key 不上传任何服务器。
class AiConfig {
  final String endpoint;
  final String apiKey;
  final String model;

  /// 思考开关：默认不干预。关掉后端点若忽略该字段，仍可能在正文外给推理。
  final ThinkingMode thinking;

  /// 单次输出上限（token）。null = 自动：不发送上限，使用端点默认值。
  /// 这是远端生成上限，不是本地截断；短输出不会因上限高而多收费（以端点计费为准）。
  final int? maxOutputTokens;

  const AiConfig({
    required this.endpoint,
    required this.apiKey,
    required this.model,
    this.thinking = ThinkingMode.auto,
    this.maxOutputTokens,
  });

  AiConfig copyWith({ThinkingMode? thinking, int? maxOutputTokens}) => AiConfig(
        endpoint: endpoint,
        apiKey: apiKey,
        model: model,
        thinking: thinking ?? this.thinking,
        maxOutputTokens: maxOutputTokens ?? this.maxOutputTokens,
      );

  bool get isUsable => endpoint.trim().isNotEmpty && model.trim().isNotEmpty;

  Map<String, dynamic> toJson() => {
        'endpoint': endpoint,
        'apiKey': apiKey,
        'model': model,
        'thinking': thinking.name,
        if (maxOutputTokens != null) 'maxOutput': maxOutputTokens,
      };

  /// 字段级容错：单个字段类型不对（手改/旧版本数据）只回退该字段默认值，
  /// 不能因一个字段把其它有效字段（端点/模型/密钥）整份丢弃。
  static String _strField(Object? v) => v is String ? v : '';

  factory AiConfig.fromJson(Map<String, dynamic> j) => AiConfig(
        endpoint: _strField(j['endpoint']),
        apiKey: _strField(j['apiKey']),
        model: _strField(j['model']),
        thinking: ThinkingMode.parse(
            j['thinking'] is String ? j['thinking'] as String : null),
        maxOutputTokens: j['maxOutput'] is num && (j['maxOutput'] as num) > 0
            ? (j['maxOutput'] as num).toInt()
            : null,
      );

  static const _key = 'chalkboard_ai_config';

  static AiConfig? load() {
    try {
      final s = read(_key);
      if (s == null || s.isEmpty) return null;
      return AiConfig.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  static void save(AiConfig c) {
    try {
      write(_key, jsonEncode(c.toJson()));
    } catch (_) {
      // 存储不可用（如隐私模式）：仅本次会话生效
    }
  }
}
