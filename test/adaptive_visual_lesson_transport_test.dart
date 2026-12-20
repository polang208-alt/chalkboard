import 'dart:async';
import 'dart:convert';

import 'package:chalkboard_mvp/ai/ai_board_mode.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/visual_lesson_transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _config = AiConfig(
  endpoint: 'https://board.example.test/team/v1/chat/completions',
  apiKey: 'test-key',
  model: 'user/selected-model',
);
const _step =
    '{"title":"画轮廓","caption":"先画一个格子。","marks":[{"kind":"line","color":"white","points":[[30,30],[200,30]]}]}';

String _event(String content, {String? reason}) =>
    'data: ${jsonEncode({
      'id': 'test-chunk',
      'object': 'chat.completion.chunk',
      'created': 1,
      'model': _config.model,
      'choices': [
        {
          'index': 0,
          'delta': {'content': content},
          'finish_reason': reason,
        },
      ],
    })}\n\n';

Matcher _failure(LessonFailureKind kind) =>
    throwsA(isA<LessonFailure>().having((e) => e.kind, 'kind', kind));

void _expectStructured(http.BaseRequest request, {String? body}) {
  final data = jsonDecode(body ?? (request as http.Request).body) as Map;
  expect(data['stream'], true);
  expect(data['stream_options']['include_usage'], true);
  expect(data['response_format']['type'], 'json_schema');
  expect(data['model'], _config.model);
  expect(request.url.toString(), _config.endpoint);
  expect(request.headers['authorization'], 'Bearer test-key');
  expect(request.followRedirects, false);
}

http.StreamedResponse _stream(Stream<List<int>> bytes) => http.StreamedResponse(
  bytes,
  200,
  headers: {'content-type': 'text/event-stream'},
);

