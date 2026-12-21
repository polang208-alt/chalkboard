import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/board_capture.dart';
import 'package:chalkboard_mvp/ai/intent_transport.dart' show IntentCancelled;
import 'package:chalkboard_mvp/ai/verifier.dart';

class _FakeClient extends http.BaseClient {
  _FakeClient(this.onSend);
  final Future<http.StreamedResponse> Function(http.BaseRequest) onSend;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => onSend(request);
}

http.StreamedResponse _json(String body, {int status = 200}) =>
    http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      status,
      headers: {'content-type': 'application/json'},
    );

String _reply(String content) => jsonEncode({
      'choices': [
        {
          'message': {'role': 'assistant', 'content': content},
        },
      ],
    });

void main() {
  const cfg =
      AiConfig(endpoint: 'https://example.test/v1', apiKey: 'k', model: 'm');
  const shot = CapturedBoard(
    base64Png: 'AAA',
    worldRect: ui.Rect.fromLTWH(0, 0, 100, 100),
    pxW: 200,
    pxH: 200,
  );

  test('请求体：校验提示 + 用户要求 / 已执行操作 + 截图，不带工具', () {
    final body =
        buildVerifyBody(cfg, request: '画只猫', done: '画：猫', image: shot);
    expect(body['model'], 'm');
    expect(body.containsKey('tools'), isFalse);
    final msgs = body['messages'] as List;
    expect(msgs.first['role'], 'system');
    expect(msgs.first['content'], contains('校验者'));
    final content = msgs.last['content'] as List;
    expect((content.first as Map)['text'], contains('画只猫'));
    expect((content.first as Map)['text'], contains('画：猫'));
    expect(((content.last as Map)['image_url'] as Map)['url'],
        startsWith('data:image/png;base64,'));
  });

  test('解析：达标 / 不达标 / 看不懂', () {
    expect(parseVerifyContent('{"ok":true}').ok, isTrue);
    final bad = parseVerifyContent('```json\n{"ok":false,"issues":"猫太小"}\n```');
    expect(bad.ok, isFalse);
    expect(bad.issues, '猫太小');
    expect(bad.skipped, isFalse);
    expect(parseVerifyContent('{"ok":false}').issues, isNotEmpty);
    expect(parseVerifyContent('随便说点什么').skipped, isTrue);
    expect(parseVerifyContent('{"ok":"yes"}').skipped, isTrue);
  });

  test('正常回复：返回结论', () async {
    final v = HttpBoardVerifier(cfg,
        clientFactory: () => _FakeClient((r) async => _json(_reply('{"ok":true}'))));
    final r = await v.verify(request: '画只猫', done: '画：猫', image: shot);
    expect(r.ok, isTrue);
    expect(r.skipped, isFalse);
  });

  test('端点失败 / 回复不是 JSON → 跳过，不拦已经画好的结果', () async {
    final fail = HttpBoardVerifier(cfg,
        clientFactory: () => _FakeClient((r) async => _json('{"error":"boom"}', status: 500)));
    expect((await fail.verify(request: 'x', done: '', image: shot)).skipped,
        isTrue);

    final junk = HttpBoardVerifier(cfg,
        clientFactory: () => _FakeClient((r) async => _json(_reply('不是 JSON'))));
    expect((await junk.verify(request: 'x', done: '', image: shot)).skipped,
        isTrue);
  });

  test('取消：进行中取消抛 IntentCancelled', () async {
    final v = HttpBoardVerifier(cfg, clientFactory: () => _FakeClient((r) async {
          await Future<void>.delayed(const Duration(seconds: 1));
          return _json(_reply('{"ok":true}'));
        }));
    final pending = v.verify(request: 'x', done: '', image: shot);
    v.cancel();
    await expectLater(pending, throwsA(isA<IntentCancelled>()));
  });
}
