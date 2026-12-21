import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/board_skill.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
import 'package:chalkboard_mvp/ai/tool_agent.dart';
import 'package:chalkboard_mvp/ai/tool_transport.dart';

class _Scripted implements ToolTransport {
  _Scripted(this.turns, {this.error});
  final List<ToolTurn> turns;
  final Object? error;
  final sent = <List<Map<String, dynamic>>>[];
  int _i = 0;

  @override
  Future<ToolTurn> turn(List<Map<String, dynamic>> messages) async {
    sent.add([for (final m in messages) Map<String, dynamic>.from(m)]);
    if (error != null) throw error!;
    return turns[_i < turns.length ? _i++ : turns.length - 1];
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

ToolCall _call(String id, String name, String args) =>
    ToolCall(id: id, name: name, arguments: args);

void main() {
  final executed = <IntentAction>[];

  IntentAction? parse(BoardSkill skill, Map args, List<String> warnings) {
    if (args['bad'] == true) {
      warnings.add('缺少必填字段 rect');
      return null;
    }
    return IntentAction(
      kind: skill.kind,
      rect: const Rect.fromLTWH(0, 0, 10, 10),
      text: args['text']?.toString(),
    );
  }

  Future<ToolExecution> execute(IntentAction a) async {
    executed.add(a);
    if (a.kind == IntentKind.switchBoard) {
      return const ToolExecution(rejected: '此请求只获准操作当前板，不会切板或新增板');
    }
    return ToolExecution(
        strokes: 3, changed: true, summary: ['做了 ${a.kind.name}']);
  }

  String snapshot() => '板面：rev 1';

  setUp(executed.clear);

  Future<ToolAgentResult> run(
    _Scripted transport, {
    bool Function()? isCancelled,
    ToolAgentConfig config = const ToolAgentConfig(),
    DateTime Function()? now,
    Future<ToolExecution> Function(IntentAction)? exec,
    Future<String?> Function(List<ToolAgentStep>)? verify,
    int maxVerifies = 0,
    Future<String?> Function(List<ToolAgentStep>)? policy,
    int maxPolicies = 0,
  }) =>
      runToolAgent(
        messages: [
          {'role': 'user', 'content': '画只猫并框出重点'},
        ],
        transport: transport,
        execute: exec ?? execute,
        parse: parse,
        boardSnapshot: snapshot,
        isCancelled: isCancelled ?? () => false,
        verify: verify,
        maxVerifies: maxVerifies,
        policy: policy,
        maxPolicies: maxPolicies,
        config: config,
        now: now ?? DateTime.now,
      );

  test('多步：逐步执行并把工具结果回传，直到模型不再调用工具', () async {
    final t = _Scripted([
      _turn([_call('a', 'write', '{"text":"猫"}')], content: '我先写一个字'),
      _turn([_call('b', 'box', '{}')]),
      _turn([], content: '画好了'),
    ]);
    final r = await run(t);

    expect(r.stopReason, 'done');
    expect(r.steps, hasLength(2));
    expect(r.strokes, 6);
    expect(r.finalText, '画好了');
    expect(executed.map((a) => a.kind), [IntentKind.write, IntentKind.box]);
    // 第二轮请求 = 用户 + assistant + 工具结果；第三轮再多一轮。
    expect(t.sent[1].map((m) => m['role']), ['user', 'assistant', 'tool']);
    expect(t.sent[1].last['tool_call_id'], 'a');
    expect(t.sent[1].last['content'], contains('落笔 3 笔'));
    expect(t.sent[1].last['content'], contains('板面：rev 1'));
    expect(t.sent[2], hasLength(5));
  });

  test('未知工具 / 参数无效 / 参数不是 JSON：原因回给模型，不静默丢', () async {
    final t = _Scripted([
      _turn([
        _call('a', 'nope', '{}'),
        _call('b', 'write', '{"bad":true}'),
        _call('c', 'write', 'not json'),
      ]),
      _turn([], content: '好了'),
    ]);
    final r = await run(t);

    expect(r.stopReason, 'done');
    expect(executed, isEmpty);
    final replies = t.sent[1].where((m) => m['role'] == 'tool').toList();
    expect(replies, hasLength(3));
    expect(replies[0]['content'], contains('未知工具「nope」'));
    expect(replies[1]['content'], contains('参数无效'));
    expect(replies[1]['content'], contains('缺少必填字段 rect'));
    expect(replies[2]['content'], contains('不是合法的 JSON'));
    expect(r.steps.single.warnings, hasLength(3));
  });

  test('权限拒绝：作为工具结果回传，模型可以改用别的工具', () async {
    final t = _Scripted([
      _turn([_call('a', 'switch_board', '{"index":1}')]),
      _turn([], content: '好的'),
    ]);
    final r = await run(t);

    expect(r.stopReason, 'done');
    expect(r.strokes, 0);
    expect(t.sent[1].last['content'], contains('只获准操作当前板'));
  });

  test('取消：开始前与执行中都立刻停', () async {
    final never = _Scripted([_turn([_call('a', 'write', '{}')])]);
    final before = await run(never, isCancelled: () => true);
    expect(before.stopReason, 'cancelled');
    expect(never.sent, isEmpty);

    var cancelled = false;
    final mid = _Scripted([
      _turn([_call('a', 'write', '{}')]),
      _turn([_call('b', 'write', '{}')]),
    ]);
    final r = await run(mid,
        isCancelled: () => cancelled,
        exec: (a) async {
          cancelled = true;
          return execute(a);
        });
    expect(r.stopReason, 'cancelled');
    expect(r.steps, hasLength(1));
    expect(mid.sent, hasLength(1), reason: '取消后不再发起下一轮请求');
  });

  test('预算：步数封顶与总时长封顶', () async {
    final endless = _Scripted([_turn([_call('a', 'write', '{}')])]);
    final bySteps = await run(endless, config: const ToolAgentConfig(maxSteps: 2));
    expect(bySteps.stopReason, 'maxSteps');
    expect(bySteps.steps, hasLength(2));

    var clock = DateTime(2026, 12, 20);
    final slow = _Scripted([_turn([_call('a', 'write', '{}')])]);
    final byTime = await run(slow,
        config: const ToolAgentConfig(maxDuration: Duration(seconds: 5)),
        now: () {
          final now = clock;
          clock = clock.add(const Duration(seconds: 10));
          return now;
        });
    expect(byTime.stopReason, 'timeout');
    expect(slow.sent, isEmpty, reason: '超时后不再发起请求');
  });

  test('连续无进展：停手，不打转', () async {
    final t = _Scripted([_turn([_call('a', 'box', '{}')])]);
    final r = await run(t, exec: (_) async => ToolExecution.none);
    expect(r.stopReason, 'noProgress');
    expect(r.steps, hasLength(2));
  });

  test('传输异常：如实报告 error', () async {
    final t = _Scripted(const [], error: StateError('boom'));
    final r = await run(t);
    expect(r.stopReason, 'error');
    expect(r.error, isA<StateError>());
  });

  test('校验者：有进展后核对一次；不达标就追加问题，模型可以继续修正', () async {
    final t = _Scripted([
      _turn([_call('a', 'write', '{"text":"猫"}')]),
      _turn([_call('b', 'write', '{"text":"猫2"}')]),
      _turn([], content: '改好了'),
    ]);
    final verified = <int>[];
    final r = await run(
      t,
      verify: (steps) async {
        verified.add(steps.length);
        return '猫太小';
      },
      maxVerifies: 1,
    );

    expect(r.stopReason, 'done');
    expect(r.steps, hasLength(2));
    expect(executed, hasLength(2));
    expect(verified, [1], reason: '一轮最多核对一次');
    final followUp = t.sent[1].last;
    expect(followUp['role'], 'user');
    expect(followUp['content'], contains('校验未通过：猫太小'));
  });

  test('校验通过：不追加任何消息', () async {
    final t = _Scripted([
      _turn([_call('a', 'write', '{"text":"猫"}')]),
      _turn([], content: '画好了'),
    ]);
    var calls = 0;
    final r = await run(t, verify: (_) async {
      calls++;
      return null;
    }, maxVerifies: 1);

    expect(r.stopReason, 'done');
    expect(calls, 1);
    expect(t.sent[1].map((m) => m['role']), ['user', 'assistant', 'tool']);
  });

  test('策略：模型要收工却一笔没落 → 追加一次要求', () async {
    final t = _Scripted([
      _turn([], content: '我觉得不用改'),
      _turn([_call('a', 'write', '{"text":"猫"}')]),
      _turn([], content: '补好了'),
    ]);
    var policies = 0;
    final r = await run(t, policy: (_) async {
      policies++;
      return '板面还有空白，请补足';
    }, maxPolicies: 1);

    expect(r.stopReason, 'done');
    expect(policies, 1);
    expect(r.strokes, 3);
    expect(t.sent[1].last['role'], 'user');
    expect(t.sent[1].last['content'], contains('板面还有空白'));
  });

  test('策略：已经落过笔就不再追加', () async {
    final t = _Scripted([
      _turn([_call('a', 'write', '{"text":"猫"}')]),
      _turn([], content: '画好了'),
    ]);
    var policies = 0;
    final r = await run(t, policy: (_) async {
      policies++;
      return '请补足';
    }, maxPolicies: 1);

    expect(r.stopReason, 'done');
    expect(policies, 0);
  });
}
