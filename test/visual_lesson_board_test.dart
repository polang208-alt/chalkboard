import 'dart:async';
import 'dart:ui' show Offset;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_board_mode.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/visual_lesson_transport.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/ui/board_page.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';

/// 手动喂步骤的传输：测试可以决定什么时候到、什么时候结束。
class _ManualTransport implements VisualLessonTransport {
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

LessonStep _step(String title, String caption, List<(double, double)> line,
        {String color = 'white'}) =>
    (
      title: title,
      caption: caption,
      marks: [
        (
          kind: 'line',
          color: color,
          points: [for (final p in line) Offset(p.$1, p.$2)],
          text: null,
        ),
      ],
    );

void main() {
  Future<void> boot(WidgetTester tester) async {
    saveStudioMode(StudioMode.paged);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
  }

  BoardPage board(WidgetTester tester) =>
      tester.widget<BoardPage>(find.byType(BoardPage).first);

  List<Stroke> aiStrokes(WidgetTester tester) => board(tester)
      .engine
      .doc
      .strokes
      .where((s) => s.author == StrokeAuthor.ai)
      .toList();

  /// 打开对话 → 输入一句「画一只猫」→ 发送（自动判成画图）。
  Future<_ManualTransport> submitDraw(WidgetTester tester) async {
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: 'k', model: 'm'));
    final transport = _ManualTransport();
    ChalkboardHome.debugLessonTransport = (_) => transport;
    addTearDown(() async {
      ChalkboardHome.debugLessonTransport = null;
      if (!transport.controller.isClosed) await transport.controller.close();
    });
    await boot(tester);
    await tester.tap(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('intent-input')), '画一只猫');
    await tester.pump();
    await tester.tap(find.byKey(const Key('intent-send')));
    // 工作态字幕条带转圈，不能 pumpAndSettle（永远有帧）：按时间推进到面板退场结束。
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return transport;
  }

  Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (finder.evaluate().isNotEmpty) return;
    }
  }

  /// 等 AI 笔画数超过 [from]（落笔是逐笔的，一帧写不完）。
  Future<void> pumpUntilStrokes(WidgetTester tester, int from) async {
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (aiStrokes(tester).length > from) return;
    }
  }

  /// 写完一步：笔画已提交，再给一帧让批次结算。
  Future<int> pumpStep(WidgetTester tester, int from) async {
    await pumpUntilStrokes(tester, from);
    await tester.pump(const Duration(milliseconds: 50));
    return aiStrokes(tester).length;
  }

  testWidgets('画图流式落在当前板：字幕条跟着步骤走，每步一次撤销', (tester) async {
    final transport = await submitDraw(tester);

    // 面板已关，AI 正在等第一步；没有第二个落笔面。
    expect(find.byKey(const Key('intent-input')), findsNothing);
    expect(find.byKey(const Key('lesson-working')), findsOneWidget);
    expect(find.textContaining('正在等第一步'), findsOneWidget);
    expect(aiStrokes(tester), isEmpty);

    transport.controller.add(_step('轮廓', '先画轮廓', [(40, 40), (200, 40), (200, 160)]));
    await pumpUntil(tester, find.textContaining('先画轮廓'));
    expect(find.textContaining('第 1 步'), findsOneWidget);
    final first = await pumpStep(tester, 0);
    expect(first, greaterThan(0));

    transport.controller.add(
        _step('耳朵', '补上耳朵', [(60, 40), (80, 20), (100, 40)], color: 'yellow'));
    await transport.controller.close();
    await pumpUntil(tester, find.textContaining('AI 已画好（2 步）'));
    final both = aiStrokes(tester);
    expect(both.length, greaterThan(first));
    // 颜色跟着图元走（第二步是黄粉笔）。
    expect(both.last.style.color, const Color(0xFFEBD65A));

    // 每步一个撤销单元：撤销一次只撤掉第二步。
    await tester.tap(find.byKey(const Key('undo')));
    await tester.pumpAndSettle();
    expect(aiStrokes(tester).length, first);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('停止：立刻收笔，已落下的步骤保留', (tester) async {
    final transport = await submitDraw(tester);

    transport.controller.add(_step('轮廓', '先画轮廓', [(40, 40), (200, 40)]));
    await pumpUntil(tester, find.textContaining('先画轮廓'));
    final kept = await pumpStep(tester, 0);
    expect(kept, greaterThan(0));

    await tester.tap(find.byKey(const Key('lesson-stop')));
    await pumpUntil(tester, find.textContaining('已停止'));
    expect(find.textContaining('已停止，保留已画的 1 步'), findsOneWidget);
    expect(transport.cancelled, isTrue);
    expect(aiStrokes(tester).length, kept);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('失败：保留已经收到的步骤，并给重试', (tester) async {
    final transport = await submitDraw(tester);

    transport.controller.add(_step('轮廓', '先画轮廓', [(40, 40), (200, 40)]));
    await pumpUntil(tester, find.textContaining('先画轮廓'));
    final kept = await pumpStep(tester, 0);

    transport.controller.addError(const LessonFailure(
        LessonFailureKind.network, '与模型端点的连接中断'));
    await pumpUntil(tester, find.byKey(const Key('ai-error-notice')));
    expect(find.textContaining('AI 没有画完，已保留 1 步'), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-notice-action-retry')), findsOneWidget);
    expect(aiStrokes(tester).length, kept);
    await tester.pump(const Duration(seconds: 4));
  });
}
