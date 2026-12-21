import 'dart:convert';
import 'dart:ui' show Rect;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/agent_roles.dart';
import 'package:chalkboard_mvp/ai/ai_board_mode.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
import 'package:chalkboard_mvp/ai/intent_transport.dart';
import 'package:chalkboard_mvp/ai/jev_router.dart';
import 'package:chalkboard_mvp/ai/tool_transport.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';

class _ScriptedToolTransport implements ToolTransport {
  _ScriptedToolTransport(this.turns);
  final List<ToolTurn> turns;
  final sent = <List<Map<String, dynamic>>>[];
  int _i = 0;

  @override
  Future<ToolTurn> turn(List<Map<String, dynamic>> messages) async {
    sent.add([for (final m in messages) Map<String, dynamic>.from(m)]);
    return turns[_i < turns.length ? _i++ : turns.length - 1];
  }

  @override
  void cancel() {}
}

class _UnsupportedToolTransport implements ToolTransport {
  @override
  Future<ToolTurn> turn(List<Map<String, dynamic>> messages) async =>
      throw const ToolUnsupported('tools is not supported');

  @override
  void cancel() {}
}

class _ScriptedIntentTransport implements IntentTransport {
  final requests = <IntentRequest>[];

  @override
  Future<IntentPlan> planFor(IntentRequest request) async {
    requests.add(request);
    return const IntentPlan(
      goal: IntentGoal.writeText,
      understanding: '写一句',
      note: '',
      actions: [
        IntentAction(
          kind: IntentKind.write,
          text: '春眠不觉晓',
          rect: Rect.fromLTWH(200, 420, 160, 40),
        ),
      ],
    );
  }

  @override
  void cancel() {}
}

ToolTurn _turn(List<ToolCall> calls, {String content = ''}) => ToolTurn(
      content: content,
      calls: calls,
      message: {
        'role': 'assistant',
        'content': content,
        if (calls.isNotEmpty)
          'tool_calls': [
            for (final c in calls)
              {
                'id': c.id,
                'type': 'function',
                'function': {'name': c.name, 'arguments': c.arguments},
              },
          ],
      },
    );

ToolTurn _write(String text) => _turn([
      ToolCall(
        id: 'a',
        name: 'write',
        arguments: jsonEncode({'text': text, 'rect': [60, 200, 220, 50]}),
      ),
    ]);

ToolTurn _drawCat() => _turn([
      ToolCall(
        id: 'a',
        name: 'draw_svg',
        arguments: jsonEncode({
          'svg': 'M 10 90 L 50 10 L 90 90 Z',
          'rect': [60, 200, 160, 120],
          'label': '猫',
        }),
      ),
    ]);

/// 本地规则认不出这句话该走哪种类型（不点类型就发不出去）。
const _ambiguous = '把春天的感觉写出来';

