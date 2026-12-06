import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import 'ai_collaborator.dart';
import 'ai_config.dart';
import 'ai_task.dart';
import 'board_capture.dart';

/// AI HTTP 异常（状态码 + 响应体摘录）。
class AiHttpException implements Exception {
  final int status;
  final String body;
  const AiHttpException(this.status, this.body);

  @override
  String toString() => body.isEmpty ? 'HTTP $status' : 'HTTP $status: $body';
}

/// 真实 AI 通道：OpenAI 兼容 chat/completions
/// （OpenRouter / SiliconFlow / DeepSeek / Ollama / vLLM …通用）。
///
/// v0.5 协议：模型只输出【变换指令 JSON】（understanding + actions + note），
/// 几何全部由本地执行——坐标是区域级（框住哪些内容），容错高。
///
/// web 端浏览器直连要求端点支持 CORS（实测：OpenRouter ✓ SiliconFlow ✓
/// DeepSeek ✓ Moonshot ✓；OpenAI 官方端点非官方支持姿势）。iOS 无此限制。
class HttpAiTransport implements AiTransport {
  final AiConfig config;
  HttpAiTransport(this.config);

  @override
  bool get wantsImage => true;

  @override
  Future<TransformPlan> planFor(AiRequest request) async {
    try {
      return await _planWith(request);
    } on AiHttpException catch (e) {
      // 部分模型/端点不接受图片消息：剥掉截图按纯文本重试一次
      if (request.image != null &&
          (e.status == 400 ||
              e.status == 415 ||
              e.status == 422 ||
              e.status == 501)) {
        return _planWith(AiRequest(
          bounds: request.bounds,
          strokes: request.strokes,
          task: request.task,
        ));
      }
      rethrow;
    }
  }

  /// 设置页"测试连接"：最小请求验证端点/密钥/模型。
  Future<String> ping() async {
    final res = await _post(
      normalizeChatUrl(config.endpoint),
      <String, dynamic>{
        'model': config.model,
        'max_tokens': 16,
        'messages': [
          {'role': 'user', 'content': '连通性测试：只回复两个字符 OK'},
        ],
      },
      timeout: const Duration(seconds: 30),
    );
    return extractContent(res);
  }

  Future<TransformPlan> _planWith(AiRequest request) async {
    final res = await _post(
      normalizeChatUrl(config.endpoint),
      buildChatBody(config, request),
      timeout: const Duration(seconds: 90),
    );
    final content = extractContent(res);
    return parseTransformPlan(content, request.image);
  }

  Future<http.Response> _post(String url, Map<String, dynamic> body,
      {required Duration timeout}) async {
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (config.apiKey.isNotEmpty) {
      headers['Authorization'] = 'Bearer ${config.apiKey}';
    }
    try {
      final res = await http
          .post(Uri.parse(url), headers: headers, body: jsonEncode(body))
          .timeout(timeout);
      if (res.statusCode != 200) {
        throw AiHttpException(res.statusCode,
            res.body.length > 300 ? res.body.substring(0, 300) : res.body);
      }
      return res;
    } on AiHttpException {
      rethrow;
    } on TimeoutException {
      throw const AiHttpException(-1, '请求超时（模型或网络无响应）');
    } on http.ClientException catch (e) {
      throw AiHttpException(-1, '网络错误：$e（web 端最常见原因：端点不支持浏览器 CORS 直连）');
    }
  }
}

// ---------------------------------------------------------------------------
// 以下纯函数（无副作用）——单测覆盖；生产路径与测试路径共用。
// ---------------------------------------------------------------------------

/// 端点归一化：基地址 → 完整 chat/completions URL。
String normalizeChatUrl(String endpoint) {
  var e = endpoint.trim();
  while (e.endsWith('/')) {
    e = e.substring(0, e.length - 1);
  }
  if (e.endsWith('/chat/completions')) return e;
  return '$e/chat/completions';
}

/// assistant 文本的细分结果，用于区分「模型只给了推理、没给正文」。
class AssistantText {
  /// 正文（可能为空）。
  final String content;

  /// 推理字段（reasoning / reasoning_content）。
  final String reasoning;

  const AssistantText(this.content, this.reasoning);

  /// content 为空、只有推理内容——JSON 契约必然不满足，需要明确报出来。
  bool get reasoningOnly =>
      content.trim().isEmpty && reasoning.trim().isNotEmpty;
}

