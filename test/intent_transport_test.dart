import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Color, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:chalkboard_mvp/ai/ai_budget.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/ai_dialect.dart';
import 'package:chalkboard_mvp/ai/board_capture.dart';
import 'package:chalkboard_mvp/ai/board_observation.dart'
    show BoardRegion, BoardSnapshot;
import 'package:chalkboard_mvp/ai/chalk_palette.dart';
import 'package:chalkboard_mvp/ai/http_ai_transport.dart' show AiHttpException;
import 'package:chalkboard_mvp/ai/intent_history.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
import 'package:chalkboard_mvp/ai/intent_transport.dart';

/// 假上游：记录请求，按脚本返回或挂起。
class _FakeClient extends http.BaseClient {
  _FakeClient(this.onSend);
  final Future<http.StreamedResponse> Function(http.BaseRequest) onSend;
  final List<http.BaseRequest> sent = [];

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

void main() {
  const cfg =
      AiConfig(endpoint: 'https://example.test/v1', apiKey: 'k', model: 'm');
  const req = IntentRequest(
    userText: '画只猫',
    categories: [('cat', '猫')],
  );

  // 方言/预算缓存是静态的：每个用例从「未探测」状态开始，避免相互影响。
  setUp(() {
    AiDialectCache.resetForTest();
    AiBudgetCache.resetForTest();
  });

  test('成功：解析模型 JSON 为意图计划', () async {
    late Map<String, dynamic> body;
    final t = HttpIntentTransport(cfg,
        clientFactory: () => _FakeClient((r) async {
              body =
                  jsonDecode((r as http.Request).body) as Map<String, dynamic>;
              return _json(jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content':
                          '{"goal":"draw_object","understanding":"画猫","actions":[{"type":"draw","category":"cat","rect":[0,0,50,50]}],"note":"n"}'
                    }
                  }
                ]
              }));
            }));
    final plan = await t.planFor(req);
    expect(plan.actions.single.kind, IntentKind.draw);
    expect(body['model'], 'm');
    final msgs = body['messages'] as List;
    expect((msgs.first as Map)['role'], 'system');
    expect(
        (msgs.first as Map)['content'].toString().contains('cat(猫)'), isFalse,
        reason: 'AI 主路径用 draw_svg 自由作画，默认不再带 345 类目录');
  });

  test('只有显式 includeCatalog 才把类别目录放进 system prompt', () {
    final plain = buildIntentBody(cfg, req);
    final withCatalog = buildIntentBody(
        cfg,
        const IntentRequest(
          userText: '画只猫',
          categories: [('cat', '猫')],
          includeCatalog: true,
        ));
    final plainSys =
        ((plain['messages'] as List).first as Map)['content'] as String;
    final catalogSys =
        ((withCatalog['messages'] as List).first as Map)['content'] as String;
    expect(plainSys.contains('cat(猫)'), isFalse);
    expect(catalogSys.contains('cat(猫)'), isTrue);
  });

  test('system 不再重复用户原话（user message 里保留一份）', () {
    final body = buildIntentBody(cfg, req);
    final msgs = body['messages'] as List;
    final sys = (msgs.first as Map)['content'] as String;
    final user = (msgs[1] as Map)['content'] as String;
    expect(sys.contains('画只猫'), isFalse);
    expect(user.contains('画只猫'), isTrue);
  });

  test('带截图时 user content 含 image_url', () {
    final body = buildIntentBody(
        cfg,
        const IntentRequest(
          userText: 'x',
          categories: [('cat', '猫')],
          image: CapturedBoard(
              base64Png: 'AAA',
              worldRect: Rect.fromLTWH(0, 0, 10, 10),
              pxW: 10,
              pxH: 10),
        ));
    final content = (body['messages'] as List)[1]['content'] as List;
    expect(content.any((p) => (p as Map)['type'] == 'image_url'), isTrue);
  });

  test('带 BoardSnapshot：prompt 写明修订号与区域数', () {
    final body = buildIntentBody(
        cfg,
        const IntentRequest(
          userText: '3x+6=?',
          categories: [('cat', '猫')],
          board: BoardSnapshot(
            revision: 7,
            area: Rect.fromLTWH(0, 0, 100, 100),
            regions: [
              BoardRegion(
                id: 'r-abc12345',
                rect: Rect.fromLTWH(10, 10, 60, 30),
                strokeIds: ['s1', 's2'],
                strokeCount: 2,
                hasAi: false,
                order: 0,
              ),
            ],
          ),
        ));
    final text = (() {
      final msgs = body['messages'] as List;
      final content = (msgs[1] as Map)['content'];
      return content is String ? content : jsonEncode(content);
    })();
    expect(text.contains('板面快照：rev 7'), isTrue);
    expect(text.contains('1 个区域'), isTrue);
  });

  test('带会话历史：prompt 含最近几轮摘要', () {
    final body = buildIntentBody(
        cfg,
        const IntentRequest(
          userText: '再大一点',
          categories: [('cat', '猫')],
          history: [
            IntentTurn(
              userText: '画一只猫',
              goal: IntentGoal.drawObject,
              understanding: '画猫',
              summary: ['画：猫'],
            ),
          ],
        ));
    final user = ((body['messages'] as List)[1] as Map)['content'].toString();
    expect(user.contains('最近几轮操作'), isTrue);
    expect(user.contains('「画一只猫」'), isTrue);
    expect(user.contains('画：猫'), isTrue);
  });

  test('无会话历史：prompt 不出现历史段', () {
    final body = buildIntentBody(cfg, req);
    final user = ((body['messages'] as List)[1] as Map)['content'].toString();
    expect(user.contains('最近几轮操作'), isFalse);
  });

  test('带项目摘要：prompt 包含板数与当前页', () {
    final body = buildIntentBody(
        cfg,
        const IntentRequest(
          userText: '切到第二块',
          categories: [('cat', '猫')],
          projectSummary: '项目视图：板组，共 5 块板，当前第 2 块。',
        ));
    final user = ((body['messages'] as List)[1] as Map)['content'].toString();
    expect(user.contains('共 5 块板，当前第 2 块'), isTrue);
  });

  test('放大重读请求：提示与 user 文本都说明是局部放大', () {
    final body = buildIntentBody(
        cfg,
        const IntentRequest(
          userText: '把这段续写下去',
          categories: [('cat', '猫')],
          image: CapturedBoard(
              base64Png: 'AAA',
              worldRect: Rect.fromLTWH(0, 0, 10, 10),
              pxW: 10,
              pxH: 10),
          zoom: true,
        ));
    final sys = (body['messages'] as List)[0]['content'] as String;
    final user = (body['messages'] as List)[1]['content'] as List;
    expect(sys.contains('局部放大重读'), isTrue);
    expect((user[0] as Map)['text'].toString().contains('局部放大'), isTrue);
  });

  test('默认带 response_format=json_object；jsonMode=false 时不带', () {
    final on = buildIntentBody(cfg, req);
    expect((on['response_format'] as Map)['type'], 'json_object');
    final off = buildIntentBody(cfg, req, jsonMode: false);
    expect(off.containsKey('response_format'), isFalse);
  });

  test('思考开关：off 带 thinking/reasoning/chat_template_kwargs，auto 不带', () {
    const off = AiConfig(
        endpoint: 'e', apiKey: '', model: 'm', thinking: ThinkingMode.off);
    final b1 = buildIntentBody(off, req);
    // DeepSeek 系（官方/方舟/腾讯云）用 thinking.type = disabled
    expect((b1['thinking'] as Map)['type'], 'disabled');
    expect((b1['reasoning'] as Map)['enabled'], false);
    expect((b1['chat_template_kwargs'] as Map)['enable_thinking'], false);

    const auto = AiConfig(endpoint: 'e', apiKey: '', model: 'm');
    final b2 = buildIntentBody(auto, req);
    expect(b2.containsKey('thinking'), isFalse);
    expect(b2.containsKey('reasoning'), isFalse);
    expect(b2.containsKey('chat_template_kwargs'), isFalse);
  });

  test('请求级 thinkingOverride 覆盖配置（用于「只给推理」时自动重试）', () {
    const auto = AiConfig(endpoint: 'e', apiKey: '', model: 'm');
    final b =
        buildIntentBody(auto, req.copyWith(thinkingOverride: ThinkingMode.off));
    expect((b['reasoning'] as Map)['enabled'], false);
  });

  test('输出预算：自动不发字段，只有用户或调用者指定时才设置', () {
    for (final thinking in ThinkingMode.values) {
      final automatic = cfg.copyWith(thinking: thinking);
      expect(buildIntentBody(automatic, req), isNot(contains('max_tokens')));
      expect(
        buildIntentBody(automatic, req, dialect: const AiDialect(maxTokens: MaxTokensField.maxCompletionTokens)),
        isNot(contains('max_completion_tokens')),
      );
      expect(buildIntentBody(automatic.copyWith(maxOutputTokens: 32768), req)['max_tokens'], 32768);
    }
    expect(
        buildIntentBody(const AiConfig(endpoint: 'e', apiKey: '', model: 'm'),
            req.copyWith(maxTokensOverride: 16384))['max_tokens'],
        16384);
  });

  test('当前板自动档忽略已缓存额度，端点截断不误报拒绝预算字段', () async {
    AiBudgetCache.put(cfg.endpoint, cfg.model, 8192);
    final t = HttpIntentTransport(cfg, clientFactory: () => _FakeClient((r) async {
      final body = jsonDecode((r as http.Request).body) as Map;
      expect(body, isNot(contains('max_tokens')));
      expect(body, isNot(contains('max_completion_tokens')));
      return _json(jsonEncode({
        'choices': [{'finish_reason': 'length', 'message': {'content': '{'}}],
      }));
    }));
    await expectLater(t.planFor(req), throwsA(isA<IntentOutputError>()
        .having((e) => e.kind, 'kind', IntentOutputKind.truncated)
        .having((e) => e.budgetMissing, 'budgetMissing', false)));
    expect(AiBudgetCache.get(cfg.endpoint, cfg.model), 8192);
  });

  test('端点拒绝思考字段（400）→ 去掉后仍能成功', () async {
    final t = HttpIntentTransport(cfg,
        clientFactory: () => _FakeClient((r) async {
              final body =
                  jsonDecode((r as http.Request).body) as Map<String, dynamic>;
              if (body.containsKey('reasoning') ||
                  body.containsKey('chat_template_kwargs')) {
                return _json('bad', status: 400);
              }
              return _json(jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content':
                          '{"goal":"draw_object","actions":[{"type":"draw","category":"cat","rect":[0,0,50,50]}]}'
                    }
                  }
                ]
              }));
            }));
    final plan =
        await t.planFor(req.copyWith(thinkingOverride: ThinkingMode.off));
    expect(plan.actions.single.kind, IntentKind.draw);
  });

  test('方言字段：json_schema / max_completion_tokens / 去 temperature / 去思考字段', () {
    const base = AiConfig(
        endpoint: 'e', apiKey: '', model: 'm', thinking: ThinkingMode.off, maxOutputTokens: 32768);
    final schema = buildIntentBody(base, req,
        dialect: const AiDialect(json: JsonResponseMode.schema));
    final rf = schema['response_format'] as Map;
    expect(rf['type'], 'json_schema');
    expect((rf['json_schema'] as Map)['name'], 'intent_plan_v2');
    final js = (rf['json_schema'] as Map)['schema'] as Map;
    expect(js['required'], containsAll(['version', 'goal', 'actions']));
    expect((js['properties'] as Map)['version'], containsPair('const', 2));
    expect(((js['properties'] as Map)['goal'] as Map)['enum'],
        contains('draw_object'));
    final actionItems =
        ((js['properties'] as Map)['actions'] as Map)['items'] as Map;
    expect((actionItems['oneOf'] as List).length, greaterThanOrEqualTo(8));

    final comp = buildIntentBody(base, req,
        dialect: const AiDialect(
            json: JsonResponseMode.none,
            maxTokens: MaxTokensField.maxCompletionTokens));
    expect(comp.containsKey('max_tokens'), isFalse);
    expect(comp['max_completion_tokens'], 32768);

    final stripped = buildIntentBody(base, req,
        dialect: const AiDialect(
            json: JsonResponseMode.none,
            thinkingFields: false,
            temperature: false,
            maxTokens: MaxTokensField.none));
    expect(stripped.containsKey('temperature'), isFalse);
    expect(stripped.containsKey('thinking'), isFalse);
    expect(stripped.containsKey('reasoning'), isFalse);
    expect(stripped.containsKey('chat_template_kwargs'), isFalse);
    expect(stripped.containsKey('response_format'), isFalse);
    expect(stripped.containsKey('max_tokens'), isFalse);
    expect(stripped.containsKey('max_completion_tokens'), isFalse);
  });

  test('端点拒绝 response_format（400）→ 沿降级链 json_schema → json_object → 无',
      () async {
    var calls = 0;
    final t = HttpIntentTransport(cfg,
        clientFactory: () => _FakeClient((r) async {
              calls++;
              final body =
                  jsonDecode((r as http.Request).body) as Map<String, dynamic>;
              if (body.containsKey('response_format')) {
                return _json('bad', status: 400);
              }
              return _json(jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content':
                          '{"goal":"draw_object","actions":[{"type":"draw","category":"cat","rect":[0,0,50,50]}]}'
                    }
                  }
                ]
              }));
            }));
    final plan = await t.planFor(req);
    expect(calls, 3, reason: 'json_schema → json_object → 不带 response_format');
    expect(plan.actions.single.kind, IntentKind.draw);
  });

  test('学到的方言会缓存：第二次请求直接命中可用组合，不再重复试错', () async {
    var calls = 0;
    final sentTypes = <String?>[];
    final t = HttpIntentTransport(cfg,
        clientFactory: () => _FakeClient((r) async {
              calls++;
              final body =
                  jsonDecode((r as http.Request).body) as Map<String, dynamic>;
              final rf = body['response_format'] as Map?;
              sentTypes.add(rf?['type'] as String?);
              if (rf != null && rf['type'] == 'json_schema') {
                return _json('schema not supported', status: 400);
              }
              return _json(jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content':
                          '{"goal":"draw_object","actions":[{"type":"draw","category":"cat","rect":[0,0,50,50]}]}'
                    }
                  }
                ]
              }));
            }));
    await t.planFor(req);
    expect(calls, 2, reason: '首次：schema 400 → object 成功');
    expect(AiDialectCache.get(cfg.endpoint, cfg.model)?.json,
        JsonResponseMode.object);
    await t.planFor(req);
    expect(calls, 3, reason: '第二次直接用缓存的 object，不再先撞 schema');
    expect(sentTypes, ['json_schema', 'json_object', 'json_object']);
  });

  test('端点 400 预算过大 → 自动降 16K 并缓存实际可用上限', () async {
    final budgets = <int?>[];
    final t = HttpIntentTransport(cfg.copyWith(maxOutputTokens: 32768),
        clientFactory: () => _FakeClient((r) async {
              final body =
                  jsonDecode((r as http.Request).body) as Map<String, dynamic>;
              final b = body['max_tokens'] ?? body['max_completion_tokens'];
              budgets.add(b is num ? b.toInt() : null);
              if (b is num && b >= 32768) {
                return _json('max_tokens is too large', status: 400);
              }
              return _json(jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content':
                          '{"version":2,"goal":"draw_object","actions":[{"type":"draw","category":"cat","rect":[0,0,50,50]}]}'
                    }
                  }
                ]
              }));
            }));
    final plan = await t.planFor(req);
    expect(plan.actions.single.kind, IntentKind.draw);
    expect(budgets.first, 32768);
    expect(budgets, contains(16384), reason: '32K 被拒后应自动试 16K');
    expect(AiBudgetCache.get(cfg.endpoint, cfg.model), 16384);

    budgets.clear();
    await t.planFor(req);
    expect(budgets.first, 16384, reason: '第二次直接使用缓存上限');
    expect(budgets, isNot(contains(32768)));
  });

  test('非预算 400 不降档（避免 schema 错误多打请求）', () async {
    AiDialectCache.put(
        cfg.endpoint,
        cfg.model,
        const AiDialect(
            json: JsonResponseMode.none,
            thinkingFields: false,
            temperature: false,
            maxTokens: MaxTokensField.maxTokens));
    var calls = 0;
    final t = HttpIntentTransport(cfg.copyWith(maxOutputTokens: 32768),
        clientFactory: () => _FakeClient((_) async {
              calls++;
              return _json('schema not supported', status: 400);
            }));
    await expectLater(t.planFor(req), throwsA(isA<AiHttpException>()));
    expect(calls, 3, reason: 'max_tokens/最多字段三档，不因预算再翻倍');
  });

  test('端点要求 max_completion_tokens：max_tokens 被 400 → 自动换字段并记住', () async {
    // 预置一个已探明其余维度的方言，专注验证预算字段降级一步。
    AiDialectCache.put(
        cfg.endpoint,
        cfg.model,
        const AiDialect(
            json: JsonResponseMode.none,
            thinkingFields: false,
            temperature: false,
            maxTokens: MaxTokensField.maxTokens));
    var calls = 0;
    var sawCompletionTokens = false;
    final t = HttpIntentTransport(cfg.copyWith(maxOutputTokens: 32768),
        clientFactory: () => _FakeClient((r) async {
              calls++;
              final body =
                  jsonDecode((r as http.Request).body) as Map<String, dynamic>;
              if (body.containsKey('max_tokens')) {
                return _json('max_tokens not supported', status: 400);
              }
              sawCompletionTokens = body['max_completion_tokens'] == 32768;
              return _json(jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content':
                          '{"goal":"draw_object","actions":[{"type":"draw","category":"cat","rect":[0,0,50,50]}]}'
                    }
                  }
                ]
              }));
            }));
    final plan = await t.planFor(req);
    expect(plan.actions.single.kind, IntentKind.draw);
    expect(calls, 2);
    expect(sawCompletionTokens, isTrue);
    expect(AiDialectCache.get(cfg.endpoint, cfg.model)?.maxTokens,
        MaxTokensField.maxCompletionTokens,
        reason: '成功的预算字段应写回缓存');
  });

  test('端点拒绝 temperature（400）→ 去掉后成功并记住', () async {
    AiDialectCache.put(
        cfg.endpoint,
        cfg.model,
        const AiDialect(
            json: JsonResponseMode.none,
            thinkingFields: false,
            temperature: true,
            maxTokens: MaxTokensField.none));
    var calls = 0;
    final t = HttpIntentTransport(cfg,
        clientFactory: () => _FakeClient((r) async {
              calls++;
              final body =
                  jsonDecode((r as http.Request).body) as Map<String, dynamic>;
              if (body.containsKey('temperature')) {
                return _json('temperature unsupported', status: 400);
              }
              return _json(jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content':
                          '{"goal":"draw_object","actions":[{"type":"draw","category":"cat","rect":[0,0,50,50]}]}'
                    }
                  }
                ]
              }));
            }));
    await t.planFor(req);
    expect(calls, 2);
    expect(AiDialectCache.get(cfg.endpoint, cfg.model)?.temperature, isFalse);
  });

  test('所有变体都被 400 拒绝 → AiHttpException 且清掉过时缓存', () async {
    AiDialectCache.put(
        cfg.endpoint,
        cfg.model,
        const AiDialect(
            json: JsonResponseMode.none,
            thinkingFields: false,
            temperature: false,
            maxTokens: MaxTokensField.none));
    final t = HttpIntentTransport(cfg,
        clientFactory: () =>
            _FakeClient((_) async => _json('always bad', status: 400)));
    await expectLater(t.planFor(req), throwsA(isA<AiHttpException>()));
    expect(AiDialectCache.get(cfg.endpoint, cfg.model), isNull,
        reason: '缓存方言全部失败 → 清掉，下次从头探测');
  });

  test('重述模式在 user 文本里明确「只输出 JSON」', () {
    final body = buildIntentBody(cfg, req.copyWith(repair: true));
    final user = (body['messages'] as List)[1]['content'];
    final text =
        user is List ? (user[0] as Map)['text'] as String : user as String;
    expect(text.contains('不是 JSON 对象'), isTrue);
  });

  test('模型只返回推理内容 → reasoningOnly（能被单独识别）', () async {
    final t = HttpIntentTransport(cfg,
        clientFactory: () => _FakeClient((_) async {
              return _json(jsonEncode({
                'choices': [
                  {
                    'finish_reason': 'stop',
                    'message': {
                      'content': '',
                      'reasoning_content': '用户在让我续写，我应该先算 10^22…',
                    }
                  }
                ]
              }));
            }));
    await expectLater(
        t.planFor(req),
        throwsA(isA<IntentOutputError>()
            .having((e) => e.kind, 'kind', IntentOutputKind.reasoningOnly)));
  });

  test('finish_reason=length + 正文为空 → reasoningOnly（思考耗尽输出预算）', () async {
    final t = HttpIntentTransport(cfg,
        clientFactory: () => _FakeClient((_) async {
              return _json(jsonEncode({
                'choices': [
                  {
                    'finish_reason': 'length',
                    'message': {
                      'content': '',
                      'reasoning_content': '想了很多但预算不够……',
                    }
                  }
                ]
              }));
            }));
    await expectLater(
        t.planFor(req),
        throwsA(isA<IntentOutputError>()
            .having((e) => e.kind, 'kind', IntentOutputKind.reasoningOnly)));
  });

  test('finish_reason=length + 半截 JSON → truncated（不是泛化 badJson）', () async {
    final t = HttpIntentTransport(cfg,
        clientFactory: () => _FakeClient((_) async {
              return _json(jsonEncode({
                'choices': [
                  {
                    'finish_reason': 'length',
                    'message': {
                      'content':
                          '{"goal":"draw_object","actions":[{"type":"draw_svg","svg":"M 0 0 L 10',
                    }
                  }
                ]
              }));
            }));
    await expectLater(
        t.planFor(req),
        throwsA(isA<IntentOutputError>()
            .having((e) => e.kind, 'kind', IntentOutputKind.truncated)));
  });

  test('非 200 → AiHttpException（调用方据此落本地，不重试远程）', () async {
    final t = HttpIntentTransport(cfg,
        clientFactory: () =>
            _FakeClient((_) async => _json('boom', status: 500)));
    await expectLater(t.planFor(req), throwsA(isA<AiHttpException>()));
  });

  test('HTTP 200 但响应不是 JSON（代理 HTML）→ AiHttpException，不算模型格式错', () async {
    final t = HttpIntentTransport(cfg,
        clientFactory: () => _FakeClient((_) async =>
            _json('<html><body>502 Bad Gateway</body></html>', status: 200)));
    await expectLater(t.planFor(req), throwsA(isA<AiHttpException>()));
  });

  test('取消是黏性的：cancel 后同一 transport 再 planFor 直接 IntentCancelled（不发请求）',
      () async {
    var sent = 0;
    final t = HttpIntentTransport(cfg,
        clientFactory: () => _FakeClient((_) async {
              sent++;
              return _json(jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content':
                          '{"goal":"draw_object","actions":[{"type":"draw","category":"cat","rect":[0,0,50,50]}]}'
                    }
                  }
                ]
              }));
            }));
    final plan = await t.planFor(req);
    expect(plan.actions.single.kind, IntentKind.draw);
    expect(sent, 1);
    t.cancel();
    await expectLater(t.planFor(req), throwsA(isA<IntentCancelled>()));
    expect(sent, 1, reason: '取消后的 transport 不得再发请求');
  });

  test('取消：进行中的请求抛 IntentCancelled', () async {
    final gate = Completer<void>();
    final t = HttpIntentTransport(cfg,
        clientFactory: () => _FakeClient((_) async {
              await gate.future;
              return _json('{}');
            }));
    final fut = t.planFor(req);
    await Future<void>.delayed(Duration.zero);
    t.cancel();
    gate.complete();
    await expectLater(fut, throwsA(isA<IntentCancelled>()));
  });

  test('端点只在用户配置后使用：无默认端点', () {
    expect(
        const AiConfig(endpoint: '', apiKey: '', model: '').isUsable, isFalse);
  });

  test('智能完善：请求体带长按说明与空板指令，系统提示进 enhance 段', () {
    const enhanceReq = IntentRequest(
      userText: '',
      categories: [('cat', '猫')],
      enhance: true,
      emptyDirective: '请写一小段文字，并配一张图。',
    );
    final body = buildIntentBody(cfg, enhanceReq);
    final messages = (body['messages'] as List).cast<Map<String, dynamic>>();
    final system = messages.first['content'] as String;
    final user = messages.last['content'] as String;

    expect(system, contains('智能完善'));
    expect(user, contains('长按'));
    expect(user, contains('请写一小段文字，并配一张图'));
    expect(user, isNot(contains('用户的话：')));
  });

  test('copyWith 保留 enhance 与空板指令', () {
    const r = IntentRequest(
      userText: '',
      categories: [],
      enhance: true,
      emptyDirective: 'd',
      palette: ChalkPalette.builtin,
    );
    final c = r.copyWith(repair: true);
    expect(c.enhance, isTrue);
    expect(c.emptyDirective, 'd');
    expect(c.repair, isTrue);
    expect(identical(c.palette, r.palette), isTrue);
  });

  test('请求的色板进入系统提示（AI 只能从用户粉笔里选色）', () {
    final pal = ChalkPalette.fromChalks(const [('浅蓝', Color(0xFFA7C6E9))]);
    final body = buildIntentBody(cfg,
        IntentRequest(userText: '画只猫', categories: const [], palette: pal));
    final system = (body['messages'] as List)[0]['content'] as String;
    expect(system, contains('浅蓝'));
    expect(system, isNot(contains('深绿')));
  });

  test('compact 重试：提示词要求 ≤3 动作、短 SVG，保留显式 32K 预算', () {
    final body =
        buildIntentBody(cfg.copyWith(maxOutputTokens: 32768), req.copyWith(repair: true, compact: true));
    final sys = (body['messages'] as List)[0]['content'] as String;
    expect(sys, contains('预算精简重试'));
    expect(sys, contains('1–3 个动作'));
    expect(sys, contains('1200 字符'));
    expect(body['max_tokens'], 32768);
  });

  test('finish_reason 缺失但 completion_tokens 到顶 → truncated', () async {
    final t = HttpIntentTransport(cfg.copyWith(maxOutputTokens: 32768),
        clientFactory: () => _FakeClient((_) async {
              return _json(jsonEncode({
                'choices': [
                  {
                    'finish_reason': null,
                    'message': {'content': '{"goal":"draw_object","actions":['}
                  }
                ],
                'usage': {'completion_tokens': 32768}
              }));
            }));
    await expectLater(
        t.planFor(req),
        throwsA(isA<IntentOutputError>()
            .having((e) => e.kind, 'kind', IntentOutputKind.truncated)));
  });

  test('端点拒绝预算字段且输出截断 → budgetMissing', () async {
    final t = HttpIntentTransport(cfg.copyWith(maxOutputTokens: 32768),
        clientFactory: () => _FakeClient((r) async {
              final body =
                  jsonDecode((r as http.Request).body) as Map<String, dynamic>;
              if (body.containsKey('max_tokens') ||
                  body.containsKey('max_completion_tokens')) {
                return _json('budget not supported', status: 400);
              }
              return _json(jsonEncode({
                'choices': [
                  {
                    'finish_reason': 'length',
                    'message': {'content': '{"goal":"draw_object","actions":['}
                  }
                ]
              }));
            }));
    await expectLater(
        t.planFor(req),
        throwsA(isA<IntentOutputError>()
            .having((e) => e.budgetMissing, 'budgetMissing', true)));
  });
}
