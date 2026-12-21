import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:http/http.dart' as http;

import 'agent_roles.dart';
import 'ai_board_mode.dart';
import 'ai_storage.dart' show read, write;

/// 路由端点（JEV / System One）配置。
///
/// 只负责「意图识别 + 角色路由」这类判断，不画图、不读板面；没配 token 时
/// [isUsable] 为 false，任何请求都不会发出（保持纯本地规则）。
/// token 只存本机，不写日志、不进仓库。
class JevConfig {
  const JevConfig({
    required this.endpoint,
    required this.token,
    required this.model,
  });

  static const String defaultEndpoint = 'https://api.typesafe.ai/v1/systemone';
  static const String defaultModel = 'jev-latest';

  final String endpoint;
  final String token;
  final String model;

  bool get isUsable =>
      endpoint.trim().isNotEmpty && token.trim().isNotEmpty;

  Map<String, dynamic> toJson() => {
        'endpoint': endpoint,
        'token': token,
        'model': model,
      };

  factory JevConfig.fromJson(Map<String, dynamic> j) {
    String str(Object? v, String fallback) =>
        v is String && v.trim().isNotEmpty ? v : fallback;
    return JevConfig(
      endpoint: str(j['endpoint'], defaultEndpoint),
      token: j['token'] is String ? j['token'] as String : '',
      model: str(j['model'], defaultModel),
    );
  }

  static const _key = 'chalkboard_jev_config';