/// 从 chat/completions 响应提取 assistant 正文与推理文本。
AssistantText extractAssistantText(http.Response res) {
  final Map<String, dynamic> data;
  try {
    data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  } catch (_) {
    throw const FormatException('响应不是 JSON');
  }
  final choices = data['choices'];
  if (choices is! List || choices.isEmpty) {
    final err = data['error'];
    throw FormatException('响应无 choices${err != null ? '（$err）' : ''}');
  }
  final first = choices.first;
  if (first is! Map) {
    throw const FormatException('响应 choices[0] 不是 JSON 对象');
  }
  final msg = first['message'];
  if (msg is! Map) return const AssistantText('', '');
  final content = msg['content'];
  if (content is List) {
    return AssistantText(
      [
        for (final p in content)
          if (p is Map && p['text'] != null) p['text'].toString()
      ].join(),
      _reasoningOf(msg),
    );
  }
  if (content != null && content.toString().trim().isNotEmpty) {
    return AssistantText(content.toString(), _reasoningOf(msg));
  }
  return AssistantText('', _reasoningOf(msg));
}

String _reasoningOf(Map msg) {
  for (final k in ['reasoning', 'reasoning_content']) {
    final v = msg[k];
    if (v != null && v.toString().trim().isNotEmpty) return v.toString();
  }
  return '';
}

/// 从 chat/completions 响应提取 assistant 文本。
/// 兼容：content 为分段数组（部分端点）、content 为空时退到 reasoning 文本。
String extractContent(http.Response res) {
  final t = extractAssistantText(res);
  if (t.content.trim().isNotEmpty) return t.content;
  return t.reasoning; // 兼容旧通道：没有正文时用推理文本
}

/// 组装 chat/completions 请求体（变换指令协议）。
Map<String, dynamic> buildChatBody(AiConfig config, AiRequest request) {
  final img = request.image;
  final userText = StringBuffer()
    ..writeln('任务：${request.task.label}（${request.task.prompt}）')
    ..writeln(img != null
        ? '人类笔画数：${request.strokes.length}（整板截图见附图）'
        : '人类笔画数：${request.strokes.length}（本次无截图，坐标用世界坐标）')
    ..writeln('请按系统指令输出变换指令 JSON。');
  final dynamic userContent = img != null
      ? <Map<String, dynamic>>[
          {'type': 'text', 'text': userText.toString()},
          {
            'type': 'image_url',
            'image_url': {'url': 'data:image/png;base64,${img.base64Png}'},
          },
        ]
      : userText.toString();
  final thinking = thinkingRequestFields(config.thinking);
  return <String, dynamic>{
    'model': config.model,
    'max_tokens': config.thinking == ThinkingMode.on ? 4096 : 2048,
    'temperature': 0.4,
    ...thinking,
    'messages': <Map<String, dynamic>>[
      {'role': 'system', 'content': systemPromptFor(request)},
      {'role': 'user', 'content': userContent},
    ],
  };
}

String systemPromptFor(AiRequest request) {
  final img = request.image;
  final b = request.bounds;
  final coord = img != null
      ? '随附图片是整块黑板的截图，尺寸 ${img.pxW}x${img.pxH} 像素。'
          '所有坐标使用【图片像素坐标】：左上角 (0,0)，右下角 (${img.pxW},${img.pxH})。'
      : '本次没有截图。所有坐标使用世界坐标，内容范围 '
          'x${b?.left.round()}~${b?.right.round()} y${b?.top.round()}~${b?.bottom.round()}。';
  final taskHint = request.task == AiTask.organize
      ? '（整理建议：2~6 个 move + 1~2 个 divide；把相关内容归拢成分区，'
          '拉开不同主题间距）'
      : '（美化建议：2~5 个 box/underline + 0~2 个 arrow；框出重点、'
          '强调结论、连接有推导关系的内容）';
  return '你是智能黑板上的 AI 助理。用户在共享黑板上随手写了草稿，'
      '现在点了「${request.task.label}」按钮。$coord\n'
      '你只输出【变换指令 JSON】，应用会在本地执行几何：\n'
      '{\n'
      '  "understanding": "一句话：你看到板上是什么内容（要具体，'
      '用户靠它判断你是否看懂了）",\n'
      '  "actions": [\n'
      '    {"type":"move","from":[x,y,w,h],"to":[cx,cy],"label":"可选"},\n'
      '    {"type":"box","around":[x,y,w,h],"label":"可选"},\n'
      '    {"type":"underline","around":[x,y,w,h]},\n'
      '    {"type":"arrow","from":[x,y],"to":[x,y]},\n'
      '    {"type":"divide","at":y}\n'
      '  ],\n'
      '  "note": "一句话：你做了什么"\n'
      '}\n'
      '字段语义：rect 一律 [x,y,宽,高]；move.from = 要移动的内容区域，'
      'move.to = 该组移动后的中心点 $taskHint。\n'
      '硬性规则：\n'
      '1. 绝不输出 strokes/points 笔画坐标——几何由应用本地执行\n'
      '2. actions 最多 12 条\n'
      '3. 只输出 JSON 对象，不要 markdown 围栏、不要解释文字\n'
      '4. understanding 必须具体描述板上内容，不能是空话';
}

