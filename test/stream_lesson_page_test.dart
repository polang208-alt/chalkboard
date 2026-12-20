import 'dart:async';

import 'package:chalkboard_mvp/ai/ai_board_mode.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;
import 'package:chalkboard_mvp/ai/visual_lesson_transport.dart';
import 'package:chalkboard_mvp/ui/experiments/lesson_board.dart';
import 'package:chalkboard_mvp/ui/experiments/stream_lesson_board.dart';
import 'package:chalkboard_mvp/ui/pages/stream_lesson_page.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _start = Key('stream-lesson-start');
const _toggle = Key('stream-lesson-toggle');
const _next = Key('stream-lesson-next');
const _previous = Key('stream-lesson-previous');

class _Source implements VisualLessonTransport {
  final input = StreamController<LessonStep>();
  bool cancelled = false;

  @override
  LessonDelivery? get delivery => LessonDelivery.streaming;

  @override
  Stream<LessonStep> generate(
    String question, {
    AiBoardMode mode = AiBoardMode.explain,
  }) {
    expect(question, visualLessonExample);
    expect(mode, AiBoardMode.explain);
    return input.stream;
  }

  @override
  void cancel() {
    cancelled = true;
    if (!input.isClosed) unawaited(input.close());
  }
}

LessonStep _step(String title) => (
  title: title,
  caption: '沿着格线看面积。',
  marks: [
    (
      kind: 'line',
      color: 'white',
      points: const [Offset(28, 30), Offset(140, 30)],
      text: null,
    ),
  ],
);

Future<void> _launch(
  WidgetTester tester,
  _Source source, {
  bool reduceMotion = false,
}) async {
  tester.view.physicalSize = const Size(1024, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    CupertinoApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: child!,
      ),
      home: StreamLessonPage(transportFactory: (_) => source),
    ),
  );
  await tester.tap(find.byKey(_start));
  await tester.pump();
}

StreamLessonPainter _painter(WidgetTester tester) =>
    tester.widget<LessonBoard>(find.byType(LessonBoard)).painter
        as StreamLessonPainter;

void main() {
  setUp(
    () => AiConfig.save(
      const AiConfig(
        endpoint: 'https://example.test/v1',
        apiKey: '',
        model: 'm',
      ),
    ),
  );
  tearDown(() => kv.write('chalkboard_ai_config', ''));

  testWidgets('未收齐时第一步已经落笔，停顿后下一步续上', (tester) async {
    final source = _Source();
    await _launch(tester, source);
    expect(find.text('正在等第一步…'), findsOneWidget);
    source.input.add(_step('画出整体'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('第 1 步 · 画出整体'), findsOneWidget);
    expect(_painter(tester).progress.value, inExclusiveRange(0, 1));
    expect(source.input.isClosed, isFalse);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('正在等下一步…'), findsOneWidget);
    expect(_painter(tester).progress.value, 1);
    source.input.add(_step('分成六格'));
    await tester.pump();
    await tester.pump();
    expect(find.text('第 2 步 · 分成六格'), findsOneWidget);
    expect(_painter(tester).drawings, hasLength(2));
    unawaited(source.input.close());
    await tester.pump();
    await tester.pump();
    expect(find.text('已收齐 2 步'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('暂停只停落笔；停止生成后保留已收步骤且不显示结论', (tester) async {
    final source = _Source();
    await _launch(tester, source);
    source.input.add(_step('画出整体'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.tap(find.byKey(_toggle));
    await tester.pump();
    final paused = _painter(tester).progress.value;
    source.input.add(_step('分成六格'));
    await tester.pump(const Duration(seconds: 4));
    expect(_painter(tester).progress.value, paused);
    expect(_painter(tester).drawings, hasLength(1));
    expect(source.cancelled, isFalse);
    await tester.tap(find.byKey(_start));
    await tester.pump();
    expect(source.cancelled, isTrue);
    expect(find.text('直接看结论'), findsNothing);
    await tester.tap(find.byKey(_next));
    await tester.pump();
    expect(find.text('第 2 步 · 分成六格'), findsOneWidget);
    await tester.tap(find.byKey(_previous));
    await tester.pump();
    expect(_painter(tester).drawings, hasLength(1));
    expect(_painter(tester).progress.value, 1);
  });

  testWidgets('减少动态效果时逐步查看；流异常保留前一步', (tester) async {
    final source = _Source();
    await _launch(tester, source, reduceMotion: true);
    source.input.add(_step('画出整体'));
    source.input.addError(const FormatException('讲解中断'));
    await tester.pumpAndSettle();
    expect(find.text('已保留 1 步。讲解中断'), findsOneWidget);
    expect(find.text('第 1 步 · 画出整体'), findsOneWidget);
    expect(_painter(tester).progress.value, 1);
    expect(find.text('暂停'), findsNothing);
  });
}
