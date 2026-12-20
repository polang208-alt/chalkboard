import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
import 'package:chalkboard_mvp/ai/intent_transport.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/ui/board_page.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';

/// 脚本化意图通道：按顺序返回计划，并记下每次请求。
class _ScriptedTransport implements IntentTransport {
  _ScriptedTransport(this.plans);

  final List<IntentPlan> plans;
  final requests = <IntentRequest>[];
  int _i = 0;

  @override
  Future<IntentPlan> planFor(IntentRequest request) async {
    requests.add(request);
    return plans[_i < plans.length ? _i++ : plans.length - 1];
  }

  @override
  void cancel() {}
}

const _nothing = IntentPlan(
  goal: IntentGoal.enhance,
  understanding: '看过了',
  note: '板面已经很完整',
  actions: [],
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

  /// 板上一只「小猫」（一笔），剩下大片空白。
  Future<BoardDocument> drawKitten(WidgetTester tester) async {
    final g = await tester.startGesture(const Offset(120, 300));
    await g.moveBy(const Offset(40, 20));
    await tester.pump();
    await g.up();
    await tester.pump();
    final doc = board(tester).engine.doc;
    expect(doc.strokes.length, 1);
    return doc;
  }

  Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (finder.evaluate().isNotEmpty) return;
    }
  }

  Future<_ScriptedTransport> enhance(
      WidgetTester tester, List<IntentPlan> plans) async {
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: '', model: 'm'));
    final transport = _ScriptedTransport(plans);
    ChalkboardHome.debugIntentTransport = (_) => transport;
    addTearDown(() => ChalkboardHome.debugIntentTransport = null);
    await boot(tester);
    await drawKitten(tester);
    await tester.longPress(find.byKey(const Key('ai-fab')));
    return transport;
  }

  testWidgets('长按完善：模型什么都不做 → 结果态「已经很完善」，不是报错', (tester) async {
    final transport = await enhance(tester, const [_nothing]);

    await pumpUntil(tester, find.byKey(const Key('ai-result-notice')));
    expect(find.textContaining('AI 认为当前板面已经很完善'), findsOneWidget);
    expect(find.byKey(const Key('ai-error-notice')), findsNothing);
    expect(board(tester).engine.doc.strokes.length, 1);
    // 板面还有大片空白：追问过一次（硬上限 1 次），仍然不做就算了。
    expect(transport.requests, hasLength(2));
    expect(transport.requests.first.enhance, isTrue);
    expect(transport.requests.first.structure, contains('板面空白约'));
    expect(transport.requests.last.stepFeedback, contains('空白'));
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('长按完善：首轮空动作 + 板面有空白 → 追问一次，补上内容', (tester) async {
    final transport = await enhance(tester, const [
      _nothing,
      IntentPlan(
        goal: IntentGoal.enhance,
        understanding: '给小猫加一句说明',
        note: '',
        readback: '小猫',
        actions: [
          IntentAction(
            kind: IntentKind.write,
            text: '小猫',
            rect: ui.Rect.fromLTWH(200, 420, 120, 40),
          ),
        ],
      ),
    ]);

    await pumpUntil(tester, find.byKey(const Key('ai-result-notice')));
    expect(transport.requests, hasLength(2));
    final ai = board(tester)
        .engine
        .doc
        .strokes
        .where((s) => s.author == StrokeAuthor.ai)
        .toList();
    expect(ai, isNotEmpty, reason: '追问后给出的内容必须真的落笔');
    expect(find.textContaining('已完善'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });
}