/// 解析模型输出为 TransformPlan。
/// [img] 非空时坐标按图片像素解析并映射回世界坐标（同 v0.4 截图约定）。
TransformPlan parseTransformPlan(String raw, CapturedBoard? img) {
  final block = extractJsonBlock(raw);
  final dynamic decoded;
  try {
    decoded = jsonDecode(block);
  } catch (_) {
    throw FormatException('JSON 解析失败：${_excerpt(raw)}');
  }
  if (decoded is! Map) {
    throw FormatException('JSON 不是对象：${_excerpt(raw)}');
  }
  final understanding = (decoded['understanding'] ?? '').toString().trim();
  final note = (decoded['note'] ?? '').toString().trim();
  final rawActions = decoded['actions'];
  if (rawActions is! List) {
    throw FormatException('模型输出缺少 actions 数组：${_excerpt(raw)}');
  }

  final bounds = img == null
      ? null
      : ui.Rect.fromLTWH(0, 0, img.pxW.toDouble(), img.pxH.toDouble());
  final actions = <TransformAction>[];
  for (final e in rawActions.take(24)) {
    if (e is! Map) continue;
    final a = _parseAction(e, bounds);
    if (a == null) continue;
    actions.add(img == null ? a : _mapActionToWorld(a, img));
  }
  // 空 actions 是合法结果（AI 判断无需改动），note 负责说明。
  return TransformPlan(
    understanding: understanding.isEmpty ? '（模型未说明理解）' : understanding,
    actions: actions,
    note: note.isEmpty ? '（模型未说明操作）' : note,
  );
}

/// 图片像素坐标 → 世界坐标（区域级指令整条映射）。
TransformAction _mapActionToWorld(TransformAction a, CapturedBoard img) {
  ui.Rect? rect(ui.Rect? r) => r == null
      ? null
      : ui.Rect.fromPoints(img.toWorld(r.topLeft), img.toWorld(r.bottomRight));
  ui.Offset? point(ui.Offset? p) => p == null ? null : img.toWorld(p);
  return TransformAction(
    kind: a.kind,
    from: rect(a.from),
    to: point(a.to),
    around: rect(a.around),
    arrowFrom: point(a.arrowFrom),
    arrowTo: point(a.arrowTo),
    at: a.at == null ? null : img.toWorld(ui.Offset(0, a.at!)).dy,
    label: a.label,
  );
}

TransformAction? _parseAction(Map e, ui.Rect? bounds) {
  final typeRaw = (e['type'] ?? '').toString().toLowerCase().trim();
  final kind = switch (typeRaw) {
    'move' || 'group' => TransformKind.move,
    'box' || 'rect' || '框' => TransformKind.box,
    'underline' || 'line' => TransformKind.underline,
    'arrow' => TransformKind.arrow,
    'divide' || 'separator' || 'divider' => TransformKind.divide,
    _ => null,
  };
  if (kind == null) return null;
  final label = e['label']?.toString();

  ui.Rect? rect = parseRectField(e, 'from') ?? parseRectField(e, 'around');
  ui.Offset? point = parsePointField(e, 'to');
  ui.Offset? arrowFrom = parsePointField(e, 'from');
  ui.Offset? arrowTo = parsePointField(e, 'to');
  double? at;
  final atRaw = e['at'];
  if (atRaw is num) at = atRaw.toDouble();

  if (bounds != null) {
    rect = clampRectTo(rect, bounds);
    point = clampPointTo(point, bounds);
    arrowFrom = clampPointTo(arrowFrom, bounds);
    arrowTo = clampPointTo(arrowTo, bounds);
    if (at != null) at = at.clamp(bounds.top, bounds.bottom).toDouble();
  }

  switch (kind) {
    case TransformKind.move:
      if (rect == null || point == null || rect.width < 4 || rect.height < 4) {
        return null;
      }
      return TransformAction(kind: kind, from: rect, to: point, label: label);
    case TransformKind.box:
    case TransformKind.underline:
      if (rect == null || rect.width < 4 || rect.height < 2) return null;
      return TransformAction(kind: kind, around: rect, label: label);
    case TransformKind.arrow:
      if (arrowFrom == null || arrowTo == null) {
        // 允许 from/around 矩形中心 → to 的简写
        if (rect != null && arrowTo != null) {
          arrowFrom = rect.center;
        } else {
          return null;
        }
      }
      return TransformAction(
          kind: kind, arrowFrom: arrowFrom, arrowTo: arrowTo);
    case TransformKind.divide:
      if (at == null) return null;
      return TransformAction(kind: kind, at: at);
  }
}

