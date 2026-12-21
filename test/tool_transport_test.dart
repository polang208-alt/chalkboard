import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/ai_dialect.dart';
import 'package:chalkboard_mvp/ai/board_skill.dart';
import 'package:chalkboard_mvp/ai/http_ai_transport.dart' show AiHttpException;
import 'package:chalkboard_mvp/ai/intent_transport.dart' show IntentCancelled;
import 'package:chalkboard_mvp/ai/tool_transport.dart';

class _FakeClient extends http.BaseClient {
  _FakeClient(this.onSend);
  final Future<http.StreamedResponse> Function(http.BaseRequest) onSend;
  final sent = <http.BaseRequest>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    sent.add(request);
    return onSend(request);
  }
}

http.StreamedResponse _json(String body, {int status = 200}) =>
    http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      status,
      headers: {'content-type': 'application/json'},
    );

Map<String, dynamic> _bodyOf(http.BaseRequest r) =>
    jsonDecode((r as http.Request).body) as Map<String, dynamic>;

void main() {
  const cfg =
      AiConfig(endpoint: 'https://example.test/v1', apiKey: 'k', model: 'm');
  const messages = [
    {'role': 'user', 'content': '画只猫'},
  ];

  setUp(() {
    AiDialectCache.resetForTest();
    ToolSupportCache.resetForTest();
  });

  test('工具定义由注册表生成', () {
    final tools = boardToolDefinitions();
    expect(tools.map((t) => t['function']['name']).toList(),
        exposedBoardSkills.map((s) => s.type).toList());
    final write = tools.first;
    expect(write['type'], 'function');
    expect(write['function']['description'], isNotEmpty);
    expect(write['function']['parameters']['required'], ['text', 'rect']);
    expect(write['function']['parameters']['additionalProperties'], isFalse);
    expect((write['function']['parameters']['properties'] as Map).keys,
        containsAll(['color', 'text', 'rect']));
  });

  test('请求体：tools / tool_choice / 预算与方言字段', () {
    final body = buildToolBody(cfg, messages, budget: 4096);
    expect(body['model'], 'm');
    expect(body['tool_choice'], 'auto');
    expect(body['max_tokens'], 4096);
    expect(body['temperature'], 0.2);
    expect((body['tools'] as List), isNotEmpty);

    final b2 = buildToolBody(cfg, messages,
        budget: 4096,
        budgetField: MaxTokensField.maxCompletionTokens,
        temperature: false,
        thinkingFields: false);
    expect(b2['max_completion_tokens'], 4096);
    expect(b2.containsKey('max_tokens'), isFalse);
    expect(b2.containsKey('temperature'), isFalse);
    expect(b2.containsKey('thinking'), isFalse);

    expect(buildToolBody(cfg, messages, budget: null).containsKey('max_tokens'),
        isFalse);
  });

  test('工具子集：只给模型指定的技能（角色收窄）', () {
    final body = buildToolBody(cfg, messages,
        skills: [boardSkillForType('draw_svg')!]);
    expect((body['tools'] as List).map((t) => t['function']['name']),
        ['draw_svg']);
  });

  test('解析：文字 + 工具调用（参数可以是字符串或对象）', () {
    final turn = parseToolTurn(http.Response(
        jsonEncode({
          'choices': [
            {
              'finish_reason': 'tool_calls',
              'message': {
                'role': 'assistant',
                'content': '我先读一下板面',
                'tool_calls': [
                  {
                    'id': 'call_1',
                    'type': 'function',
                    'function': {
                      'name': 'write',
                      'arguments': '{"text":"猫","rect":[1,2,3,4]}',
                    },
                  },
                  {
                    'id': 'call_2',
                    'type': 'function',
                    'function': {
                      'name': 'box',
                      'arguments': {'around': [1, 2, 3, 4]},
                    },
                  },
                ],
              },
            },
          ],
        }),
        200,
        headers: const {'content-type': 'application/json; charset=utf-8'}));
    expect(turn.content, '我先读一下板面');
    expect(turn.hasCalls, isTrue);
    expect(turn.calls.map((c) => c.name), ['write', 'box']);
    expect(turn.calls.first.id, 'call_1');
    expect(jsonDecode(turn.calls.last.arguments), {'around': [1, 2, 3, 4]});
    expect(turn.message['role'], 'assistant');
    expect(turn.message['tool_calls'], isA<List>());
  });

  test('解析：截断与坏响应要报错，不能当成功', () {
    expect(
      () => parseToolTurn(http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'length',
                'message': {'role': 'assistant', 'content': '{"a"'},
              },
            ],
          }),
          200)),
      throwsA(isA<AiHttpException>()),
    );
    expect(() => parseToolTurn(http.Response('{}', 200)),
        throwsA(isA<FormatException>()));
    expect(
        () => parseToolTurn(
            http.Response(jsonEncode({'choices': [{}]}), 200)),
        throwsA(isA<FormatException>()));
  });

  test('哪些失败算「不支持工具调用」', () {
    expect(looksLikeToolUnsupported(400, 'tools is not supported'), isTrue);
    expect(looksLikeToolUnsupported(422, 'unknown field tool_choice'), isTrue);
    expect(looksLikeToolUnsupported(400, 'max_tokens is too large'), isFalse);
    expect(looksLikeToolUnsupported(401, 'unauthorized'), isFalse);
    expect(looksLikeToolUnsupported(429, 'rate limit'), isFalse);
    expect(looksLikeToolUnsupported(500, 'server error'), isFalse);
  });

  test('端点拒绝 tools：抛 ToolUnsupported 并记住不支持', () async {
    final t = HttpToolTransport(cfg,
        clientFactory: () => _FakeClient((r) async => _json(
            jsonEncode({
              'error': {'message': 'tools is not supported'},
            }),
            status: 400)));
    await expectLater(t.turn(messages), throwsA(isA<ToolUnsupported>()));
    expect(ToolSupportCache.knownUnsupported(cfg.endpoint, cfg.model), isTrue);
  });

  test('预算字段被拒：去掉预算重试一次', () async {
    final bodies = <Map<String, dynamic>>[];
    final t = HttpToolTransport(
      const AiConfig(
          endpoint: 'https://example.test/v1',
          apiKey: 'k',
          model: 'm',
          maxOutputTokens: 8192),
      clientFactory: () => _FakeClient((r) async {
        bodies.add(_bodyOf(r));
        if (bodies.length == 1) {
          return _json(
              jsonEncode({
                'error': {'message': 'max_tokens is too large'},
              }),
              status: 400);
        }
        return _json(jsonEncode({
          'choices': [
            {
              'message': {'role': 'assistant', 'content': 'ok'},
            },
          ],
        }));
      }),
    );
    final turn = await t.turn(messages);
    expect(turn.content, 'ok');
    expect(bodies.first['max_tokens'], 8192);
    expect(bodies.last.containsKey('max_tokens'), isFalse);
    expect(ToolSupportCache.knownUnsupported(cfg.endpoint, cfg.model), isFalse);
  });

  test('鉴权 / 限流等真实失败不当作「不支持」', () async {
    final t = HttpToolTransport(cfg,
        clientFactory: () =>
            _FakeClient((r) async => _json('{"error":"unauthorized"}', status: 401)));
    await expectLater(t.turn(messages), throwsA(isA<AiHttpException>()));
    expect(ToolSupportCache.knownUnsupported(cfg.endpoint, cfg.model), isFalse);
  });

  test('取消是黏性的：cancel 之后不再发请求', () async {
    var calls = 0;
    final t = HttpToolTransport(cfg, clientFactory: () => _FakeClient((r) async {
          calls++;
          return _json('{}');
        }));
    t.cancel();
    await expectLater(t.turn(messages), throwsA(isA<IntentCancelled>()));
    expect(calls, 0);
  });
}
