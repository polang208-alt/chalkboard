import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:http/http.dart' as http;

import 'ai_config.dart';
import 'ai_dialect.dart';
import 'http_ai_transport.dart' show normalizeChatUrl;

typedef LessonMark = ({
  String kind,
  String color,
  List<Offset> points,
  String? text
});
typedef LessonStep = ({String title, String caption, List<LessonMark> marks});

const visualLessonExample = '为什么分数乘法 1/2 × 1/3 等于 1/6？用一个长方形的分格解释。';
const _maxSteps = 4;
const _prompt =
    '''你是中文板书老师。用 2 到 4 个简短步骤解释一个能用几何图或分格图说明的问题。解释为什么，不只给答案。若不适合用图，输出 {"unsupported":true}。不要猜缺失的题目条件。
输出 JSON Lines（每行一个完整对象，行尾换行），不用数组、Markdown 或任何额外文字。最后一行 {"done":true}。
每步格式：{"title":"标题（20字内）","caption":"一句通俗解释（76字内）","marks":[{"kind":"line","color":"white","points":[[45,65],[285,65],[285,209],[45,209],[45,65]]}]}。
全课共用一张 360×260 的板，左上为原点，允许 x=18..342、y=18..242；旧线和字仍在，只追加新笔迹，不重复描旧图。预留位置给后续变化和标注。
每步 1–6 个 marks，颜色只用 white/yellow/blue。kind 为 line（折线，2–8 个点；闭合则首尾相同）、arrow（起点和终点）、label（一个居中坐标，并带 text 字段，最长 12 字）。最后一步可以只写短公式。对齐同一条线上的坐标，保留干净留白，突出每一步改变的位置。严谨检查分格、数量、边长和面积。''';

abstract interface class VisualLessonTransport {
  Stream<LessonStep> generate(String question);
  void cancel();
}

/// 一次 OpenAI 兼容 SSE 请求。只传当前输入，不读取项目或板面；不静默换端点或重试。
class HttpVisualLessonTransport implements VisualLessonTransport {
  HttpVisualLessonTransport(this.config,
      {http.Client Function()? clientFactory})
      : _clientFactory = clientFactory ?? http.Client.new;

  final AiConfig config;
  final http.Client Function() _clientFactory;
  final _abort = Completer<void>();
  http.Client? _client;

  @override
  void cancel() {
    if (!_abort.isCompleted) _abort.complete();
    _client?.close();
    _client = null;
  }

  @override
  Stream<LessonStep> generate(String question) async* {
    if (_abort.isCompleted) return;
    final text = question.trim();
    if (text.isEmpty || text.runes.length > 240) {
      throw const FormatException('请输入 1–240 字的题目');
    }
    final uri = Uri.tryParse(normalizeChatUrl(config.endpoint));
    if (uri == null ||
        !{'https', 'http'}.contains(uri.scheme) ||
        uri.host.isEmpty) {
      throw const FormatException('请在设置里填写有效的模型端点');
    }
    final dialect = AiDialectCache.get(config.endpoint, config.model);
    final budgetField = switch (dialect?.maxTokens) {
      MaxTokensField.maxCompletionTokens => 'max_completion_tokens',
      MaxTokensField.none => null,
      _ => 'max_tokens',
    };
    final request =
        http.AbortableRequest('POST', uri, abortTrigger: _abort.future)
          ..followRedirects = false
          ..headers.addAll({
            'Content-Type': 'application/json',
            'Accept': 'text/event-stream',
            if (config.apiKey.isNotEmpty)
              'Authorization': 'Bearer ${config.apiKey}',
          })
          ..body = jsonEncode({
            'model': config.model,
            'stream': true,
            if (budgetField != null)
              budgetField: math.min(config.maxOutputTokens ?? 4096, 4096),
            if (dialect?.thinkingFields == true)
              ...thinkingRequestFields(config.thinking),
            'messages': [
              {'role': 'system', 'content': _prompt},
              {'role': 'user', 'content': text},
            ],
          });

    final client = _client = _clientFactory();
    final clock = Stopwatch()..start();
    const idle = Duration(seconds: 30);
    try {
      final response = await client.send(request).timeout(idle);
      if (_abort.isCompleted) return;
      if (response.statusCode != 200) {
        throw FormatException('模型端点拒绝请求（HTTP ${response.statusCode}）');
      }
      if (!(response.headers['content-type'] ?? '')
          .toLowerCase()
          .startsWith('text/event-stream')) {
        throw const FormatException('此端点没有返回 SSE 流，请更换兼容端点');
      }

      var bytes = 0;
      final input = response.stream.timeout(idle).map((chunk) {
        bytes += chunk.length;
        if (bytes > 256 * 1024 || clock.elapsed > const Duration(seconds: 90)) {
          throw const FormatException('讲解流超过大小或时长限制');
        }
        return chunk;
      });
      var pending = '';
      var steps = 0;
      await for (final event in _sseData(input)) {
        if (_abort.isCompleted) return;
        final packet =
            event == '[DONE]' ? null : _object(event, limit: 256 * 1024);
        if (packet?['error'] != null) {
          throw const FormatException('模型返回了无效的流式数据');
        }
        final choices = packet?['choices'];
        final choice =
            choices is List && choices.isNotEmpty ? choices.first : null;
        final delta = choice is Map ? choice['delta'] : null;
        final content = delta is Map ? delta['content'] : null;
        final reason = choice is Map ? choice['finish_reason'] : null;
        final ended = event == '[DONE]' || reason == 'stop';
        if (content is String) pending += content;
        if (ended) pending += '\n'; // 正常结束可补齐最后一条记录的换行。
        int split;
        while ((split = pending.indexOf('\n')) >= 0) {
          final row = pending.substring(0, split).trim();
          pending = pending.substring(split + 1);
          if (row.isEmpty) continue;
          final data = _object(row);
          if (data.length == 1 &&
              data['done'] == true &&
              steps >= 2 &&
              (reason == null || ended)) {
            return;
          }
          if (data['unsupported'] == true && steps == 0) {
            throw const FormatException('这道题不适合当前的单板图解，请试试面积或分数题');
          }
          if (steps >= _maxSteps) throw const FormatException('讲解超过四步');
          final step = _parseStep(data);
          steps++;
          if (_abort.isCompleted) return;
          yield step;
        }
        if (pending.length > 4096) throw const FormatException('单步讲解过长');
        if (reason != null && reason != 'stop') break;
        if (ended) break;
      }
      if (!_abort.isCompleted) throw const FormatException('讲解中断，未收到完整的结束标记');
    } on TimeoutException {
      throw const FormatException('等待模型超时，请重试');
    } finally {
      if (identical(_client, client)) {
        _client = null;
        client.close();
      }
    }
  }
}

