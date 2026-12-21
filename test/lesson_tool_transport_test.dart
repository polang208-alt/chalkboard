import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_board_mode.dart';
import 'package:chalkboard_mvp/ai/board_skill.dart';
import 'package:chalkboard_mvp/ai/intent_transport.dart' show IntentCancelled;
import 'package:chalkboard_mvp/ai/lesson_tool_transport.dart';
import 'package:chalkboard_mvp/ai/visual_lesson_transport.dart';

class _ManualSource implements VisualLessonTransport {
  final controller = StreamController<LessonStep>();
  bool cancelled = false;

  @override
  LessonDelivery? get delivery => LessonDelivery.streaming;

  @override
  Stream<LessonStep> generate(String question,
          {AiBoardMode mode = AiBoardMode.explain}) =>
      controller.stream;

  @override
  void cancel() {
    cancelled = true;
  }
}

LessonStep _step(String title, {String? label}) => (
      title: title,
      caption: '说明：$title',
      marks: [
        (
          kind: 'line',
          color: 'yellow',
          points: const [Offset(40, 40), Offset(200, 40), Offset(200, 160)],
          text: null,
        ),
        if (label != null)
          (
            kind: 'label',
            color: 'white',
            points: const [Offset(120, 120)],
            text: label,
          ),
      ],
    );

void main() {
  test('工具模式提示：只发文字，每步调用一次 lesson_step', () {
    final s = lessonToolSystemPrompt(AiBoardMode.explain);
    expect(s, contains(lessonStepToolType));
    expect(s, contains('title、caption、marks'));
    expect(s, contains('360×260'));
    expect(lessonToolSystemPrompt(AiBoardMode.draw), contains('简笔画'));
  });

  test('适配器：每一步变成一次 lesson_step 工具调用，参数能原样再解析', () async {
    final source = _ManualSource();
    final adapter = LessonStepsToolTransport(source,
        question: '为什么', mode: AiBoardMode.explain);
    const messages = [
      {'role': 'user', 'content': '为什么'},
    ];

    final first = adapter.turn(messages);
    source.controller.add(_step('第一步', label: '底'));
    final turn1 = await first;
    expect(turn1.calls, hasLength(1));
    expect(turn1.calls.single.name, lessonStepToolType);
    expect(turn1.calls.single.id, 'lesson_1');
    expect(turn1.message['tool_calls'], isA<List>());

    final step = parseLessonStepData(
        jsonDecode(turn1.calls.single.arguments) as Map<String, dynamic>);
    expect(step.title, '第一步');
    expect(step.caption, '说明：第一步');
    expect(step.marks, hasLength(2));
    expect(step.marks.last.kind, 'label');
    expect(step.marks.last.text, '底');
    expect(step.marks.first.color, 'yellow');

    final second = adapter.turn(messages);
    source.controller.add(_step('第二步'));
    final turn2 = await second;
    expect(turn2.calls.single.id, 'lesson_2');

    final third = adapter.turn(messages);
    await source.controller.close();
    final turn3 = await third;
    expect(turn3.hasCalls, isFalse);
    expect(turn3.content, '板书完成');
  });

  test('适配器：流失败时抛错；取消后不再返回', () async {
    final source = _ManualSource();
    final adapter = LessonStepsToolTransport(source,
        question: '为什么', mode: AiBoardMode.explain);
    final pending = adapter.turn(const []);
    source.controller.addError(
        const LessonFailure(LessonFailureKind.network, '连接中断'));
    await expectLater(pending, throwsA(isA<LessonFailure>()));

    final again = adapter.turn(const []);
    adapter.cancel();
    expect(source.cancelled, isTrue);
    await expectLater(again, throwsA(isA<IntentCancelled>()));
    await expectLater(adapter.turn(const []), throwsA(isA<IntentCancelled>()));
    await source.controller.close();
  });
}
