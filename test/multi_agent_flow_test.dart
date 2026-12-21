import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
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

class _PassVerifier implements BoardVerifier {
  @override
  Future<VerifyResult> verify({
    required String request,
    required String done,
    required dynamic image,
  }) async =>
      const VerifyResult.pass();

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
  List<Stroke> aiStrokes(WidgetTester tester) => tester
      .widget<BoardPage>(find.byType(BoardPage).first)
      .engine
      .doc
      .strokes
      .where((s) => s.author == StrokeAuthor.ai)
      .toList();

  /// 打开对话 → 选「当前板」→ 输入一句 → 发送；返回脚本化通道。
  Future<_ScriptedToolTransport> submitEdit(
      WidgetTester tester, String text, List<ToolTurn> turns) async {
    saveStudioMode(StudioMode.paged);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: 'k', model: 'm'));
    final transport = _ScriptedToolTransport(turns);
    ChalkboardHome.debugToolTransport = (_) => transport;
    ChalkboardHome.debugVerifier = (_) => _PassVerifier();
    addTearDown(() {
      ChalkboardHome.debugToolTransport = null;
      ChalkboardHome.debugVerifier = null;
    });
    await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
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
    return transport;
  }

  Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (finder.evaluate().isNotEmpty) return;
    }
  }

  String systemPrompt(_ScriptedToolTransport t) =>
      t.sent.first.first['content'] as String;

  testWidgets('画师：单一画图意图只拿到 draw_svg / lesson_step', (tester) async {
    final transport = await submitEdit(tester, '画只猫', [
      _turn([
        ToolCall(
          id: 'a',
          name: 'draw_svg',
          arguments: jsonEncode({
            'svg': 'M 10 90 L 50 10 L 90 90 Z',
            'rect': [60, 200, 160, 120],
            'label': '猫',
          }),
        ),
      ]),
      _turn([], content: '画好了'),
    ]);

    await pumpUntil(tester, find.byKey(const Key('ai-result-notice')));
    final prompt = systemPrompt(transport);
    expect(prompt, contains('你的角色：画师'));
    expect(prompt, contains('· draw_svg：'));
    expect(prompt, contains('· lesson_step：'));
    expect(prompt, isNot(contains('· write：')));
    expect(prompt, isNot(contains('· box：')));
    expect(aiStrokes(tester), isNotEmpty);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('整理者：只拿到移动 / 装饰 / 视图工具', (tester) async {
    final transport = await submitEdit(tester, '把重点框出来', [
      _turn([
        ToolCall(
          id: 'a',
          name: 'box',
          arguments: jsonEncode({'around': [60, 200, 160, 120]}),
        ),
      ]),
      _turn([], content: '框好了'),
    ]);

    await pumpUntil(tester, find.byKey(const Key('ai-result-notice')));
    final prompt = systemPrompt(transport);
    expect(prompt, contains('你的角色：整理者'));
    expect(prompt, contains('· box：'));
    expect(prompt, contains('· move：'));
    expect(prompt, isNot(contains('· write：')));
    expect(prompt, isNot(contains('· draw_svg：')));
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('全能：多意图不加角色限制，工具齐全', (tester) async {
    final transport = await submitEdit(
        tester, '画只猫并把重点框出来', [_turn([], content: '我先看看')]);

    await pumpUntil(tester, find.byKey(const Key('ai-result-notice')));
    final prompt = systemPrompt(transport);
    expect(prompt, isNot(contains('你的角色')));
    expect(prompt, contains('· write：'));
    expect(prompt, contains('· draw_svg：'));
    expect(prompt, contains('· box：'));
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('越权：画师角色下调 box 被本地拒绝，不执行', (tester) async {
    final transport = await submitEdit(tester, '画只猫', [
      _turn([
        ToolCall(
          id: 'a',
          name: 'box',
          arguments: jsonEncode({'around': [60, 200, 160, 120]}),
        ),
      ]),
      _turn([], content: '好了'),
    ]);

    await pumpUntil(tester, find.byKey(const Key('ai-result-notice')));
    final reply = transport.sent[1]
        .firstWhere((m) => m['role'] == 'tool')['content'] as String;
    expect(reply, contains('不在画师的职责范围内'));
    expect(aiStrokes(tester), isEmpty);
    await tester.pump(const Duration(seconds: 4));
  });
}
