import 'dart:convert';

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
            'explain': '用板书分步骤讲解一个道理或题目；只需要这句话里的文字',
            'edit': '读取并修改黑板上已有的内容：续写、解答、纠错、整理、强调、在板上写字',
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
  var needsBoard =
      board is Map && board['noul'] is num ? (board['noul'] as num) >= 0.5 : true;
  // 整理者只能动已有内容：它接手的请求一定需要板面，模型说「不需要」也不采信。
  if (role == AgentRole.organizer) needsBoard = true;

  return JevRoute(
    mode: mode,
    role: role,
    needsBoard: needsBoard,
    modeConfidence: modeConf,
    roleConfidence: roleConf,
  );
}

/// JEV 路由客户端：一次请求问三件事（类型 / 角色 / 是否需要读板）。
///
/// 失败、超时、格式不对一律返回 null，由调用方回本地规则；不重试。
/// 同一句话在进程内缓存，不重复请求；端点连续失败后冷却 [cooldown]，冷却期内
/// 直接返回 null，不再让每次输入都白等一次超时。
class JevRouter {
  JevRouter(
    this.config, {
    this.timeout = const Duration(milliseconds: 1500),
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

  Future<JevRoute?> route(String text) async {
    final t = text.trim();
    if (!config.isUsable || t.isEmpty) return null;
    final configKey = _configKey;
    final key = '$configKey\n$t';
    final cached = _cache[key];
    if (cached != null) return cached;
    final downUntil = _downUntil[configKey];
    if (downUntil != null && DateTime.now().isBefore(downUntil)) return null;
    final client = _clientFactory();
    JevRoute? route;
    try {
      final res = await client
          .post(
            Uri.parse(config.endpoint),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${config.token}',
            },
            body: jsonEncode(buildJevBody(config, t)),
          )
          .timeout(timeout);
      if (res.statusCode == 200) {
        final data = jsonDecode(utf8.decode(res.bodyBytes));
        if (data is Map<String, dynamic>) route = parseJevAnswers(data);
      }
    } catch (_) {
      // 超时 / 网络 / 格式：回本地规则。错误里可能带凭据，不上抛、不记日志。
      route = null;
    }
    try {
      client.close();
    } catch (_) {
      // 关不掉也不影响结论
    }
    if (route == null) {
      _downUntil[configKey] = DateTime.now().add(cooldown);
      return null;
    }
    _cache[key] = route;
    while (_cache.length > maxCache) {
      _cache.remove(_cache.keys.first);
    }
    return route;
  }
}
