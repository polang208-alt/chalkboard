import 'dart:async';
import 'dart:convert';

import 'package:chalkboard_mvp/ai/ai_board_mode.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/visual_lesson_transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _config = AiConfig(
  endpoint: 'https://example.test/v1',
  apiKey: 'test-key',
  model: 'm',
);
const _step =
    '{"title":"先画一个格子","caption":"标出一半的位置。","marks":[{"kind":"line","color":"white","points":[[30,30],[200,30]]}]}';

String _event(String? text, {String? reason}) =>
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {if (text != null) 'content': text},
          'finish_reason': reason,
        },
      ],
    })}\r\n\r\n';

class _Endpoint extends http.BaseClient {
  _Endpoint({this.question = '分数题', this.drawing = false});
  final String question;
  final bool drawing;
  final input = StreamController<List<int>>();
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.url.toString(), 'https://example.test/v1/chat/completions');
    expect(request.headers['authorization'], 'Bearer test-key');
    final body = jsonDecode((request as http.Request).body) as Map;
    expect(body['stream'], true);
    expect(body['messages'].last, {'role': 'user', 'content': question});
    expect(
      (body['messages'].first['content'] as String).contains('是中文粉笔画师'),
      drawing,
    );
    expect(body, isNot(contains('response_format')));
    return http.StreamedResponse(
      input.stream,
      200,
      headers: {'content-type': 'text/event-stream; charset=utf-8'},
    );
  }

  void add(String event, {bool fragment = false}) {
    final bytes = utf8.encode(event);
    if (fragment) {
      for (final byte in bytes) {
        input.add([byte]);
      }
    } else {
      input.add(bytes);
    }
  }

  @override
  void close() {
    closed = true;
    unawaited(input.close());
  }
}

void main() {
  test('SSE 跨 UTF-8 分块和模型 delta：只交付完整步骤，且不等流结束', () async {
    final endpoint = _Endpoint();
    final source = HttpVisualLessonTransport(
      _config,
      clientFactory: () => endpoint,
    );
    final first = Completer<LessonStep>();
    final steps = <LessonStep>[];
    final finished = Completer<void>();
    source
        .generate('分数题')
        .listen(
          (step) {
            steps.add(step);
            if (steps.length == 1) first.complete(step);
          },
          onDone: finished.complete,
          onError: finished.completeError,
        );
    endpoint.add(_event(_step.substring(0, 14)), fragment: true);
    await Future<void>.delayed(Duration.zero);
    expect(steps, isEmpty);
    endpoint.add(_event('${_step.substring(14)}\n'), fragment: true);
    expect((await first.future).title, '先画一个格子');
    expect(finished.isCompleted, isFalse);
    expect(endpoint.closed, isFalse);

    endpoint.add(_event(_step, reason: 'stop')); // 没有自定义结束标记，也没有最后的换行。
    await finished.future;
    expect(steps, hasLength(2));
    expect(endpoint.closed, isTrue);
  });

  test('非法图元整步拒绝，保留已经通过校验的前一步', () async {
    final endpoint = _Endpoint();
    final source = HttpVisualLessonTransport(
      _config,
      clientFactory: () => endpoint,
    );
    final steps = <LessonStep>[];
    final done = source.generate('分数题').forEach(steps.add);
    final failure = expectLater(
      done,
      throwsA(
        isA<LessonFailure>()
            .having((e) => e.kind, '类别', LessonFailureKind.invalidStep)
            .having((e) => e.message, '位置', contains('第 2 步未落笔')),
      ),
    );
    endpoint.add(
      _event('$_step\n${_step.replaceFirst('[200,30]', '[900,30]')}\n'),
    );
    await failure;
    expect(steps, hasLength(1));
    expect(endpoint.closed, isTrue);
  });

  test('截断不提交无换行的半条记录，也不误报完成', () async {
    final endpoint = _Endpoint();
    final source = HttpVisualLessonTransport(
      _config,
      clientFactory: () => endpoint,
    );
    final steps = <LessonStep>[];
    final failure = expectLater(
      source.generate('分数题').forEach(steps.add),
      throwsA(
        isA<LessonFailure>().having(
          (e) => e.kind,
          '类别',
          LessonFailureKind.truncated,
        ),
      ),
    );
    endpoint.add(_event('$_step\n${_step.substring(0, 28)}'));
    endpoint.add(_event(null, reason: 'length'));
    await failure;
    expect(steps, hasLength(1));
  });

  test('取消关闭端点，不提交剩余步骤', () async {
    final endpoint = _Endpoint();
    final source = HttpVisualLessonTransport(
      _config,
      clientFactory: () => endpoint,
    );
    final done = source.generate('分数题').toList();
    endpoint.add(_event(_step));
    await Future<void>.delayed(Duration.zero);
    source.cancel();
    expect(await done, isEmpty);
    expect(endpoint.closed, isTrue);
  });

  test('画图模式只发送文字，接受一张画的椭圆与曲线', () async {
    final endpoint = _Endpoint(question: '画小猫', drawing: true);
    final source = HttpVisualLessonTransport(
      _config,
      clientFactory: () => endpoint,
    );
    final done = source.generate('画小猫', mode: AiBoardMode.draw).toList();
    endpoint.add(
      _event(
        '''{"title":"画猫脸","caption":"用椭圆画脸，曲线画耳朵。","marks":[{"kind":"ellipse","color":"white","points":[[250,210],[80,70]]},{"kind":"curve","color":"yellow","points":[[90,85],[80,40],[120,25],[135,75]]}]}
{"done":true}
''',
        reason: 'stop',
      ),
    );
    final steps = await done;
    expect(source.delivery, LessonDelivery.streaming);
    expect(steps.single.marks.map((mark) => mark.kind), ['ellipse', 'curve']);
    expect(steps.single.marks.first.points.first.dx, 80);
    expect(steps.single.marks.first.points.first.dy, 70);
  });

  for (final valid in [true, false]) {
    test('非流式 JSON ${valid ? '完整校验后播放，不补发请求' : '第二步不合法时连第一步也不播放'}', () async {
      var requests = 0;
      final source = HttpVisualLessonTransport(
        _config,
        clientFactory: () => MockClient((_) async {
          requests++;
          final second = valid
              ? _step
              : _step.replaceFirst('[200,30]', '[900,30]');
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': '$_step\n$second'},
                  'finish_reason': 'stop',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      final steps = <LessonStep>[];
      final done = source.generate('分数题').forEach(steps.add);
      if (valid) {
        await done;
        expect(steps, hasLength(2));
      } else {
        await expectLater(done, throwsFormatException);
        expect(steps, isEmpty);
      }
      expect(source.delivery, LessonDelivery.buffered);
      expect(requests, 1);
    });
  }
}
