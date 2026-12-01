import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import 'ai_collaborator.dart';
import 'ai_config.dart';
import 'board_capture.dart';
import 'mark_gesture.dart';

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
/// 请求 = 系统提示（坐标契约 + 回应规则）+ 用户消息（标记语义 + 黑板截图）；
/// 响应 = 模型输出 JSON strokes（图片像素坐标）→ toWorld 映射回黑板。
///
/// web 端浏览器直连要求端点支持 CORS（OpenRouter 已知支持；OpenAI 官方端点
/// 会拦截浏览器请求）。iOS/桌面原生无此限制。
class HttpAiTransport implements AiTransport {
  final AiConfig config;
  HttpAiTransport(this.config);

  @override
  bool get wantsImage => true;

  @override
  Future<AiReply> complete(AiRequest request) async {
    try {
      return await _completeWith(request);
    } on AiHttpException catch (e) {
      // 部分模型/端点不接受图片消息：剥掉截图按纯文本重试一次
      if (request.image != null &&
          (e.status == 400 || e.status == 415 || e.status == 422 ||
              e.status == 501)) {
        return _completeWith(AiRequest(
          bounds: request.bounds,
          strokes: request.strokes,
          prompt: request.prompt,
          mark: request.mark,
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

  Future<AiReply> _completeWith(AiRequest request) async {
    final res = await _post(
      normalizeChatUrl(config.endpoint),
      buildChatBody(config, request),
      timeout: const Duration(seconds: 90),
    );
    final content = extractContent(res);
    return parseModelReply(content, request.image);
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
      throw AiHttpException(
          -1, '网络错误：$e（web 端最常见原因：端点不支持浏览器 CORS 直连）');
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

/// 从 chat/completions 响应提取 assistant 文本。
/// 兼容：content 为分段数组（部分端点）、content 为空时退到 reasoning 文本。
String extractContent(http.Response res) {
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
  final msg = (choices.first as Map)['message'];
  if (msg is! Map) return '';
  final content = msg['content'];
  if (content is List) {
    return [
      for (final p in content)
        if (p is Map && p['text'] != null) p['text'].toString()
    ].join();
  }
  if (content != null && content.toString().trim().isNotEmpty) {
    return content.toString();
  }
  // reasoning 型模型：content 空，正文在推理字段里
  for (final k in ['reasoning', 'reasoning_content']) {
    final v = msg[k];
    if (v != null && v.toString().trim().isNotEmpty) return v.toString();
  }
  return '';
}

/// 组装 chat/completions 请求体。
Map<String, dynamic> buildChatBody(AiConfig config, AiRequest request) {
  final img = request.image;
  final userText = StringBuffer()
    ..writeln(describeMarkFor(request.mark, img))
    ..writeln('人类笔画数：${request.strokes.length}（见截图）')
    ..writeln('请按系统指令回应。');
  final dynamic userContent = img != null
      ? <Map<String, dynamic>>[
          {'type': 'text', 'text': userText.toString()},
          {
            'type': 'image_url',
            'image_url': {'url': 'data:image/png;base64,${img.base64Png}'},
          },
        ]
      : userText.toString();
  return <String, dynamic>{
    'model': config.model,
    'max_tokens': 2048,
    'temperature': 0.6,
    'messages': <Map<String, dynamic>>[
      {'role': 'system', 'content': systemPromptFor(request, img)},
      {'role': 'user', 'content': userContent},
    ],
  };
}

String systemPromptFor(AiRequest request, CapturedBoard? img) {
  final b = request.bounds;
  final coord = img != null
      ? '随附图片是这块黑板区域的截图，尺寸 ${img.pxW}x${img.pxH} 像素。'
          '你的 strokes points 坐标必须使用【图片像素坐标】：左上角 (0,0)，'
          '右下角 (${img.pxW},${img.pxH})，应用会自动映射回黑板。'
      : '本次没有截图（黑板无人类内容）。strokes points 直接使用世界坐标，'
          '标记位于 ${b == null ? '未知区域' : 'x${b.left.round()}~${b.right.round()} y${b.top.round()}~${b.bottom.round()}'}。';
  return '你是智能黑板上的 AI 协作者，与人类共用粉笔在同一块黑板上书写。'
      '人类刚画了一个指令标记，请理解并回应。\n'
      '坐标系契约：$coord\n'
      '回应规则：\n'
      '1. 绝不覆盖人类已画的内容——你的笔画只画在标记附近的空白处\n'
      '2. 默认用青色 "#9FD8E8"（AI 身份色），size 取 4.5~8\n'
      '3. 总笔画数 ≤ 12，每笔 2~40 个点\n'
      '4. 可以画：对勾✓（正确）、叉✗（错误）、下划线、虚线圈注、箭头、'
      '简单示意图、少量手写式文字笔画\n'
      '5. note 字段用一句中文说明你的回应\n\n'
      '输出格式：只输出一个 JSON 对象，不要 markdown 代码块、不要任何解释文字：\n'
      '{"strokes":[{"color":"#9FD8E8","size":5,"points":[[12.5,30.0],[40.0,55.5]]}],'
      '"note":"一句话说明"}\n'
      '注意：points 必须是【数对嵌套数组】[[x,y],[x,y],…]（每个点是二元数组），'
      '不要输出扁平数字序列 [x,y,x,y,…]，否则无法解析。';
}

String describeMarkFor(MarkGesture? mark, CapturedBoard? img) {
  if (mark == null) {
    return '指令：无标记（整体查看黑板内容，给出圈注与简评）。';
  }
  String coord(ui.Offset world) {
    final p = img == null ? world : img.toPx(world);
    final sys = img == null ? '世界' : '像素';
    return '(${p.dx.toStringAsFixed(0)}, ${p.dy.toStringAsFixed(0)})（$sys坐标）';
  }

  switch (mark.kind) {
    case MarkKind.circle:
      return '指令：圈选——人类圈住了一块内容，请你关注/回答这块内容。'
          '圈中心在 ${coord(mark.region.center)}。';
    case MarkKind.question:
      return '指令：校验——人类质疑标记附近的内容是否正确。请检查：正确则在旁边画对勾，'
          '错误则画叉并在旁边给出修正。标记末端在 ${coord(mark.anchor)}。';
    case MarkKind.arrow:
      final d = mark.direction ?? const ui.Offset(1, 0);
      return '指令：延伸——请沿箭头指向的方向继续书写/补全（如接续公式、延展草图）。'
          '箭头尖端在 ${coord(mark.anchor)}，方向约 '
          '(${d.dx.toStringAsFixed(1)}, ${d.dy.toStringAsFixed(1)})。';
    case MarkKind.cross:
      return '指令：替代——人类想要一个不同的方案。请在旁边空白处画出你的替代思路。'
          '交叉点在 ${coord(mark.anchor)}。';
  }
}

/// 解析模型输出：[raw] assistant 文本；[img] 截图（非空则像素坐标映射回世界）。
AiReply parseModelReply(String raw, CapturedBoard? img) {
  final block = extractJsonBlock(raw); // 失败时异常自带原文摘录
  final dynamic decoded;
  try {
    decoded = jsonDecode(block);
  } catch (_) {
    throw FormatException('JSON 解析失败：${_excerpt(raw)}');
  }
  if (decoded is! Map) {
    throw FormatException('JSON 不是对象：${_excerpt(raw)}');
  }
  final map = decoded;
  final list = map['strokes'];
  if (list is! List) {
    throw FormatException('模型输出缺少 strokes 数组：${_excerpt(raw)}');
  }
  final specs = <AiStrokeSpec>[];
  for (final e in list.take(40)) {
    if (e is! Map) continue;
    final color = parseStrokeColor(e['color']);
    var size = 5.0;
    final sz = e['size'];
    if (sz is num) size = sz.toDouble().clamp(1.0, 40.0);
    final ptsRaw = e['points'];
    if (ptsRaw is! List) continue;
    final pts = parsePoints(ptsRaw);
    if (pts.length < 2) continue;
    specs.add(AiStrokeSpec(
      color: color,
      size: size,
      points: [for (final p in pts) img?.toWorld(p) ?? p],
    ));
  }
  if (specs.isEmpty) {
    throw FormatException('模型输出的 strokes 无有效笔画：${_excerpt(raw)}');
  }
  var note = (map['note'] ?? '').toString().trim();
  if (note.isEmpty) note = '（模型未提供说明）';
  return AiReply(strokes: specs, note: note);
}

/// 坐标解析容错：模型输出的 points 有三种常见变体，全部接受。
/// 1. `[[x,y],[x,y],…]` 嵌套数对（schema 原生）
/// 2. `[x,y,x,y,…]` 扁平数字序列（真模型高发：v0.4.1 用户真机实锤）→两两配对
/// 3. `[{"x":…,"y":…},…]` 字典点
List<ui.Offset> parsePoints(List raw) {
  // 扁平数字序列：两两配对（奇数长度丢弃末位单数）
  if (raw.isNotEmpty && raw.every((p) => p is num)) {
    final out = <ui.Offset>[];
    for (var i = 0; i + 1 < raw.length; i += 2) {
      out.add(ui.Offset(
          (raw[i] as num).toDouble(), (raw[i + 1] as num).toDouble()));
    }
    return out;
  }
  final out = <ui.Offset>[];
  for (final p in raw.take(400)) {
    if (p is List && p.length >= 2 && p[0] is num && p[1] is num) {
      out.add(ui.Offset((p[0] as num).toDouble(), (p[1] as num).toDouble()));
    } else if (p is Map) {
      final x = p['x'];
      final y = p['y'];
      if (x is num && y is num) {
        out.add(ui.Offset(x.toDouble(), y.toDouble()));
      }
    }
  }
  return out;
}

/// 颜色解析：#RRGGBB / #AARRGGBB / int，失败回退 AI 青色。
ui.Color parseStrokeColor(dynamic v) {
  if (v is String) {
    var s = v.trim();
    if (s.startsWith('#')) s = s.substring(1);
    if (s.length == 6) {
      final i = int.tryParse('FF$s', radix: 16);
      if (i != null) return ui.Color(i);
    } else if (s.length == 8) {
      final i = int.tryParse(s, radix: 16);
      if (i != null) return ui.Color(i);
    }
  }
  if (v is int) return ui.Color(v);
  return const ui.Color(0xFF9FD8E8); // AI 身份色兜底
}

/// 从模型文本中提取 JSON 对象（剥 markdown 围栏/散文，字符串感知配对）。
String extractJsonBlock(String raw) {
  var s = raw.trim();
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```');
  final m = fence.firstMatch(s);
  if (m != null) s = m.group(1)!.trim();
  final start = s.indexOf('{');
  if (start < 0) throw FormatException('输出中没有 JSON 对象：${_excerpt(s)}');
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