/// rect 解析容错：[x,y,w,h] 数组 / {"x","y","w","h"} / {"x","y","width","height"}。
/// 公开以便意图计划（intent_plan.dart）复用同一套容错解析。
ui.Rect? parseRectField(Map e, String key) {
  final v = e[key];
  if (v is List && v.length >= 4) {
    var ok = true;
    final n = <double>[];
    for (var i = 0; i < 4; i++) {
      if (v[i] is num) {
        n.add((v[i] as num).toDouble());
      } else {
        ok = false;
        break;
      }
    }
    if (ok && n[2] > 0 && n[3] > 0) {
      return ui.Rect.fromLTWH(n[0], n[1], n[2], n[3]);
    }
  }
  if (v is Map) {
    final x = _num(v, ['x', 'left']);
    final y = _num(v, ['y', 'top']);
    final w = _num(v, ['w', 'width']);
    final h = _num(v, ['h', 'height']);
    if (x != null && y != null && w != null && h != null && w > 0 && h > 0) {
      return ui.Rect.fromLTWH(x, y, w, h);
    }
  }
  return null;
}

/// 点解析容错：[x,y] / {"x","y"} / {"cx","cy"}。
/// 公开以便意图计划复用。
ui.Offset? parsePointField(Map e, String key) {
  final v = e[key];
  if (v is List && v.length >= 2 && v[0] is num && v[1] is num) {
    return ui.Offset((v[0] as num).toDouble(), (v[1] as num).toDouble());
  }
  if (v is Map) {
    final x = _num(v, ['x', 'cx']);
    final y = _num(v, ['y', 'cy']);
    if (x != null && y != null) return ui.Offset(x, y);
  }
  return null;
}

double? _num(Map m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v is num) return v.toDouble();
  }
  return null;
}

ui.Rect? clampRectTo(ui.Rect? r, ui.Rect bounds) {
  if (r == null) return null;
  final left = r.left.clamp(bounds.left - 8, bounds.right).toDouble();
  final top = r.top.clamp(bounds.top - 8, bounds.bottom).toDouble();
  final right = r.right.clamp(left + 1, bounds.right + 8).toDouble();
  final bottom = r.bottom.clamp(top + 1, bounds.bottom + 8).toDouble();
  if (right - left < 2 || bottom - top < 2) return null;
  return ui.Rect.fromLTRB(left, top, right, bottom);
}

ui.Offset? clampPointTo(ui.Offset? p, ui.Rect bounds) {
  if (p == null) return null;
  return ui.Offset(
    p.dx.clamp(bounds.left - 40, bounds.right + 40).toDouble(),
    p.dy.clamp(bounds.top - 40, bounds.bottom + 40).toDouble(),
  );
}

/// 从模型文本中提取 JSON 对象（剥 markdown 围栏/散文，字符串感知配对）。
String extractJsonBlock(String raw) {
  var s = raw.trim();
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```');
  final m = fence.firstMatch(s);
  if (m != null) s = m.group(1)!.trim();
  final start = s.indexOf('{');
  if (start < 0) {
    throw FormatException('输出中没有 JSON 对象：${_excerpt(s)}');
  }
  var depth = 0;
  var inStr = false;
  for (var i = start; i < s.length; i++) {
    final ch = s[i];
    if (inStr) {
      if (ch == r'\') {
        i++;
        continue;
      }
      if (ch == '"') inStr = false;
      continue;
    }
    if (ch == '"') {
      inStr = true;
    } else if (ch == '{') {
      depth++;
    } else if (ch == '}') {
      depth--;
      if (depth == 0) return s.substring(start, i + 1);
    }
  }
  throw FormatException('JSON 未闭合：${_excerpt(s)}');
}

String _excerpt(String s) {
  final t = s.trim();
  if (t.isEmpty) return '(模型返回了空内容)';
  return t.length > 200 ? '${t.substring(0, 200)}…' : t;
}
