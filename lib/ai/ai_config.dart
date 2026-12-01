import 'dart:convert';

import 'ai_storage.dart';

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

  const AiConfig({
    required this.endpoint,
    required this.apiKey,
    required this.model,
  });

  bool get isUsable => endpoint.trim().isNotEmpty && model.trim().isNotEmpty;

  Map<String, dynamic> toJson() =>
      {'endpoint': endpoint, 'apiKey': apiKey, 'model': model};

  factory AiConfig.fromJson(Map<String, dynamic> j) => AiConfig(
        endpoint: (j['endpoint'] ?? '') as String,
        apiKey: (j['apiKey'] ?? '') as String,
        model: (j['model'] ?? '') as String,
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
