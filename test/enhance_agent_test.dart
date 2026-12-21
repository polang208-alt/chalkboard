import 'dart:convert';
import 'dart:ui' show Rect;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/board_capture.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
import 'package:chalkboard_mvp/ai/intent_transport.dart';
import 'package:chalkboard_mvp/ai/tool_transport.dart';
import 'package:chalkboard_mvp/ai/verifier.dart';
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

class _ScriptedVerifier implements BoardVerifier {
  _ScriptedVerifier(this.results);
  final List<VerifyResult> results;
  final requests = <String>[];
  int _i = 0;

  @override
  Future<VerifyResult> verify({
    required String request,
    required String done,
    required CapturedBoard image,
  }) async {
    requests.add(request);
    return results[_i < results.length ? _i++ : results.length - 1];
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
      goal: IntentGoal.enhance,
      understanding: '补一句',
      note: '',
      readback: '小猫',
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

ToolCall _write(String id, String text) => ToolCall(
      id: id,
      name: 'write',
      arguments: jsonEncode({'text': text, 'rect': [60, 200, 160, 50]}),
    );

void main() {
  List<Stroke> aiStrokes(WidgetTester tester) => tester
      .widget<BoardPage>(find.byType(BoardPage).first)
      .engine
      .doc
      .strokes
      .where((s) => s.author == StrokeAuthor.ai)
      .toList();

  /// 板上一只「小猫」（一笔），剩下大片空白；然后长按 AI 钮（智能完善）。
  Future<void> bootAndEnhance(WidgetTester tester) async {
    saveStudioMode(StudioMode.paged);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: 'k', model: 'm'));
    await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    final g = await tester.startGesture(const Offset(120, 300));
    await g.moveBy(const Offset(40, 20));
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.longPress(find.byKey(const Key('ai-fab')));
  }

  Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (finder.evaluate().isNotEmpty) return;
    }
  }

  testWidgets('长按完善走 agent：补足内容 → 已完善', (tester) async {
    final transport = _ScriptedToolTransport([
      _turn([_write('a', '小猫')], content: '黑板报：标题 + 一个栏目'),
      _turn([], content: '补好了'),
    ]);
    ChalkboardHome.debugToolTransport = (_) => transport;
    ChalkboardHome.debugVerifier = (_) => _ScriptedVerifier(const [VerifyResult.pass()]);
    addTearDown(() {
      ChalkboardHome.debugToolTransport = null;
      ChalkboardHome.debugVerifier = null;
    });
    await bootAndEnhance(tester);

    await pumpUntil(tester, find.byKey(const Key('ai-result-notice')));
    expect(aiStrokes(tester), isNotEmpty);
    expect(find.text('已完善'), findsOneWidget);
    // 系统提示带着作品预设。
    expect(transport.sent.first.first['content'], contains('黑板报'));
    expect(transport.sent.first.first['content'], contains('完整作品'));
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('作品策略：首轮只回文字 → 追加要求 → 第二轮补足', (tester) async {
    final transport = _ScriptedToolTransport([
      _turn([], content: '我觉得不用改'),
      _turn([_write('a', '小猫')]),
      _turn([], content: '补好了'),
    ]);
    ChalkboardHome.debugToolTransport = (_) => transport;
    ChalkboardHome.debugVerifier = (_) => _ScriptedVerifier(const [VerifyResult.pass()]);
    addTearDown(() {
      ChalkboardHome.debugToolTransport = null;
      ChalkboardHome.debugVerifier = null;
    });
    await bootAndEnhance(tester);

    await pumpUntil(tester, find.byKey(const Key('ai-result-notice')));
    expect(transport.sent, hasLength(3));
    expect(transport.sent[1].last['role'], 'user');
    expect(transport.sent[1].last['content'], contains('空白'));
    expect(aiStrokes(tester), isNotEmpty);
    expect(find.text('已完善'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('校验者：不达标 → 追加问题 → 模型修正', (tester) async {
    final transport = _ScriptedToolTransport([
      _turn([_write('a', '小猫')]),
      _turn([_write('b', '大猫')]),
      _turn([], content: '改好了'),
    ]);
    final verifier = _ScriptedVerifier(const [VerifyResult.fail('猫太小')]);
    ChalkboardHome.debugToolTransport = (_) => transport;
    ChalkboardHome.debugVerifier = (_) => verifier;
    addTearDown(() {
      ChalkboardHome.debugToolTransport = null;
      ChalkboardHome.debugVerifier = null;
    });
    await bootAndEnhance(tester);

    await pumpUntil(tester, find.byKey(const Key('ai-result-notice')));
    expect(verifier.requests, hasLength(1), reason: '一轮最多核对一次');
    expect(transport.sent[1].last['role'], 'user');
    expect(transport.sent[1].last['content'], contains('校验未通过：猫太小'));
    expect(aiStrokes(tester).length, greaterThan(10));
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('端点不支持工具调用：完善退回 JSON 计划', (tester) async {
    final intent = _ScriptedIntentTransport();
    ChalkboardHome.debugToolTransport = (_) => _UnsupportedToolTransport();
    ChalkboardHome.debugIntentTransport = (_) => intent;
    addTearDown(() {
      ChalkboardHome.debugToolTransport = null;
      ChalkboardHome.debugIntentTransport = null;
    });
    await bootAndEnhance(tester);

    await pumpUntil(tester, find.byKey(const Key('ai-result-notice')));
    expect(intent.requests, isNotEmpty);
    expect(aiStrokes(tester), isNotEmpty);
    await tester.pump(const Duration(seconds: 31));
  });
}
