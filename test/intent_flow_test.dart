import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_board_mode.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/visual_lesson_transport.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/ui/board_page.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';

/// 必然失败的画图 / 图解传输：验证失败链不落笔、只给 C 异常态。
class _FailingLessonTransport implements VisualLessonTransport {
  @override
  LessonDelivery? get delivery => LessonDelivery.streaming;

  @override
  Stream<LessonStep> generate(String question,
      {AiBoardMode mode = AiBoardMode.explain}) async* {
    throw const LessonFailure(
        LessonFailureKind.network, '与模型端点的连接中断');
  }

  @override
  void cancel() {}
}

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

  /// 单击 AI 钮 → 直接弹输入框 → 提交；弹窗必须立刻关闭，之后由 AI 自己落笔。
  Future<void> submit(WidgetTester tester, String text) async {
    await tester.tap(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('intent-input')), text);
    await tester.pump();
    await tester.tap(find.byKey(const Key('intent-mode-edit')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('intent-send')));
    await tester.pumpAndSettle();
  }

  Future<void> waitStrokes(WidgetTester tester, int from) async {
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (board(tester).engine.doc.strokes.length > from) break;
    }
    await tester.pump(const Duration(seconds: 2));
  }

  testWidgets('未配置模型：入口说明清楚，不出现输入框、不发任何请求', (tester) async {
    AiConfig.save(const AiConfig(endpoint: '', apiKey: '', model: ''));
    await boot(tester);
    await tester.tap(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();

    expect(find.textContaining('需要先在设置里配置模型'), findsOneWidget);
    expect(find.byKey(const Key('intent-secondary-去设置')), findsOneWidget);
    expect(find.byKey(const Key('intent-input')), findsNothing);
    expect(find.text('离线板书样例'), findsNothing);
    expect(board(tester).engine.doc.strokes, isEmpty);
  });

  testWidgets('键盘弹出时输入框抬到键盘上方（不被遮挡）', (tester) async {
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: '', model: 'm'));
    await boot(tester);
    await tester.tap(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();

    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();

    final field = tester.getRect(find.byKey(const Key('intent-input')));
    // 逻辑尺寸 390x844，键盘从 y=524 开始。
    expect(field.bottom, lessThanOrEqualTo(844 - 320));
    expect(field.top, greaterThanOrEqualTo(0));
    // 提交按钮也要在键盘上方，否则用户提交不了。
    final submit = tester.getRect(find.byKey(const Key('intent-send')));
    expect(submit.bottom, lessThanOrEqualTo(844 - 320));
  });

  testWidgets('提交即关弹窗 → AI 落笔 → 状态条说明 → 一次撤销', (tester) async {
    // 必然连不上的端点：验证失败链只落本地，且界面明示。
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: '', model: 'm'));
    await boot(tester);

    final before = board(tester).engine.doc.strokes.length;
    await submit(tester, '小猫和房子');

    // 弹窗已关闭：输入框不在了，也没有「落笔」按钮。
    expect(find.byKey(const Key('intent-input')), findsNothing);
    expect(find.text('落笔'), findsNothing);

    await waitStrokes(tester, before);
    expect(board(tester).engine.doc.strokes.length, greaterThan(before));

    // B 结果态：必须明示是本地兜底；细节按需展开。
    expect(find.textContaining('AI 暂时不可用，已用本地画法完成'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ai-notice-details')));
    await tester.pumpAndSettle();
    expect(find.text('AI 操作详情'), findsOneWidget);
    expect(find.text('AI 的理解'), findsOneWidget);
    expect(find.text('已完成'), findsOneWidget);
    expect(find.textContaining('画：猫'), findsWidgets);
    await tester.tap(find.byKey(const Key('ai-details-close')));
    await tester.pumpAndSettle();
    // B 结果态短时停留后自动消失。
    await tester.pump(const Duration(seconds: 3));
    expect(find.byKey(const Key('ai-result-notice')), findsNothing);

    // 整轮 AI 编辑进普通撤销栈：工具坞撤销一次就撤掉整轮（不再有「撤销 AI 修改」入口）。
    expect(find.text('撤销 AI 修改'), findsNothing);
    await tester.tap(find.byKey(const Key('undo')));
    await tester.pumpAndSettle();
    expect(board(tester).engine.doc.strokes.length, before);
    // 重做一次，整轮回来。
    await tester.tap(find.byKey(const Key('redo')));
    await tester.pumpAndSettle();
    expect(board(tester).engine.doc.strokes.length, greaterThan(before));
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('点状态条取消：规划中放弃 / 落笔中停笔，都不再继续写', (tester) async {
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: '', model: 'm'));
    await boot(tester);

    await tester.tap(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('intent-input')), '房子');
    await tester.pump();
    await tester.tap(find.byKey(const Key('intent-mode-edit')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('intent-send')));
    await tester.pump();

    // 规划/落笔期间 A 工作态可取消（延迟 350ms 出现，避免快请求闪烁）。
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('ai-working-notice')), findsOneWidget);
    expect(find.textContaining('AI 正在看画布'), findsOneWidget);
    final cancel = find.byKey(const Key('intent-cancel'));
    expect(cancel.evaluate(), isNotEmpty);
    await tester.tap(cancel);
    await tester.pumpAndSettle();

    // 收尾必须说清是取消还是停笔（取决于点在哪一阶段）。
    expect(
      find.byWidgetPredicate((w) =>
          w is Text &&
          (w.data?.contains('已取消') == true || w.data?.contains('停笔') == true)),
      findsWidgets,
    );

    // 取消后不再继续写：再等一会儿笔画数不再增长。
    final after = board(tester).engine.doc.strokes.length;
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(board(tester).engine.doc.strokes.length, after);
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('AI 不可用 + 续写类需求：明说需要模型，不拿物体库顶替', (tester) async {
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: '', model: 'm'));
    await boot(tester);
    final before = board(tester).engine.doc.strokes.length;

    await submit(tester, '把这段续写下去');
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (find.textContaining('需要先配置模型').evaluate().isNotEmpty) break;
    }
    await tester.pumpAndSettle();

    // 说清是「续写」需要模型读板面——而不是「换个词试试」。
    expect(find.byKey(const Key('ai-error-notice')), findsOneWidget);
    expect(find.textContaining('需要先配置模型'), findsOneWidget);
    // C 异常态不自动消失。
    await tester.pump(const Duration(seconds: 3));
    expect(find.byKey(const Key('ai-error-notice')), findsOneWidget);
    // 且一个笔画都不许画。
    expect(board(tester).engine.doc.strokes.length, before);
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('落笔避开已有笔迹：用户画 + 上一次 AI 画都不被压住', (tester) async {
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: '', model: 'm'));
    await boot(tester);

    // 用户先在板子中间画一大团。
    final g = await tester.startGesture(const Offset(120, 300));
    for (var i = 0; i < 8; i++) {
      await g.moveBy(const Offset(18, 12));
      await tester.pump();
    }
    await g.up();
    await tester.pump();

    final doc = board(tester).engine.doc;
    final userCount = doc.strokes.length;
    expect(userCount, greaterThan(0));

    await submit(tester, '房子');
    await waitStrokes(tester, userCount);
    final firstAi = doc.strokes.skip(userCount).toList();
    expect(firstAi, isNotEmpty);

    for (final s in firstAi) {
      final b = BoardDocument.strokeBounds(s);
      for (var i = 0; i < userCount; i++) {
        final ub = BoardDocument.strokeBounds(doc.strokes[i]);
        expect(b.inflate(-2).overlaps(ub.inflate(-2)), isFalse,
            reason: 'AI 笔迹压到了用户笔迹');
      }
    }

    await submit(tester, '树');
    await waitStrokes(tester, userCount + firstAi.length);
    final secondAi = doc.strokes.skip(userCount + firstAi.length).toList();
    expect(secondAi, isNotEmpty);

    for (final s in secondAi) {
      final b = BoardDocument.strokeBounds(s);
      for (final prev in firstAi) {
        expect(
            b
                .inflate(-2)
                .overlaps(BoardDocument.strokeBounds(prev).inflate(-2)),
            isFalse,
            reason: '第二次 AI 绘画叠在第一次上面');
      }
    }
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('单击 AI：打开统一对话和可改的模式标签', (tester) async {
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: '', model: 'm'));
    await boot(tester);

    await tester.tap(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('intent-input')), findsOneWidget);
    expect(find.text('AI 对话'), findsOneWidget);
    expect(find.text('AI 助理'), findsNothing);
    expect(find.text('粗稿整理'), findsNothing);
    expect(find.text('粗稿美化'), findsNothing);
    expect(find.text('撤销 AI 修改'), findsNothing);
  });

  testWidgets('含糊指令不会提交；明确画图走当前板（只发文字），失败不动板面', (tester) async {
    AiConfig.save(const AiConfig(endpoint: 'http://127.0.0.1:9/v1', apiKey: '', model: 'm'));
    ChalkboardHome.debugLessonTransport = (_) => _FailingLessonTransport();
    addTearDown(() => ChalkboardHome.debugLessonTransport = null);
    await boot(tester);
    final doc = board(tester).engine.doc;
    final original = doc.revision;
    await tester.tap(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('intent-input'));
    final send = find.byKey(const Key('intent-send'));
    await tester.enterText(field, '解释这一步');
    await tester.pump();
    expect(find.textContaining('还不确定要怎么处理'), findsOneWidget);
    await tester.tap(send);
    await tester.pumpAndSettle();
    // 含糊指令不提交：面板还在，没有任何运行态。
    expect(find.byKey(const Key('intent-input')), findsOneWidget);
    expect(find.byKey(const Key('lesson-working')), findsNothing);
    expect(find.byKey(const Key('ai-working-notice')), findsNothing);

    await tester.enterText(field, '画一只猫');
    await tester.pump();
    expect(find.textContaining('画图｜只发送文字'), findsOneWidget);
    await tester.tap(find.byKey(const Key('intent-mode-explain')));
    await tester.pump();
    expect(find.textContaining('图解｜只发送文字'), findsOneWidget);
    await tester.tap(find.byKey(const Key('intent-mode-auto')));
    await tester.pump();
    await tester.tap(send);
    await tester.pumpAndSettle();
    // 面板关闭；端点连不上 → C 异常态，一个笔画都不许画。
    expect(find.byKey(const Key('intent-input')), findsNothing);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (find.byKey(const Key('ai-error-notice')).evaluate().isNotEmpty) break;
    }
    expect(find.byKey(const Key('ai-error-notice')), findsOneWidget);
    expect(doc.revision, original);
    // 关闭钮命中区 44pt + 读屏标签；点边缘也能关掉错误卡。
    final close = find.byKey(const Key('ai-notice-close'));
    expect(tester.getSize(close).width, greaterThanOrEqualTo(44));
    expect(tester.getSize(close).height, greaterThanOrEqualTo(44));
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('关闭提示'), findsOneWidget);
    semantics.dispose();
    final closeRect = tester.getRect(close);
    await tester.tapAt(closeRect.topLeft + const Offset(2, 2));
    await tester.pump();
    expect(find.byKey(const Key('ai-error-notice')), findsNothing);
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('长按 AI：智能完善（非空板 + 模型不可用 → 明说需要模型，不落笔）', (tester) async {
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: '', model: 'm'));
    await boot(tester);

    // 板上有用户笔迹 → 不是空板，不走本地场景兜底。
    final g = await tester.startGesture(const Offset(120, 300));
    await g.moveBy(const Offset(40, 20));
    await tester.pump();
    await g.up();
    await tester.pump();
    final doc = board(tester).engine.doc;
    expect(doc.strokes.length, 1);

    await tester.longPress(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();
    // 长按是快捷方式：直接执行，不弹面板。
    expect(find.byKey(const Key('intent-input')), findsNothing);
    expect(find.textContaining('会发送板面截图'), findsNothing);
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (find.textContaining('需要先配置模型').evaluate().isNotEmpty) break;
    }
    expect(find.textContaining('智能完善'), findsWidgets,
        reason: '状态条要说明这是长按的智能完善');
    expect(find.textContaining('需要先配置模型'), findsOneWidget);
    expect(doc.strokes.length, 1, reason: '没有模型就不许落笔');
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('面板里的「完善当前板」：显式动作，与长按同效', (tester) async {
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: '', model: 'm'));
    await boot(tester);

    // 非空板 + 模型不可用 → 明说需要模型，不落笔。
    final g = await tester.startGesture(const Offset(120, 300));
    await g.moveBy(const Offset(40, 20));
    await tester.pump();
    await g.up();
    await tester.pump();
    final doc = board(tester).engine.doc;
    expect(doc.strokes.length, 1);

    await tester.tap(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('intent-suggest-enhance')));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // 面板关闭，直接进入智能完善（不预选、不等二次确认）。
    expect(find.byKey(const Key('intent-input')), findsNothing);
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (find.textContaining('需要先配置模型').evaluate().isNotEmpty) break;
    }
    expect(find.textContaining('智能完善'), findsWidgets);
    expect(find.textContaining('需要先配置模型'), findsOneWidget);
    expect(doc.strokes.length, 1, reason: '没有模型就不许落笔');
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('长按守卫：画布有进行中的笔画时不触发', (tester) async {
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: '', model: 'm'));
    await boot(tester);

    final writing = await tester.startGesture(const Offset(120, 300));
    await writing.moveBy(const Offset(30, 10));
    await tester.pump();
    expect(board(tester).engine.doc.hasActive, isTrue);

    await tester.longPress(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();
    expect(find.textContaining('正在看板面'), findsNothing);
    expect(find.textContaining('需要先配置模型'), findsNothing);

    await writing.up();
    await tester.pump();
    expect(board(tester).engine.doc.strokes.length, 1, reason: '只有用户自己那一笔');
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('空板长按：随机发挥（场景绘画本地兜底 / 文字+配图需要模型）', (tester) async {
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: '', model: 'm'));
    await boot(tester);
    final doc = board(tester).engine.doc;
    expect(doc.strokes, isEmpty);

    await tester.longPress(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (doc.strokes.isNotEmpty ||
          find.textContaining('需要先配置模型').evaluate().isNotEmpty) {
        break;
      }
    }
    await tester.pump(const Duration(seconds: 2));
    final drew = doc.strokes.isNotEmpty;
    final needsModel = find.textContaining('需要先配置模型').evaluate().isNotEmpty;
    expect(drew || needsModel, isTrue, reason: '空板长按必须给出结果');
    if (!drew) expect(needsModel, isTrue, reason: '没画就必须明说需要模型');
    await tester.pump(const Duration(seconds: 31));
  });
}
