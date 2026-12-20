import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:http/http.dart' as http;

import 'ai_board_mode.dart';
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
const _boardRules =
    '''输出 JSON Lines（每行一个完整对象，行尾换行），不用数组、Markdown 或任何额外文字。最后一行 {"done":true}。
每步格式：{"title":"标题（20字内）","caption":"一句通俗解释（76字内）","marks":[{"kind":"line","color":"white","points":[[45,65],[285,65],[285,209],[45,209],[45,65]]}]}。
所有步骤共用一张 360×260 的板，左上为原点，允许 x=18..342、y=18..242；旧线和字仍在，只追加新笔迹，不重复描旧图。
每步 1–6 个 marks，颜色只用 white/yellow/blue。kind 为 line（折线，2–8 个点；闭合则首尾相同）、arrow（起点和终点）、label（一个居中坐标，并带 text 字段，最长 12 字）、ellipse（外接框左上、右下）、curve（三次贝塞尔，起点、两个控制点、终点；可追加一段的两个控制点和终点）。保留留白，预留位置给后续变化。''';

String _promptFor(AiBoardMode mode) => switch (mode) {
      AiBoardMode.draw =>
        '''你是中文粉笔画师。按用户要求用 1 到 4 个步骤画一幅辨识度高的简笔画，而不是讲解题目。先轮廓，再关键特征，最后按需补色或用线条强调。用 ellipse 和 curve 表现曲线。不要把主体名称写出来当作画。只画新的临时板，不假设存在旧图。
$_boardRules''',
      _ =>
        '''你是中文板书老师。用 2 到 4 个简短步骤解释一个能用几何图或分格图说明的问题。解释为什么，不只给答案。若不适合用图，输出 {"unsupported":true}。不要猜缺失的题目条件。对齐同一条线上的坐标，严谨检查分格、数量、边长和面积。
$_boardRules''',
    };

enum LessonDelivery { streaming, buffered }

/// 模型接入点：HTTP 与将来的端侧适配器都只向播放器交付完整的板书步骤。
abstract interface class VisualLessonTransport {
  LessonDelivery? get delivery;
  Stream<LessonStep> generate(String question,
      {AiBoardMode mode = AiBoardMode.explain});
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
  LessonDelivery? get delivery => _delivery;
  LessonDelivery? _delivery;

  @override
  void cancel() {
    if (!_abort.isCompleted) _abort.complete();
    _client?.close();
    _client = null;
  }

  @override
  Stream<LessonStep> generate(String question,
      {AiBoardMode mode = AiBoardMode.explain}) async* {
    if (_abort.isCompleted) return;
    if (mode != AiBoardMode.draw && mode != AiBoardMode.explain) {
      throw const FormatException('此通道只能生成临时板的画图或图解');
    }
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
            'Accept': 'text/event-stream, application/json;q=0.8',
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
              {'role': 'system', 'content': _promptFor(mode)},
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
      var bytes = 0;
      final input = response.stream.timeout(idle).map((chunk) {
        bytes += chunk.length;
        if (bytes > 256 * 1024 || clock.elapsed > const Duration(seconds: 90)) {
          throw const FormatException('讲解流超过大小或时长限制');
        }
        return chunk;
      });
      final records = _LessonRecords(mode);
      final contentType =
          (response.headers['content-type'] ?? '').toLowerCase();
      if (contentType.startsWith('application/json')) {
        // 有些兼容端点忽略 stream=true。只消费这次响应；完整校验后才本地回放。
        _delivery = LessonDelivery.buffered;
        final packet =
            _object(await utf8.decoder.bind(input).join(), limit: 256 * 1024);
        final choice = _choice(packet);
        final message = choice?['message'];
        final content = message is Map ? message['content'] : null;
        if (content is! String || choice?['finish_reason'] != 'stop') {
          throw const FormatException('模型未返回完整的板书');
        }
        final steps = records.add(content, ended: true).toList();
        records.checkDone();
        for (final step in steps) {
          if (_abort.isCompleted) return;
          yield step;
        }
        return;
      }
      if (!contentType.startsWith('text/event-stream')) {
        throw const FormatException('模型端点没有返回兼容的 SSE 或 JSON 响应');
      }
      _delivery = LessonDelivery.streaming;
      await for (final event in _sseData(input)) {
        if (_abort.isCompleted) return;
        final packet =
            event == '[DONE]' ? null : _object(event, limit: 256 * 1024);
        if (packet?['error'] != null) {
          throw const FormatException('模型返回了无效的流式数据');
        }
        final choice = _choice(packet);
        final delta = choice?['delta'];
        final content = delta is Map ? delta['content'] : null;
        final reason = choice?['finish_reason'];
        final ended = event == '[DONE]' || reason == 'stop';
        for (final step in records.add(content is String ? content : '',
            ended: ended, allowDone: reason == null || ended)) {
          if (_abort.isCompleted) return;
          yield step;
        }
        if (records.done) return;
        if (ended || reason != null) break;
      }
      if (!_abort.isCompleted) records.checkDone();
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

Map? _choice(Map<String, dynamic>? packet) {
  final choices = packet?['choices'];
  return choices is List && choices.isNotEmpty && choices.first is Map
      ? choices.first as Map
      : null;
}

class _LessonRecords {
  _LessonRecords(this.mode);
  final AiBoardMode mode;
  String _pending = '';
  int _steps = 0;
  bool done = false;

  Iterable<LessonStep> add(String content,
      {bool ended = false, bool allowDone = true}) sync* {
    _pending += content;
    if (ended) _pending += '\n'; // 正常结束可补齐最后一条记录的换行。
    int split;
    while ((split = _pending.indexOf('\n')) >= 0) {
      final row = _pending.substring(0, split).trim();
      _pending = _pending.substring(split + 1);
      if (row.isEmpty) continue;
      final data = _object(row);
      if (data.length == 1 && data['done'] == true) {
        final minSteps = mode == AiBoardMode.draw ? 1 : 2;
        if (!allowDone || _steps < minSteps || _pending.trim().isNotEmpty) {
          throw const FormatException('板书没有按要求完整结束');
        }
        done = true;
        return;
      }
      if (data['unsupported'] == true && _steps == 0) {
        throw const FormatException('这个请求不适合当前的单板绘图，请换个简单例子');
      }
      if (_steps >= _maxSteps) throw const FormatException('板书超过四步');
      final step = _parseStep(data);
      _steps++;
      yield step;
    }
    if (_pending.length > 4096) throw const FormatException('单步板书过长');
  }

  void checkDone() {
    if (!done) throw const FormatException('板书生成中断，未收到完整的结束标记');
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
      'ellipse' => coords.length == 2,
      'curve' => coords.length == 4 || coords.length == 7,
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
    if (kind == 'ellipse' &&
        (points.last.dx - points.first.dx < 2 ||
            points.last.dy - points.first.dy < 2)) {
      throw error;
    }
    marks.add((
      kind: kind,
      color: color,
      points: List.unmodifiable(points),
      text: kind == 'label' ? checkedText(mark['text'], 12) : null,
    ));
  }
  return (title: title, caption: caption, marks: List.unmodifiable(marks));
}
