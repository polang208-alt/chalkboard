import 'dart:convert';
import 'dart:ui' show Rect;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
import 'package:chalkboard_mvp/ai/intent_transport.dart';
import 'package:chalkboard_mvp/ai/tool_transport.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/ui/board_page.dart';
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

/// 前两轮参数不合法（一笔没落）→ 连续无进展 → 异常卡；之后恢复正常。
class _FlakyToolTransport implements ToolTransport {
  final sent = <List<Map<String, dynamic>>>[];
  int calls = 0;

  @override
  Future<ToolTurn> turn(List<Map<String, dynamic>> messages) async {
    sent.add([for (final m in messages) Map<String, dynamic>.from(m)]);
    calls++;
    if (calls <= 2) {
      return _turn([
        ToolCall(id: 'bad', name: 'write', arguments: jsonEncode({'text': '小猫'})),
      ]);
    }
    if (calls == 3) {
      return _turn([
        ToolCall(
          id: 'ok',
          name: 'write',
          arguments: jsonEncode({'text': '小猫', 'rect': [60, 200, 160, 50]}),
        ),
      ]);
    }
    return _turn([], content: '写好了');
  }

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
          text: '小狗',
          rect: Rect.fromLTWH(200, 420, 120, 40),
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

  List<Stroke> aiStrokes(WidgetTester tester) => tester
      .widget<BoardPage>(find.byType(BoardPage).first)
      .engine
      .doc
      .strokes
      .where((s) => s.author == StrokeAuthor.ai)
      .toList();

  /// 打开对话 → 选「当前板」→ 输入一句 → 发送。
  Future<void> submitEdit(WidgetTester tester, String text) async {
    await tester.tap(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('intent-input')), text);
    await tester.pump();
    await tester.tap(find.byKey(const Key('intent-mode-edit')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('intent-send')));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpUntilStrokes(WidgetTester tester) async {
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (aiStrokes(tester).isNotEmpty) return;
    }
  }

  testWidgets('工具调用：模型调 write → 落在当前板，工具结果回传，一次撤销', (tester) async {
    final transport = _ScriptedToolTransport([
      _turn([
        ToolCall(
          id: 'a',
          name: 'write',
          arguments: jsonEncode({'text': '小猫', 'rect': [60, 200, 160, 50]}),
        ),
      ], content: '我先读一下板面'),
      _turn([], content: '写好了'),
    ]);
    ChalkboardHome.debugToolTransport = (_) => transport;
    addTearDown(() => ChalkboardHome.debugToolTransport = null);
    await boot(tester);

    await submitEdit(tester, '写一句小猫');
    await pumpUntilStrokes(tester);
    expect(aiStrokes(tester), isNotEmpty);

    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.byKey(const Key('ai-result-notice')).evaluate().isNotEmpty) break;
    }
    expect(find.textContaining('AI 已完成'), findsOneWidget);

    // 第二轮请求带上了工具结果。
    expect(transport.sent, hasLength(2));
    final second = transport.sent.last;
    expect(second.first['role'], 'system');
    expect(second.any((m) => m['role'] == 'tool'), isTrue);
    expect(second.last['role'], 'tool');
    expect(second.last['content'], contains('落笔'));

    // 一次调用一个撤销单元。
    await tester.tap(find.byKey(const Key('undo')));
    await tester.pumpAndSettle();
    expect(aiStrokes(tester), isEmpty);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('当前板 agent 调 lesson_step：板书落在当前板，工具结果回传', (tester) async {
    final transport = _ScriptedToolTransport([
      _turn([
        ToolCall(
          id: 'a',
          name: 'lesson_step',
          arguments: jsonEncode({
            'title': '第一步',
            'caption': '先画一个长方形',
            'marks': [
              {
                'kind': 'line',
                'color': 'white',
                'points': [
                  [40, 40],
                  [200, 40],
                  [200, 160],
                ],
              },
            ],
          }),
        ),
      ]),
      _turn([], content: '讲完了'),
    ]);
    ChalkboardHome.debugToolTransport = (_) => transport;
    addTearDown(() => ChalkboardHome.debugToolTransport = null);
    await boot(tester);

    await submitEdit(tester, '把这一步讲清楚');
    await pumpUntilStrokes(tester);
    expect(aiStrokes(tester), isNotEmpty);
    // 等第二轮请求发出（带着工具结果）。
    for (var i = 0; i < 100 && transport.sent.length < 2; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(transport.sent, hasLength(2));
    final reply = transport.sent.last
        .firstWhere((m) => m['role'] == 'tool')['content'] as String;
    expect(reply, contains('板书：第一步'));
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('端点不支持工具调用：退回 JSON 计划', (tester) async {
    final intent = _ScriptedIntentTransport();
    ChalkboardHome.debugToolTransport = (_) => _UnsupportedToolTransport();
    ChalkboardHome.debugIntentTransport = (_) => intent;
    addTearDown(() {
      ChalkboardHome.debugToolTransport = null;
      ChalkboardHome.debugIntentTransport = null;
    });
    await boot(tester);

    await submitEdit(tester, '写一句小狗');
    await pumpUntilStrokes(tester);
    expect(aiStrokes(tester), isNotEmpty);
    expect(intent.requests, isNotEmpty);
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('模型只回文字、没调工具：退回 JSON 计划', (tester) async {
    final intent = _ScriptedIntentTransport();
    ChalkboardHome.debugToolTransport =
        (_) => _ScriptedToolTransport([_turn([], content: '我先看看')]);
    ChalkboardHome.debugIntentTransport = (_) => intent;
    addTearDown(() {
      ChalkboardHome.debugToolTransport = null;
      ChalkboardHome.debugIntentTransport = null;
    });
    await boot(tester);

    await submitEdit(tester, '写一句小狗');
    await pumpUntilStrokes(tester);
    expect(aiStrokes(tester), isNotEmpty);
    expect(intent.requests, isNotEmpty);
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('失败后「重试」原样再跑，不重新弹面板', (tester) async {
    final transport = _FlakyToolTransport();
    ChalkboardHome.debugToolTransport = (_) => transport;
    addTearDown(() => ChalkboardHome.debugToolTransport = null);
    await boot(tester);

    await submitEdit(tester, '写一句小猫');
    for (var i = 0; i < 200 && find.byKey(const Key('ai-error-notice')).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const Key('ai-error-notice')), findsOneWidget);
    expect(transport.calls, 2, reason: '两轮都没进展就停');
    expect(aiStrokes(tester), isEmpty);

    // 「重试」直接再跑一轮（不是弹回输入面板），这次模型给对了参数。
    await tester.tap(find.byKey(const ValueKey('ai-notice-action-retry')));
    await pumpUntilStrokes(tester);
    expect(aiStrokes(tester), isNotEmpty);
    for (var i = 0; i < 100 && transport.calls < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(transport.calls, 4);
    expect(find.byKey(const Key('intent-input')), findsNothing);
    await tester.pump(const Duration(seconds: 31));
  });
}
