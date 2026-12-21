import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:chalkboard_mvp/ai/agent_roles.dart';
import 'package:chalkboard_mvp/ai/ai_board_mode.dart';
import 'package:chalkboard_mvp/ai/jev_router.dart';

class _FakeClient extends http.BaseClient {
  _FakeClient(this.onSend);
  final Future<http.StreamedResponse> Function(http.BaseRequest) onSend;
  final sent = <http.BaseRequest>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    sent.add(request);
    return onSend(request);
  }
}

http.StreamedResponse _json(String body, {int status = 200}) =>
    http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Map<String, dynamic> _bodyOf(http.BaseRequest r) =>
    jsonDecode((r as http.Request).body) as Map<String, dynamic>;

const _cfg = JevConfig(
  endpoint: 'https://example.test/v1/systemone',
  token: 't',
  model: 'jev-latest',
);

Map<String, dynamic> _answers({
  String mode = 'edit',
  double modeConf = 0.9,
  String role = 'writer',
  double roleConf = 0.8,
  double noul = 0.2,
}) =>
    {
      'answers': {
        'mode': {'choice': mode, 'confidence': modeConf},
        'role': {'choice': role, 'confidence': roleConf},
        'needs_board': {'noul': noul},
      },
    };

void main() {
  setUp(JevRouter.resetCacheForTest);

  group('JevConfig', () {
    test('没 token / 没端点就不启用', () {
      expect(
          const JevConfig(endpoint: 'e', token: '', model: 'm').isUsable,
          isFalse);
      expect(
          const JevConfig(endpoint: '', token: 't', model: 'm').isUsable,
          isFalse);
      expect(const JevConfig(endpoint: 'e', token: 't', model: 'm').isUsable,
          isTrue);
    });

    test('缺字段用默认值', () {
      final c = JevConfig.fromJson({'token': 't'});
      expect(c.endpoint, JevConfig.defaultEndpoint);
      expect(c.model, JevConfig.defaultModel);
      expect(c.token, 't');
    });

    test('toJson / fromJson 往返', () {
      const c = JevConfig(endpoint: 'e', token: 't', model: 'm');
      final back = JevConfig.fromJson(c.toJson());
      expect(back.endpoint, 'e');
      expect(back.token, 't');
      expect(back.model, 'm');
    });
  });

  group('buildJevBody', () {
    test('只发这句话，一次问三件事', () {
      final body = buildJevBody(_cfg, '把这段讲清楚');
      expect(body['model'], 'jev-latest');
      expect(body['state'], '把这段讲清楚');
      final q = body['questions'] as Map;
      expect(q.keys, containsAll(['mode', 'role', 'needs_board']));
      expect((q['mode'] as Map)['type'], 'choice');
      expect(((q['mode'] as Map)['criteria'] as Map).keys,
          ['draw', 'explain', 'edit', 'unclear']);
      expect(((q['role'] as Map)['criteria'] as Map).keys,
          ['drawer', 'writer', 'organizer', 'explainer', 'general']);
      expect((q['needs_board'] as Map)['type'], 'noul');
      // 不带板面，也不带图片。
      expect(jsonEncode(body), isNot(contains('image')));
    });
  });

  group('parseJevAnswers', () {
    test('置信度够：类型 / 角色 / 是否需要读板', () {
      final r = parseJevAnswers(_answers())!;
      expect(r.mode, AiBoardMode.edit);
      expect(r.role, AgentRole.writer);
      expect(r.needsBoard, isFalse);
      expect(r.modeConfidence, 0.9);
      expect(r.roleConfidence, 0.8);
    });

    test('置信度不够的字段按「拿不准」处理', () {
      final r = parseJevAnswers(_answers(modeConf: 0.4, roleConf: 0.59))!;
      expect(r.mode, isNull);
      expect(r.role, isNull);
    });

    test('边界：正好等于阈值算够', () {
      final r = parseJevAnswers(_answers(modeConf: 0.6, roleConf: 0.6))!;
      expect(r.mode, AiBoardMode.edit);
      expect(r.role, AgentRole.writer);
    });

    test('unclear → 没有类型', () {
      expect(parseJevAnswers(_answers(mode: 'unclear'))!.mode, isNull);
      expect(parseJevAnswers(_answers(mode: 'draw'))!.mode, AiBoardMode.draw);
      expect(
          parseJevAnswers(_answers(mode: 'explain'))!.mode, AiBoardMode.explain);
    });

    test('general 是明确的结论，不是拿不准', () {
      expect(parseJevAnswers(_answers(role: 'general'))!.role,
          AgentRole.general);
      expect(parseJevAnswers(_answers(role: 'nope'))!.role, isNull);
    });

    test('整理者一定需要板面（模型说不需要也不采信）', () {
      final r = parseJevAnswers(_answers(role: 'organizer', noul: 0.1))!;
      expect(r.role, AgentRole.organizer);
      expect(r.needsBoard, isTrue);
      expect(r.mode, AiBoardMode.edit);
    });

    test('需要板面 ⇒ 只能是「当前板」（图解 / 画图带不了板面）', () {
      final explain = parseJevAnswers(
          _answers(mode: 'explain', role: 'explainer', noul: 0.6))!;
      expect(explain.mode, AiBoardMode.edit);
      expect(explain.role, AgentRole.explainer);
      expect(explain.needsBoard, isTrue);

      final draw =
          parseJevAnswers(_answers(mode: 'draw', role: 'drawer', noul: 0.9))!;
      expect(draw.mode, AiBoardMode.edit);
      expect(draw.needsBoard, isTrue);

      // 类型拿不准、但明确指向板面：按「当前板」处理。
      final unclear = parseJevAnswers(_answers(
          mode: 'unclear', modeConf: 0.9, role: 'explainer', noul: 0.72))!;
      expect(unclear.mode, AiBoardMode.edit);
      expect(unclear.needsBoard, isTrue);
    });

    test('不需要板面：类型保持原样', () {
      expect(
          parseJevAnswers(_answers(mode: 'draw', role: 'drawer', noul: 0.05))!
              .mode,
          AiBoardMode.draw);
      expect(
          parseJevAnswers(
                  _answers(mode: 'explain', role: 'explainer', noul: 0.25))!
              .mode,
          AiBoardMode.explain);
      // 没回答 needs_board：按「需要板面」显示，但不因此改类型。
      final missing = {
        'answers': {
          'mode': {'choice': 'draw', 'confidence': 0.9},
        },
      };
      final r = parseJevAnswers(missing)!;
      expect(r.mode, AiBoardMode.draw);
      expect(r.needsBoard, isTrue);
    });

    test('缺 needs_board 或类型不对 → 默认需要板面', () {
      final missing = {
        'answers': {
          'mode': {'choice': 'edit', 'confidence': 0.9},
        },
      };
      expect(parseJevAnswers(missing)!.needsBoard, isTrue);
      final wrongType = _answers();
      (wrongType['answers'] as Map)['needs_board'] = {'noul': '0.1'};
      expect(parseJevAnswers(wrongType)!.needsBoard, isTrue);
      expect(parseJevAnswers(_answers(noul: 0.5))!.needsBoard, isTrue);
    });

    test('端点没给 confidence：退回命中项的概率', () {
      final json = _answers();
      final a = json['answers'] as Map;
      a['mode'] = {
        'type': 'choice',
        'choice': 'edit',
        'probabilities': {'draw': 0.1, 'explain': 0.1, 'edit': 0.8},
      };
      a['role'] = {
        'type': 'choice',
        'choice': 'writer',
        'probabilities': {'writer': 0.2, 'drawer': 0.8},
      };
      final r = parseJevAnswers(json)!;
      expect(r.mode, AiBoardMode.edit);
      expect(r.modeConfidence, 0.8);
      // 写手只有 0.2：拿不准。
      expect(r.role, isNull);
    });

    test('没有 answers → null', () {
      expect(parseJevAnswers({'ok': true}), isNull);
      expect(parseJevAnswers({'answers': 'nope'}), isNull);
    });
  });

  group('JevRouter', () {
    test('未配置：不发任何请求', () async {
      var calls = 0;
      final client = _FakeClient((_) async {
        calls++;
        return _json('{}');
      });
      final router = JevRouter(
        const JevConfig(endpoint: 'e', token: '', model: 'm'),
        clientFactory: () => client,
      );
      expect(await router.route('画只猫'), isNull);
      expect(await router.route(''), isNull);
      expect(calls, 0);
    });

    test('成功：Bearer 鉴权、只发这句话；同一句走缓存', () async {
      final client = _FakeClient((_) async => _json(jsonEncode(_answers())));
      final router = JevRouter(_cfg, clientFactory: () => client);

      final r = await router.route(' 写一句 ');
      expect(r?.role, AgentRole.writer);
      expect(client.sent, hasLength(1));
      final req = client.sent.single as http.Request;
      expect(req.headers['authorization'], 'Bearer t');
      expect(req.url.toString(), 'https://example.test/v1/systemone');
      expect(_bodyOf(req)['state'], '写一句');

      await router.route('写一句');
      expect(client.sent, hasLength(1), reason: '同一句话不重复请求');
      await router.route('画只猫');
      expect(client.sent, hasLength(2));
    });

    test('非 200 → null，并进入冷却（冷却期不再发请求）', () async {
      final client = _FakeClient((_) async => _json('nope', status: 500));
      final router = JevRouter(_cfg, clientFactory: () => client);
      expect(await router.route('a'), isNull);
      expect(client.sent, hasLength(1));
      expect(await router.route('b'), isNull);
      expect(client.sent, hasLength(1), reason: '端点刚失败过：不再白等一次超时');
    });

    test('换了配置（Token / 端点）：旧结论与旧冷却都作废', () async {
      var calls = 0;
      final client = _FakeClient((_) async {
        calls++;
        return _json('nope', status: 500);
      });
      final broken = JevRouter(_cfg, clientFactory: () => client);
      expect(await broken.route('a'), isNull);
      expect(await broken.route('b'), isNull);
      expect(calls, 1, reason: '同一配置下冷却');

      final fixed = JevRouter(
        const JevConfig(
            endpoint: 'https://example.test/v1/systemone',
            token: 'new',
            model: 'jev-latest'),
        clientFactory: () => client,
      );
      expect(await fixed.route('a'), isNull);
      expect(calls, 2, reason: '换了 Token：重新问一次');
    });

    test('200 但格式不对 → null', () async {
      final client = _FakeClient((_) async => _json('{"ok":true}'));
      final router = JevRouter(_cfg, clientFactory: () => client);
      expect(await router.route('a'), isNull);
      expect(client.sent, hasLength(1));
    });

    test('超时 → null', () async {
      final client =
          _FakeClient((_) => Completer<http.StreamedResponse>().future);
      final router = JevRouter(_cfg,
          timeout: const Duration(milliseconds: 50), clientFactory: () => client);
      expect(await router.route('a'), isNull);
    });

    test('缓存有上限：最旧的被挤出去', () async {
      final client = _FakeClient((_) async => _json(jsonEncode(_answers())));
      final router = JevRouter(_cfg, clientFactory: () => client);
      for (var i = 0; i < JevRouter.maxCache + 1; i++) {
        await router.route('句子 $i');
      }
      expect(client.sent, hasLength(JevRouter.maxCache + 1));
      await router.route('句子 0');
      expect(client.sent, hasLength(JevRouter.maxCache + 2));
      await router.route('句子 ${JevRouter.maxCache}');
      expect(client.sent, hasLength(JevRouter.maxCache + 2));
    });
  });

  group('probe（测试连接）', () {
    test('成功：给出结论与状态码', () async {
      final client = _FakeClient((_) async => _json(jsonEncode(_answers())));
      final reply = await JevRouter(_cfg, clientFactory: () => client)
          .probe('画一只猫');
      expect(reply.ok, isTrue);
      expect(reply.status, 200);
      expect(reply.error, isNull);
      expect(reply.route?.role, AgentRole.writer);
    });

    test('不走缓存、不受冷却影响：每次都真发请求', () async {
      var calls = 0;
      final client = _FakeClient((_) async {
        calls++;
        return calls == 1
            ? _json('nope', status: 500)
            : _json(jsonEncode(_answers()));
      });
      final router = JevRouter(_cfg, clientFactory: () => client);
      expect(await router.route('a'), isNull); // 失败 → 进入冷却
      expect(await router.route('b'), isNull);
      expect(calls, 1);

      final reply = await router.probe('a');
      expect(calls, 2);
      expect(reply.ok, isTrue);
      await router.probe('a');
      expect(calls, 3, reason: '同一句话也重新问');
    });

    test('HTTP 错误：带状态码与端点的说明', () async {
      final client = _FakeClient((_) async => _json(
          '{"detail":{"error_type":"authentication_error","message":"Must supply an API key!"}}',
          status: 403));
      final reply = await JevRouter(_cfg, clientFactory: () => client)
          .probe('画一只猫');
      expect(reply.ok, isFalse);
      expect(reply.status, 403);
      expect(describeJevFailure(reply), contains('HTTP 403'));
      expect(describeJevFailure(reply), contains('Must supply an API key'));
    });

    test('展示前抹掉 Token', () async {
      final client = _FakeClient(
          (_) async => _json('bad key t for model', status: 401));
      final reply =
          await JevRouter(_cfg, clientFactory: () => client).probe('画一只猫');
      final text = describeJevFailure(reply, token: 't');
      expect(text, isNot(contains('bad key t')));
      expect(text, contains('***'));
    });

    test('超时：说明就是「超时」', () async {
      final client =
          _FakeClient((_) => Completer<http.StreamedResponse>().future);
      final reply = await JevRouter(_cfg, clientFactory: () => client)
          .probe('画一只猫', timeout: const Duration(milliseconds: 50));
      expect(reply.ok, isFalse);
      expect(reply.status, isNull);
      expect(describeJevFailure(reply), '超时');
    });
  });
}
