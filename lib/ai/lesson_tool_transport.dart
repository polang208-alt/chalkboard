import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'ai_board_mode.dart';
import 'board_skill.dart';
import 'composition_presets.dart';
import 'intent_transport.dart' show IntentCancelled;
import 'tool_transport.dart';
import 'visual_lesson_transport.dart';

/// 板书在工具模式下的系统提示：只发文字、不带截图，每完成一步调用一次
/// [lessonStepToolType] 工具。
String lessonToolSystemPrompt(AiBoardMode mode) {
  final role = mode == AiBoardMode.draw ? '你是中文粉笔画师。' : '你是中文板书老师。';
  final goal = mode == AiBoardMode.draw
      ? '按用户要求用 1 到 4 步画一幅辨识度高的简笔画：先轮廓，再关键特征，'
          '最后按需补色或用线条强调；用 ellipse 和 curve 表现曲线。'
      : '用 2 到 4 个简短步骤讲清「为什么」：每步一句说明，只添加必要的图元，'
          '不重复画已有线条；不要猜缺失条件，核对分格、数量、边长和面积。';
  return '$role$goal\n'
      '$kCanvasIsBlackboardRule\n'
      '每完成一步就调用一次 $lessonStepToolType 工具（title、caption、marks），'
      '一轮里可以连续调用多步；全部做完后不再调用工具，用一句话说明你做了什么。\n'
      '$lessonBoardRules\n'
      'marks 的坐标都在同一张 360×260 的板上；后续步骤只追加新笔迹，不重复描旧图。\n';
}

class _Event {
  const _Event.step(this.step) : error = null, done = false;
  const _Event.done() : step = null, error = null, done = true;
  const _Event.failure(this.error) : step = null, done = false;

  final LessonStep? step;
  final Object? error;
  final bool done;
}

/// 兼容适配器：把「JSON Lines 板书流」翻译成 `lesson_step` 工具调用，
/// 让画图 / 图解也走同一个 agent 循环（预算、暂停、停止、撤销单元、字幕）。
///
/// 一轮回复 = 流里的下一步；流正常结束 = 一轮没有工具调用的回复；流失败 = 抛错
/// （已经执行过的步骤保留）。
class LessonStepsToolTransport implements ToolTransport {
  LessonStepsToolTransport(
    this._source, {
    required this.question,
    required this.mode,
  });

  final VisualLessonTransport _source;
  final String question;
  final AiBoardMode mode;

  final _events = Queue<_Event>();
  Completer<void>? _wake;
  StreamSubscription<LessonStep>? _subscription;
  bool _started = false;
  bool _cancelled = false;
  int _steps = 0;

  @override
  Future<ToolTurn> turn(List<Map<String, dynamic>> messages) async {
    if (_cancelled) throw const IntentCancelled();
    if (!_started) {
      _started = true;
      _subscription = _source.generate(question, mode: mode).listen(
            (step) => _push(_Event.step(step)),
            onDone: () => _push(const _Event.done()),
            onError: (Object error) => _push(_Event.failure(error)),
            cancelOnError: true,
          );
    }
    while (true) {
      if (_cancelled) throw const IntentCancelled();
      if (_events.isEmpty) {
        final wake = _wake = Completer<void>();
        await wake.future;
        continue;
      }
      final event = _events.removeFirst();
      if (event.done) return _textTurn('板书完成');
      if (event.error != null) throw event.error!;
      return _stepTurn(event.step!);
    }
  }

  @override
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _source.cancel();
    unawaited(_subscription?.cancel());
    _wake?.complete();
  }

  void _push(_Event event) {
    _events.add(event);
    final wake = _wake;
    _wake = null;
    if (wake != null && !wake.isCompleted) wake.complete();
  }

  ToolTurn _stepTurn(LessonStep step) {
    final id = 'lesson_${++_steps}';
    final args = jsonEncode({
      'title': step.title,
      'caption': step.caption,
      'marks': [
        for (final m in step.marks)
          {
            'kind': m.kind,
            'color': m.color,
            'points': [
              for (final p in m.points) [p.dx, p.dy],
            ],
            if (m.text != null) 'text': m.text,
          },
      ],
    });
    return ToolTurn(
      content: '',
      calls: [ToolCall(id: id, name: lessonStepToolType, arguments: args)],
      message: {
        'role': 'assistant',
        'content': '',
        'tool_calls': [
          {
            'id': id,
            'type': 'function',
            'function': {'name': lessonStepToolType, 'arguments': args},
          },
        ],
      },
      finishReason: 'tool_calls',
    );
  }

  ToolTurn _textTurn(String text) => ToolTurn(
        content: text,
        calls: const [],
        message: {'role': 'assistant', 'content': text},
        finishReason: 'stop',
      );
}
