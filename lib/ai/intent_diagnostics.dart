import 'package:flutter/foundation.dart';

import 'ai_config.dart';
import 'ai_dialect.dart';

/// 意图链路的诊断日志。
///
/// 只记录定位截断/方言问题所需的元数据：端点、模型、方言、是否真的发了
/// 预算字段、finish_reason、usage、正文/推理长度。**不记录 prompt 正文、
/// 响应正文、API Key**，避免日志泄漏用户内容或凭据。
class IntentDiagnostics {
  static String safeEndpoint(String endpoint) {
    final raw = endpoint.trim();
    if (raw.isEmpty) return '<empty>';
    try {
      final uri = Uri.parse(raw);
      if (uri.scheme.isEmpty || uri.host.isEmpty) return raw;
      return uri
          .replace(query: '', fragment: '', userInfo: '')
          .toString()
          .replaceFirst(RegExp(r'[?#]+$'), '');
    } catch (_) {
      return raw;
    }
  }

  static void request({
    required String endpoint,
    required String model,
    required AiDialect dialect,
    required ThinkingMode thinking,
    required int? budget,
    required String budgetField,
    required int attempt,
    required bool compact,
    required int systemChars,
    required int userChars,
    required bool hasImage,
  }) {
    debugPrint('[intent] req #$attempt ${safeEndpoint(endpoint)} model=$model '
        'dialect=${dialect.json.name}/think:${dialect.thinkingFields}/'
        'temp:${dialect.temperature}/max:${dialect.maxTokens.name} '
        'thinking=${thinking.name} budget=${budget ?? 'none'} '
        'field=$budgetField compact=$compact '
        'chars=system:$systemChars,user:$userChars image=$hasImage');
  }

  static void response({
    required String endpoint,
    required String model,
    required int status,
    required String? finishReason,
    required int? promptTokens,
    required int? completionTokens,
    required int? totalTokens,
    required int contentChars,
    required int reasoningChars,
    required String outcome,
    int? actions,
  }) {
    debugPrint('[intent] res ${safeEndpoint(endpoint)} model=$model '
        'status=$status finish=${finishReason ?? 'none'} '
        'usage=prompt:${promptTokens ?? '?'},'
        'completion:${completionTokens ?? '?'},total:${totalTokens ?? '?'} '
        'chars=content:$contentChars,reasoning:$reasoningChars '
        'outcome=$outcome${actions == null ? '' : ' actions=$actions'}');
  }

  static void failure({
    required String endpoint,
    required String model,
    required int attempt,
    required Object error,
    String? kind,
    int? status,
    bool budgetMissing = false,
  }) {
    debugPrint('[intent] fail #$attempt ${safeEndpoint(endpoint)} model=$model '
        'status=${status ?? '-'} kind=${kind ?? '-'} '
        'budgetMissing=$budgetMissing error=$error');
  }
}