/// SSE 事件以空行分隔；UTF-8 可能横跨多个网络分块。
Stream<String> _sseData(Stream<List<int>> input) async* {
  final lines = <String>[];
  await for (final line
      in input.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.isEmpty) {
      if (lines.isNotEmpty) {
        yield lines.join('\n');
        lines.clear();
      }
    } else if (line.startsWith('data:')) {
      final value = line.substring(5);
      lines.add(value.startsWith(' ') ? value.substring(1) : value);
    }
  }
}

Map<String, dynamic> _object(String row, {int limit = 4096}) {
  if (row.length <= limit) {
    try {
      final value = jsonDecode(row);
      if (value is Map<String, dynamic>) return value;
    } on FormatException {
      // 不把模型的原始文本拼进用户可见错误。
    }
  }
  throw const FormatException('模型未返回完整的单步 JSON');
}

LessonStep _parseStep(Map<String, dynamic> data) {
  const error = FormatException('模型返回的步骤或图形不符合单板规范');
  String checkedText(Object? value, int limit) {
    if (value is! String ||
        value.trim().isEmpty ||
        value.runes.length > limit ||
        value.contains(RegExp(r'[\x00-\x1F\x7F]'))) {
      throw error;
    }
    return value.trim();
  }

  final raw = data['marks'];
  if (raw is! List || raw.isEmpty || raw.length > 6) throw error;
  final title = checkedText(data['title'], 20);
  final caption = checkedText(data['caption'], 76);
  final marks = <LessonMark>[];
  for (final mark in raw) {
    if (mark is! Map) throw error;
    final kind = mark['kind'];
    final color = mark['color'];
    final coords = mark['points'];
    if (kind is! String ||
        color is! String ||
        !{'white', 'yellow', 'blue'}.contains(color) ||
        coords is! List) {
      throw error;
    }
    final validLength = switch (kind) {
      'line' => coords.length >= 2 && coords.length <= 8,
      'arrow' => coords.length == 2,
      'label' => coords.length == 1,
      _ => false,
    };
    if (!validLength) throw error;
    final points = <Offset>[];
    for (final pair in coords) {
      if (pair is! List || pair.length != 2) throw error;
      final x = pair[0];
      final y = pair[1];
      if (x is! num ||
          y is! num ||
          !x.isFinite ||
          !y.isFinite ||
          x < 18 ||
          x > 342 ||
          y < 18 ||
          y > 242) {
        throw error;
      }
      points.add(Offset(x.toDouble(), y.toDouble()));
    }
    if (kind != 'label' && points.every((p) => p == points.first)) throw error;
    marks.add((
      kind: kind,
      color: color,
      points: List.unmodifiable(points),
      text: kind == 'label' ? checkedText(mark['text'], 12) : null,
    ));
  }
  return (title: title, caption: caption, marks: List.unmodifiable(marks));
}
