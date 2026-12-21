import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'ai_config.dart';
import 'board_capture.dart';
import 'http_ai_transport.dart'
    show extractAssistantText, extractJsonBlock, normalizeChatUrl;
import 'intent_transport.dart' show IntentCancelled;

/// 结果校验是否启用（默认开；`--dart-define=TOOL_VERIFY=false` 关掉）。
const bool kVerifyEnabled =
    bool.fromEnvironment('TOOL_VERIFY', defaultValue: true);

/// 校验结论。
class VerifyResult {
  const VerifyResult.pass()
      : ok = true,
        issues = '',
        skipped = false;

  const VerifyResult.fail(this.issues)
      : ok = false,
        skipped = false;

  /// 没法校验（端点失败 / 看不清 / 格式不对）：不拦用户。
  const VerifyResult.skipped()
      : ok = true,
        issues = '',
        skipped = true;

  final bool ok;

  /// 不达标时的一句话说明。
  final String issues;

  final bool skipped;
}

/// 结果校验者：执行后看一张新截图，核对结果是否达到用户的要求。
abstract class BoardVerifier {
  Future<VerifyResult> verify({
    required String request,
    required String done,
    required CapturedBoard image,
  });

  void cancel();
}

String verifierSystemPrompt() =>
    '你是黑板结果的校验者。用户提出了一个要求，AI 刚刚在黑板上执行了一些操作。'
    '附图是执行后的黑板截图。请判断结果是否达到了用户的要求：内容是否出现、'
    '位置和大小是否合理、有没有压住已有内容、有没有明显画错或写错。'
    '只看结果，不要提出新的需求。'
    '只输出一个 JSON 对象：达标输出 {"ok":true}；'
    '不达标输出 {"ok":false,"issues":"一句话说明哪里不达标"}。不要输出其它文字。';

/// 组装校验请求体（纯函数，可单测）。
Map<String, dynamic> buildVerifyBody(
  AiConfig config, {
  required String request,
  required String done,
  required CapturedBoard image,
}) =>
    {
      'model': config.model,
      'messages': [
        {'role': 'system', 'content': verifierSystemPrompt()},
        {
          'role': 'user',
          'content': [
            {
              'type': 'text',
              'text': '用户的要求：$request\n'
                  'AI 执行的操作：${done.isEmpty ? '（无）' : done}',
            },
            {
              'type': 'image_url',
              'image_url': {'url': 'data:image/png;base64,${image.base64Png}'},
            },
          ],
        },
      ],
    };

/// 解析校验回复（纯函数）：不是合法 JSON / 没有 ok 字段 → 跳过。
VerifyResult parseVerifyContent(String content) {
  try {
    final data = jsonDecode(extractJsonBlock(content));
    if (data is! Map) return const VerifyResult.skipped();
    final ok = data['ok'];
    if (ok == true) return const VerifyResult.pass();
    if (ok == false) {
      final issues = (data['issues'] ?? '').toString().trim();
      return VerifyResult.fail(issues.isEmpty ? '结果与要求不符' : issues);
    }
    return const VerifyResult.skipped();
  } catch (_) {
    return const VerifyResult.skipped();
  }
}

/// 真实校验者：OpenAI 兼容 chat/completions（带截图，不带工具）。
///
/// 任何失败（HTTP、格式、看不清）都返回「跳过」——校验只用来锦上添花，
/// 绝不因此拦住已经画好的结果。
class HttpBoardVerifier implements BoardVerifier {
  HttpBoardVerifier(
    this.config, {
    this.timeout = const Duration(seconds: 30),
    http.Client Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? http.Client.new;

  final AiConfig config;
  final Duration timeout;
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
  Future<VerifyResult> verify({
    required String request,
    required String done,
    required CapturedBoard image,
  }) async {
    if (_cancelled) throw const IntentCancelled();
    final client = _client = _clientFactory();
    try {
      final headers = <String, String>{'Content-Type': 'application/json'};
      if (config.apiKey.isNotEmpty) {
        headers['Authorization'] = 'Bearer ${config.apiKey}';
      }
      final res = await client
          .post(
            Uri.parse(normalizeChatUrl(config.endpoint)),
            headers: headers,
            body: jsonEncode(buildVerifyBody(config,
                request: request, done: done, image: image)),
          )
          .timeout(timeout);
      if (_cancelled) throw const IntentCancelled();
      if (res.statusCode != 200) return const VerifyResult.skipped();
      return parseVerifyContent(extractAssistantText(res).content);
    } on IntentCancelled {
      rethrow;
    } catch (_) {
      return const VerifyResult.skipped();
    } finally {
      client.close();
      if (identical(_client, client)) _client = null;
    }
  }
}