  static JevConfig? load() {
    try {
      final s = read(_key);
      if (s == null || s.isEmpty) return null;
      return JevConfig.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  static void save(JevConfig c) {
    try {
      write(_key, jsonEncode(c.toJson()));
    } catch (_) {
      // 存储不可用（如隐私模式）：仅本次会话生效
    }
  }
}

/// 路由结果。
class JevRoute {
  const JevRoute({
    this.mode,
    this.role,
    this.needsBoard = true,
    this.modeConfidence = 0,
    this.roleConfidence = 0,
  });

  /// 对话框类型；null = 拿不准或模型认为不明确（回本地规则 / 不发送）。
  final AiBoardMode? mode;

  /// agent 角色；null = 拿不准（回本地规则）。模型明确选「全能」时是 [AgentRole.general]。
  final AgentRole? role;

  /// 这句话是否指向板上已有内容（需要读板面）。
  final bool needsBoard;

  final double modeConfidence;
  final double roleConfidence;
}

/// 置信度低于它就不采信，回本地规则。
const double kJevMinConfidence = 0.6;

/// 组装 System One 请求体（纯函数，可单测）：只发这句话，不带板面。
Map<String, dynamic> buildJevBody(JevConfig config, String text) => {
      'model': config.model,
      'state': text,
      'questions': {
        'mode': {
          'type': 'choice',
          'instructions': '用户在黑板应用里对 AI 说了一句话。请判断这句话想让 AI 做什么。',
          'criteria': {
            'draw': '画一幅新画：物体、场景或图形；不需要读取黑板上已有的内容',
            'explain': '用板书分步骤讲解一个道理或题目；只需要这句话里的文字，不涉及黑板上已有的内容',
            'edit': '读取或修改黑板上已有的内容：讲解或解答板上已有的文字、题目、图形，'
                '续写、纠错、整理、强调、在板上写字',
            'unclear': '没有说清要做什么，或与黑板无关',
          },
        },
        'role': {
          'type': 'choice',
          'instructions': '这句话最适合交给哪个角色处理？',
          'criteria': {
            for (final e in kAgentRoles.entries) e.key.name: e.value.duty,
          },
        },
        'needs_board': {
          'type': 'noul',
          'instructions': '这句话是否指向黑板上已有的内容（例如“这段”“这道题”“板上”“我画的”），'
              '必须看到当前板面才能完成？',
          'criteria': {
            'true': '必须看到当前板面才能完成：提到了板上已有的文字、题目、图形或位置',
            'false': '只靠这句话本身就能完成：让 AI 写一段新文字、画一个新东西或讲一个知识点',
          },
        },
      },
    };

/// 解析 System One 回复（纯函数）：结构不对返回 null；置信度不够的字段按「拿不准」处理。
JevRoute? parseJevAnswers(
  Map<String, dynamic> json, {
  double minConfidence = kJevMinConfidence,
}) {
  final answers = json['answers'];
  if (answers is! Map) return null;

  /// 置信度：优先用 `confidence`；端点没给时退回「命中项的概率」。
  double confOf(Object? answer) {
    if (answer is! Map) return 0.0;
    if (answer['confidence'] is num) {
      return (answer['confidence'] as num).toDouble();
    }
    final probs = answer['probabilities'];
    final picked = probs is Map ? probs[answer['choice']] : null;
    return picked is num ? picked.toDouble() : 0.0;
  }

  AiBoardMode? mode;
  final modeAnswer = answers['mode'];
  final modeConf = confOf(modeAnswer);
  if (modeAnswer is Map && modeConf >= minConfidence) {
    mode = switch (modeAnswer['choice']) {
      'draw' => AiBoardMode.draw,
      'explain' => AiBoardMode.explain,
      'edit' => AiBoardMode.edit,
      _ => null, // unclear
    };
  }

  AgentRole? role;
  final roleAnswer = answers['role'];
  final roleConf = confOf(roleAnswer);
  if (roleAnswer is Map && roleConf >= minConfidence) {
    role = switch (roleAnswer['choice']) {
      'drawer' => AgentRole.drawer,
      'writer' => AgentRole.writer,
      'organizer' => AgentRole.organizer,
      'explainer' => AgentRole.explainer,
      'general' => AgentRole.general,
      _ => null,
    };
  }

  final board = answers['needs_board'];
  final boardKnown = board is Map && board['noul'] is num;
  var needsBoard = boardKnown ? (board['noul'] as num) >= 0.5 : true;
  // 一致性护栏（两个问题互相矛盾时以「板面」为准）：
  // - 整理者只能动已有内容 → 一定需要板面；
  // - 预判说需要板面 → 只能是「当前板」：画图 / 图解只发文字，带不了板面。
  //   真实端点上「把这段讲清楚」「这道题怎么做」会同时给出 explain 与需要板面。
  if ((boardKnown && needsBoard) || role == AgentRole.organizer) {
    needsBoard = true;
    mode = AiBoardMode.edit;
  }

  return JevRoute(
    mode: mode,
    role: role,
    needsBoard: needsBoard,
    modeConfidence: modeConf,
    roleConfidence: roleConf,
  );
}

/// 一次请求的结果明细（[JevRouter.probe] 给「测试连接」用；[JevRouter.route] 只看 [route]）。
class JevReply {
  const JevReply({this.route, this.status, this.error, this.body});

  /// 解析出的结论；null = 没拿到可用结论。
  final JevRoute? route;

  /// HTTP 状态码；没拿到响应时为 null。
  final int? status;

  /// 超时 / 网络 / 解析异常；正常时为 null。
  final Object? error;

  /// 响应正文（已截断）；展示前会抹掉 Token。只在没有结论时用于说明端点的错误。
  final String? body;

  bool get ok => route != null;
}

String _clip(String s) {
  final flat = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length > 160 ? '${flat.substring(0, 160)}…' : flat;
}

/// 一句话说明这次为什么没拿到结论（给日志和「测试连接」用）。
String describeJevFailure(JevReply reply, {String token = ''}) {
  String safe(String s) => token.isEmpty ? s : s.replaceAll(token, '***');
  final e = reply.error;
  if (e != null) {
    return e is TimeoutException
        ? '超时'
        : '网络或解析失败（${e.runtimeType}：${safe(_clip('$e'))}）';
  }
  if (reply.status != null && reply.status != 200) {
    return 'HTTP ${reply.status}：${safe(reply.body ?? '')}';
  }
  return '返回格式不对：${safe(reply.body ?? '')}';
}

/// 一句话说明路由结论。
String summarizeJevRoute(JevRoute r) =>
    '类型=${r.mode?.name ?? '拿不准'}(${r.modeConfidence.toStringAsFixed(2)}) '
    '角色=${r.role?.name ?? '拿不准'}(${r.roleConfidence.toStringAsFixed(2)}) '
    '需要板面=${r.needsBoard}';

/// JEV 路由客户端：一次请求问三件事（类型 / 角色 / 是否需要读板）。
///
/// 失败、超时、格式不对一律返回 null，由调用方回本地规则；不重试。
/// 同一句话在进程内缓存，不重复请求；端点失败后冷却 [cooldown]，冷却期内
/// 直接返回 null，不再让每次输入都白等一次超时。
/// 调试模式下每次判断都打一行 `[jev]` 日志（不含用户文本、不含 Token）。
class JevRouter {
  JevRouter(
    this.config, {
    this.timeout = const Duration(milliseconds: 2500),
    http.Client Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? http.Client.new;

  final JevConfig config;
  final Duration timeout;
  final http.Client Function() _clientFactory;

  static final Map<String, JevRoute> _cache = {};
  static const int maxCache = 64;

  /// 每个端点配置各自的冷却截止时间（改了配置就重新来过）。
  static final Map<String, DateTime> _downUntil = {};
  static const Duration cooldown = Duration(seconds: 30);

  /// 测试用：清空缓存与冷却。
  static void resetCacheForTest() {
    _cache.clear();
    _downUntil.clear();
  }

  /// 配置指纹（端点 + 模型 + Token 的哈希）：换配置后旧结论与旧冷却都作废。
  String get _configKey =>
      '${config.endpoint}\n${config.model}\n${config.token.hashCode}';

  static void _log(String message) {
    if (kDebugMode) debugPrint('[jev] $message');
  }

  /// 路由：没配 / 冷却 / 失败 / 超时 → null（调用方回本地规则）。
  Future<JevRoute?> route(String text) async {
    final t = text.trim();
    if (!config.isUsable || t.isEmpty) {
      _log(config.isUsable ? '空文本，跳过' : '未配置（缺端点或 Token），跳过');
      return null;
    }
    final configKey = _configKey;
    final key = '$configKey\n$t';
    final cached = _cache[key];
    if (cached != null) {
      _log('命中缓存');
      return cached;
    }
    final downUntil = _downUntil[configKey];
    if (downUntil != null && DateTime.now().isBefore(downUntil)) {
      _log('端点冷却中（上次失败），跳过');
      return null;
    }
    final sw = Stopwatch()..start();
    final reply = await _send(t, timeout);
    final ms = sw.elapsedMilliseconds;
    final route = reply.route;
    if (route == null) {
      _log('${describeJevFailure(reply, token: config.token)}，$ms ms；'
          '冷却 ${cooldown.inSeconds}s');
      _downUntil[configKey] = DateTime.now().add(cooldown);
      return null;
    }
    _log('${summarizeJevRoute(route)}，$ms ms');
    _cache[key] = route;
    while (_cache.length > maxCache) {
      _cache.remove(_cache.keys.first);
    }
    return route;
  }

  /// 测试连接：真发一次请求（不走缓存、不受冷却影响），把结果明细交回去。
  Future<JevReply> probe(
    String text, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final sw = Stopwatch()..start();
    final reply = await _send(text.trim(), timeout);
    final ms = sw.elapsedMilliseconds;
    _log('测试连接：${reply.ok ? summarizeJevRoute(reply.route!) : describeJevFailure(reply, token: config.token)}，$ms ms');
    return reply;
  }

  Future<JevReply> _send(String text, Duration timeout) async {
    final client = _clientFactory();
    try {
      final res = await client
          .post(
            Uri.parse(config.endpoint),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${config.token}',
            },
            body: jsonEncode(buildJevBody(config, text)),
          )
          .timeout(timeout);
      final bytes = res.bodyBytes;
      final body = _clip(utf8.decode(bytes, allowMalformed: true));
      final status = res.statusCode;
      if (status != 200) return JevReply(status: status, body: body);
      final data = jsonDecode(utf8.decode(bytes));
      if (data is! Map<String, dynamic>) {
        return JevReply(status: status, body: body);
      }
      final route = parseJevAnswers(data);
      if (route == null) return JevReply(status: status, body: body);
      return JevReply(route: route, status: status);
    } catch (e) {
      // 错误里可能夹带凭据：明细只在展示前抹掉 Token。
      return JevReply(error: e);
    } finally {
      try {
        client.close();
      } catch (_) {
        // 关不掉也不影响结论
      }
    }
  }
}