void main() {
  Future<void> boot(WidgetTester tester) async {
    saveStudioMode(StudioMode.paged);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: 'k', model: 'm'));
    await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
  }

  void useTools(ToolTransport transport) {
    ChalkboardHome.debugToolTransport = (_) => transport;
    addTearDown(() => ChalkboardHome.debugToolTransport = null);
  }

  void useJev(JevRoute? Function(String text) route) {
    ChalkboardHome.debugJevRoute = route;
    addTearDown(() => ChalkboardHome.debugJevRoute = null);
  }

  Future<void> openDialog(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();
  }

  Future<void> closeSheet(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// 输入一句 → 等预判（停顿 400ms）→ 发送；类型停在「自动」。
  Future<void> submitAuto(WidgetTester tester, String text) async {
    await openDialog(tester);
    await tester.enterText(find.byKey(const Key('intent-input')), text);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
    await tester.tap(find.byKey(const Key('intent-send')));
    await closeSheet(tester);
  }

  /// 输入一句 → 手动选「当前板」→ 发送。
  Future<void> submitEdit(WidgetTester tester, String text) async {
    await openDialog(tester);
    await tester.enterText(find.byKey(const Key('intent-input')), text);
    await tester.pump();
    await tester.tap(find.byKey(const Key('intent-mode-edit')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('intent-send')));
    await closeSheet(tester);
  }

  Future<void> waitSent(
      WidgetTester tester, _ScriptedToolTransport transport) async {
    for (var i = 0; i < 100 && transport.sent.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// 等这一轮收尾（结果态出现），再让提示定时器走完。
  Future<void> finish(WidgetTester tester) async {
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.byKey(const Key('ai-result-notice')).evaluate().isNotEmpty) break;
    }
    await tester.pump(const Duration(seconds: 31));
  }

  String systemOf(_ScriptedToolTransport t) =>
      t.sent.first.first['content'] as String;

  Object? userOf(_ScriptedToolTransport t) => t.sent.first.last['content'];

  testWidgets('自动 + 预判：当前板但「不涉及板上内容」→ 只发这句话，角色用 JEV 的',
      (tester) async {
    final transport = _ScriptedToolTransport([
      _write('春眠不觉晓'),
      _turn([], content: '写好了'),
    ]);
    final asked = <String>[];
    useTools(transport);
    useJev((text) {
      asked.add(text);
      return const JevRoute(
        mode: AiBoardMode.edit,
        role: AgentRole.writer,
        needsBoard: false,
        modeConfidence: 0.9,
        roleConfidence: 0.9,
      );
    });
    await boot(tester);
    await openDialog(tester);

    await tester.enterText(find.byKey(const Key('intent-input')), _ambiguous);
    await tester.pump();
    // 预判回来之前：本地规则认不出，发不出去。
    expect(find.textContaining('还不确定要怎么处理'), findsOneWidget);
    // 停顿后预判回来：按「当前板」处理，但这句话不涉及板上内容。
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
    expect(find.textContaining('只发送这句话'), findsOneWidget);
    expect(find.textContaining('会发送板面截图'), findsNothing);

    await tester.tap(find.byKey(const Key('intent-send')));
    await closeSheet(tester);
    await waitSent(tester, transport);

    expect(asked, contains(_ambiguous));
    expect(systemOf(transport), contains('你的角色：写手'));
    final user = userOf(transport);
    expect(user, isA<String>(), reason: '不带截图：用户内容就是纯文本');
    expect(user as String, contains(_ambiguous));
    expect(user, isNot(contains('板面快照')));
    expect(user, isNot(contains('板面空白')));
    await finish(tester);
  });

  testWidgets('手动选「当前板」：预判说不涉及板上内容也照发板面', (tester) async {
    final transport = _ScriptedToolTransport([
      _write('春眠不觉晓'),
      _turn([], content: '写好了'),
    ]);
    useTools(transport);
    useJev((_) => const JevRoute(
          mode: AiBoardMode.edit,
          role: AgentRole.writer,
          needsBoard: false,
          modeConfidence: 0.9,
          roleConfidence: 0.9,
        ));
    await boot(tester);

    await submitEdit(tester, _ambiguous);
    await waitSent(tester, transport);

    expect(systemOf(transport), contains('你的角色：写手'));
    // 测试环境里截不到图（"本次没有截图"），但板面摘要一定带上。
    final user = userOf(transport);
    expect(user, isA<String>());
    expect(user as String, contains(_ambiguous));
    expect(user, contains('板面快照'));
    expect(user, contains('板面空白'));
    await finish(tester);
  });

  testWidgets('JEV 角色拿不准 → 全能（不再用本地关键词）', (tester) async {
    final transport = _ScriptedToolTransport([
      _drawCat(),
      _turn([], content: '画好了'),
    ]);
    useTools(transport);
    useJev((_) => const JevRoute(
          mode: AiBoardMode.edit,
          role: null,
          needsBoard: true,
          modeConfidence: 0.9,
          roleConfidence: 0.3,
        ));
    await boot(tester);

    // 本地规则会把这句判成「画师」；JEV 拿不准时按用户定的规则走全能。
    await submitEdit(tester, '画只猫');
    await waitSent(tester, transport);

    expect(systemOf(transport), isNot(contains('你的角色')));
    expect(userOf(transport), isA<String>());
    expect(userOf(transport) as String, contains('板面快照'));
    await finish(tester);
  });

  testWidgets('JEV 没有结论（未配置 / 失败）：角色仍按本地规则', (tester) async {
    final transport = _ScriptedToolTransport([
      _drawCat(),
      _turn([], content: '画好了'),
    ]);
    useTools(transport);
    useJev((_) => null);
    await boot(tester);

    await submitEdit(tester, '画只猫');
    await waitSent(tester, transport);

    expect(systemOf(transport), contains('你的角色：画师'));
    await finish(tester);
  });

  testWidgets('工具通道不支持：不涉及板上内容时 JSON 计划也不带板面', (tester) async {
    final intent = _ScriptedIntentTransport();
    ChalkboardHome.debugToolTransport = (_) => _UnsupportedToolTransport();
    ChalkboardHome.debugIntentTransport = (_) => intent;
    addTearDown(() {
      ChalkboardHome.debugToolTransport = null;
      ChalkboardHome.debugIntentTransport = null;
    });
    useJev((_) => const JevRoute(
          mode: AiBoardMode.edit,
          role: AgentRole.writer,
          needsBoard: false,
          modeConfidence: 0.9,
          roleConfidence: 0.9,
        ));
    await boot(tester);

    await submitAuto(tester, _ambiguous);
    for (var i = 0; i < 100 && intent.requests.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(intent.requests, isNotEmpty);
    final req = intent.requests.first;
    expect(req.image, isNull);
    expect(req.board, isNull);
    expect(req.projectSummary, isNull);
    expect(req.structure, contains('不带板面信息'));
    expect(req.userText, _ambiguous);
    await finish(tester);
  });

  testWidgets('预判没有结论：显示仍按本地规则', (tester) async {
    useJev((_) => null);
    await boot(tester);
    await openDialog(tester);

    await tester.enterText(find.byKey(const Key('intent-input')), '画一只猫');
    await tester.pump();
    expect(find.textContaining('画图｜只发送文字'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
    expect(find.textContaining('画图｜只发送文字'), findsOneWidget);
    // 没点类型就关掉面板：不留任何定时器。
    await tester.tap(find.byKey(const Key('intent-close')));
    await closeSheet(tester);
    await tester.pump(const Duration(seconds: 2));
  });
}
