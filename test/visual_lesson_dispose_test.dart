// 回归：页面销毁后，迟到的流事件与落笔循环不得再触碰已释放的控制器。
import 'dart:async';
import 'dart:ui' show Offset;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_board_mode.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/visual_lesson_transport.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';

class _ManualTransport implements VisualLessonTransport {
  final controller = StreamController<LessonStep>();

  @override
  LessonDelivery? get delivery => LessonDelivery.streaming;

  @override
  Stream<LessonStep> generate(String question,
          {AiBoardMode mode = AiBoardMode.explain}) =>
      controller.stream;

  @override
  void cancel() {}
}

void main() {
  testWidgets('页面销毁后迟到的流事件不再触碰控制器', (tester) async {
    saveStudioMode(StudioMode.paged);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: 'k', model: 'm'));
    final transport = _ManualTransport();
    ChalkboardHome.debugLessonTransport = (_) => transport;
    addTearDown(() async {
      ChalkboardHome.debugLessonTransport = null;
      if (!transport.controller.isClosed) await transport.controller.close();
    });
    await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.tap(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('intent-input')), '画一只猫');
    await tester.pump();
    await tester.tap(find.byKey(const Key('intent-send')));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const Key('lesson-working')), findsOneWidget);

    // 生成中途页面销毁。
    await tester.pumpWidget(const SizedBox.shrink());
    transport.controller.add((
      title: '轮廓',
      caption: '先画轮廓',
      marks: [
        (
          kind: 'line',
          color: 'white',
          points: const [Offset(40, 40), Offset(200, 40)],
          text: null,
        ),
      ],
    ));
    await transport.controller.close();
    // 让落笔循环里挂着的定时器走完：循环必须自己退出，不抛「used after disposed」。
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.takeException(), isNull);
  });
}