void main() {
  test('Genkit：第一项真实闭合才落笔，不等剩余数组或结束事件', () async {
    final bytes = StreamController<List<int>>();
    final source = AdaptiveVisualLessonTransport(
      _config,
      clientFactory: () => MockClient.streaming((request, body) async {
        _expectStructured(request, body: await body.bytesToString());
        return _stream(bytes.stream);
      }),
    );
    final first = Completer<void>();
    final steps = <LessonStep>[];
    final done = Completer<void>();
    source
        .generate('画一个示意图')
        .listen(
          (step) {
            steps.add(step);
            if (steps.length == 1) first.complete();
          },
          onDone: done.complete,
          onError: done.completeError,
        );
    const firstStep = '{"steps":[$_step';
    bytes.add(
      utf8.encode(_event(firstStep.substring(0, firstStep.length - 1))),
    );
    await Future<void>.delayed(Duration.zero);
    expect(steps, isEmpty);
    bytes.add(utf8.encode(_event('}')));
    await first.future.timeout(const Duration(seconds: 5));
    expect(steps, hasLength(1));
    expect(done.isCompleted, false);
    expect(source.delivery, LessonDelivery.streaming);
    bytes.add(utf8.encode('${_event(',$_step]}')}data: [DONE]'));
    unawaited(bytes.close());
    await done.future;
    expect(steps, hasLength(2));
  });

  test('HTTP 200 普通 JSON 由同一次 Genkit 请求完整校验后播放', () async {
    var calls = 0;
    final source = AdaptiveVisualLessonTransport(
      _config,
      clientFactory: () => MockClient((request) async {
        calls++;
        _expectStructured(request);
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'content': '{"steps":[$_step]}'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final result = await source
        .generate('画个格子', mode: AiBoardMode.draw)
        .toList();
    expect(result, hasLength(1));
    expect(source.delivery, LessonDelivery.buffered);
    expect(calls, 1);
  });

  test('端点拒绝扩展字段：只在同一端点用直连重试一次', () async {
    var calls = 0;
    final source = AdaptiveVisualLessonTransport(
      _config,
      clientFactory: () => MockClient((request) async {
        calls++;
        expect(request.url.toString(), _config.endpoint);
        expect(request.headers['authorization'], 'Bearer test-key');
        if (calls == 1) {
          _expectStructured(request);
          return http.Response(
            '{"error":{"message":"unknown stream_options or response_format"}}',
            400,
            headers: {'content-type': 'application/json'},
          );
        }
        final data = jsonDecode(request.body) as Map;
        expect(data.containsKey('stream_options'), false);
        expect(data.containsKey('response_format'), false);
        return http.Response(
          _event(_step, reason: 'stop'),
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        );
      }),
    );
    expect(
      await source.generate('画个格子', mode: AiBoardMode.draw).toList(),
      hasLength(1),
    );
    expect(calls, 2);
  });

  test('无 Key 的路径与查询参数不经 SDK 或身份回落', () async {
    const endpoint = 'http://board.example.test/tenant/v1?route=custom';
    final source = AdaptiveVisualLessonTransport(
      const AiConfig(endpoint: endpoint, apiKey: '', model: 'any-name'),
      clientFactory: () => MockClient((request) async {
        expect(
          request.url.toString(),
          'http://board.example.test/tenant/v1/chat/completions?route=custom',
        );
        expect(request.headers['authorization'], isNull);
        final data = jsonDecode(request.body) as Map;
        expect(data['stream_options'], isNull);
        expect(data['model'], 'any-name');
        return http.Response(
          _event(_step, reason: 'stop'),
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        );
      }),
    );
    expect(
      await source.generate('画个格子', mode: AiBoardMode.draw).toList(),
      hasLength(1),
    );
  });

  for (final status in [302, 401, 429, 503]) {
    test('HTTP $status 不重试，不跟随重定向', () async {
      var calls = 0;
      final source = AdaptiveVisualLessonTransport(
        _config,
        clientFactory: () => MockClient((request) async {
          calls++;
          _expectStructured(request);
          return http.Response(
            '',
            status,
            headers: {'location': 'https://unused.example.test'},
          );
        }),
      );
      await expectLater(
        source.generate('画个格子').toList(),
        throwsA(isA<LessonFailure>().having((e) => e.status, 'status', status)),
      );
      expect(calls, 1);
    });
  }

  for (final (ending, expected) in [
    ('', LessonFailureKind.incomplete),
    (_event('', reason: 'length'), LessonFailureKind.truncated),
    (_event('', reason: 'content_filter'), LessonFailureKind.blocked),
  ]) {
    test('SDK 终止原因：${expected.name}，保留已校验步骤', () async {
      final source = AdaptiveVisualLessonTransport(
        _config,
        clientFactory: () => MockClient(
          (_) async => http.Response(
            '${_event('{"steps":[$_step,')}$ending',
            200,
            headers: {'content-type': 'text/event-stream; charset=utf-8'},
          ),
        ),
      );
      final steps = <LessonStep>[];
      await expectLater(
        source.generate('画个格子').forEach(steps.add),
        _failure(expected),
      );
      expect(steps, hasLength(1));
    });
  }

  test('无效图元不重试，不改写已经展示的步骤', () async {
    var calls = 0;
    final source = AdaptiveVisualLessonTransport(
      _config,
      clientFactory: () => MockClient((_) async {
        calls++;
        final bad = _step.replaceFirst('[200,30]', '[900,30]');
        return http.Response(
          _event('{"steps":[$_step,$bad]}', reason: 'stop'),
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        );
      }),
    );
    final steps = <LessonStep>[];
    await expectLater(
      source.generate('画个格子').forEach(steps.add),
      _failure(LessonFailureKind.invalidStep),
    );
    expect(steps, hasLength(1));
    expect(calls, 1);
  });

  test('停止 Genkit 生成后，不会提交迟到的步骤或兼容重试', () async {
    final bytes = StreamController<List<int>>();
    var calls = 0;
    final source = AdaptiveVisualLessonTransport(
      _config,
      clientFactory: () => MockClient.streaming((_, _) async {
        calls++;
        return _stream(bytes.stream);
      }),
    );
    final steps = <LessonStep>[];
    final done = source.generate('画个格子').forEach((step) {
      steps.add(step);
      source.cancel();
      bytes.add(utf8.encode(_event(',$_step]}', reason: 'stop')));
      unawaited(bytes.close());
    });
    bytes.add(utf8.encode(_event('{"steps":[$_step')));
    await done.timeout(const Duration(seconds: 5));
    expect(steps, hasLength(1));
    expect(calls, 1);
  });
}
