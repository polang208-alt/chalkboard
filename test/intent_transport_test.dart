import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Color, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/board_capture.dart';
import 'package:chalkboard_mvp/ai/board_observation.dart' show BoardRegion, BoardSnapshot;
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
        (msgs.first as Map)['content'].toString().contains('cat(猫)'), isTrue);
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

  test('思考开关：off 带 reasoning/chat_template_kwargs，auto 不带', () {
    const off = AiConfig(
        endpoint: 'e', apiKey: '', model: 'm', thinking: ThinkingMode.off);
    final b1 = buildIntentBody(off, req);
    expect((b1['reasoning'] as Map)['enabled'], false);
    expect((b1['chat_template_kwargs'] as Map)['enable_thinking'], false);

    const auto = AiConfig(endpoint: 'e', apiKey: '', model: 'm');
    final b2 = buildIntentBody(auto, req);
    expect(b2.containsKey('reasoning'), isFalse);
    expect(b2.containsKey('chat_template_kwargs'), isFalse);
  });

  test('请求级 thinkingOverride 覆盖配置（用于「只给推理」时自动重试）', () {
    const auto = AiConfig(endpoint: 'e', apiKey: '', model: 'm');
    final b =
        buildIntentBody(auto, req.copyWith(thinkingOverride: ThinkingMode.off));
    expect((b['reasoning'] as Map)['enabled'], false);
  });

  test('开启思考时给足 token 预算（避免正文被推理吃光）', () {
    const on = AiConfig(
        endpoint: 'e', apiKey: '', model: 'm', thinking: ThinkingMode.on);
    expect(buildIntentBody(on, req)['max_tokens'], 4096);
    expect(
        buildIntentBody(const AiConfig(endpoint: 'e', apiKey: '', model: 'm'),
            req)['max_tokens'],
        3072);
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

  test('端点拒绝 response_format（400）→ 去掉后重试一次，仍失败则抛', () async {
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
    expect(calls, 2);
    expect(plan.actions.single.kind, IntentKind.draw);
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
    final pal = ChalkPalette.fromChalks(
        const [('浅蓝', Color(0xFFA7C6E9))]);
    final body = buildIntentBody(
        cfg,
        IntentRequest(
            userText: '画只猫', categories: const [], palette: pal));
    final system = (body['messages'] as List)[0]['content'] as String;
    expect(system, contains('浅蓝'));
    expect(system, isNot(contains('深绿')));
  });
}
