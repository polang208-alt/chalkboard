import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:genkit/genkit.dart' as kit;
import 'package:genkit_openai/genkit_openai.dart' as compat;
import 'package:http/http.dart' as http;
import 'package:schemantic/schemantic.dart' show SchemanticType;

import 'ai_board_mode.dart';
import 'ai_budget.dart';
import 'ai_config.dart';
import 'ai_dialect.dart';

part 'visual_lesson_genkit.dart';

typedef LessonMark = ({
  String kind,
  String color,
  List<Offset> points,
  String? text,
});
typedef LessonStep = ({String title, String caption, List<LessonMark> marks});

const visualLessonExample = '为什么分数乘法 1/2 × 1/3 等于 1/6？用一个长方形的分格解释。';
const _maxSteps = 4;
const _idle = Duration(seconds: 30);
const _maxResponse = 256 * 1024;
const _drawOutputTokens = 4096;
const _explainOutputTokens = 16384;
const _explainRetryTokens = 32768;
const _boardRules =
    '''每步格式：{"title":"标题（32字内）","caption":"一句通俗解释（120字内）","marks":[{"kind":"line","color":"white","points":[[45,65],[285,65],[285,209],[45,209],[45,65]]}]}。
所有步骤共用一张 360×260 的板，左上为原点，允许 x=18..342、y=18..242；旧线和字仍在，只追加新笔迹，不重复描旧图。
每步 1–6 个 marks，颜色只用 white/yellow/blue。kind 为 line（折线，2–8 个点；闭合则首尾相同）、arrow（起点和终点）、label（一个居中坐标，并带 text 字段，最长 12 字）、ellipse（外接框左上、右下）、curve（三次贝塞尔，起点、两个控制点、终点；可追加一段的两个控制点和终点）。保留留白，预留位置给后续变化。''';

String _promptFor(AiBoardMode mode, {bool structured = false}) {
  final instructions = switch (mode) {
    AiBoardMode.draw =>
      '''你是中文粉笔画师。按用户要求用 1 到 4 个步骤画一幅辨识度高的简笔画，而不是讲解题目。先轮廓，再关键特征，最后按需补色或用线条强调。用 ellipse 和 curve 表现曲线。不要把主体名称写出来当作画。只画新的临时板，不假设存在旧图。
$_boardRules''',
    _ =>
      '''你是中文板书老师。优先用 2 到 3 个简短的关键步骤说明为什么，最多 4 步。每步一句说明、只添加必要的图元，不重复画已有线条；用整数坐标，省略装饰。不要猜缺失条件，核对分格、数量、边长和面积。直接输出板书，不写推导草稿或额外文字。
$_boardRules''',
  };
  return '$instructions\n${structured ? '只输出一个 JSON 对象，唯一的键是 steps，值是按顺序排列的步骤数组。不能用图说明时返回 {"steps":[]}。' : '只输出 JSON Lines（每行一个完整步骤对象），不写数组、Markdown 或结束标记。不能用图说明时只输出 {"unsupported":true}。'}';
}

enum LessonDelivery { streaming, buffered }

enum LessonFailureKind {
  unsupported,
  incompatible,
  invalidStep,
  incomplete,
  truncated,
  blocked,
  timeout,
  network,
  http,
}

/// 只记录原因与步骤号，不回显题目、凭据或未经处理的上游响应。
class LessonFailure extends FormatException {
  const LessonFailure(this.kind, String message, {this.status})
    : super(message);
  final LessonFailureKind kind;
  final int? status;
}

int _lessonOutputTokens(
  AiConfig config,
  AiBoardMode mode, {
  bool expanded = false,
}) {
  // 用户可以主动试更高档，不能被另一条请求曾经接受的小预算永久压住。
  if (config.maxOutputTokens case final explicit?) return explicit;
  final requested = mode == AiBoardMode.explain
      ? (expanded ? _explainRetryTokens : _explainOutputTokens)
      : _drawOutputTokens;
  final accepted = AiBudgetCache.get(config.endpoint, config.model);
  return accepted == null ? requested : math.min(requested, accepted);
}

String? _directBudgetField(AiConfig config) =>
    switch (AiDialectCache.get(config.endpoint, config.model)?.maxTokens) {
      MaxTokensField.maxCompletionTokens => 'max_completion_tokens',
      MaxTokensField.none => null,
      _ => 'max_tokens',
    };

void _checkTask(String text, AiBoardMode mode) {
  if (mode != AiBoardMode.draw && mode != AiBoardMode.explain) {
    throw const FormatException('此通道只能生成临时板的画图或图解');
  }
  if (text.isEmpty || text.runes.length > 240) {
    throw const FormatException('请输入 1–240 字的题目');
  }
}

Uri _lessonUrl(String endpoint) {
  final uri = Uri.tryParse(endpoint.trim());
  if (uri == null ||
      !{'https', 'http'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment) {
    throw const FormatException('请在设置里填写有效的模型端点');
  }
  final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
  return uri.replace(
    path: path.endsWith('/chat/completions') ? path : '$path/chat/completions',
  );
}

LessonFailure _httpFailure(int status) => LessonFailure(
  LessonFailureKind.http,
  '模型端点拒绝请求（HTTP $status）',
  status: status,
);

class _BudgetRejected extends LessonFailure {
  const _BudgetRejected(int status, {this.limit})
    : super(LessonFailureKind.http, '端点不接受请求的输出上限', status: status);

  final int? limit;
}

final _budgetFieldInError = RegExp(
  r'max_(?:completion_|output_)?tokens|output tokens?|输出.{0,10}(?:token|令牌)',
);
final _budgetRangeInError = RegExp(
  r'must be (?:less|at most|between|within|<=)|exceed|at most|too (?:large|high|many)|out of range|maximum (?:allowed|value|of)|超出|不得超过|最大值',
);
final _budgetInclusiveLimit = RegExp(
  r'between\s+[\d,]+\s+and\s+(\d[\d,]*)(?![\d,kKmM])|(?:<=|at most|maximum (?:allowed|value(?: is)?|of)|不得超过|最大值(?:为)?)\s*[:：]?\s*(\d[\d,]*)(?![\d,kKmM])',
);

/// 在有限的响应片段内识别明确的「预算超范围」，不把错误正文传给 UI。
Future<LessonFailure> _lessonHttpFailure(http.StreamedResponse response) async {
  final status = response.statusCode;
  if (status == 400 || status == 422) {
    try {
      final sample = <int>[];
      final clock = Stopwatch()..start();
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 2),
      )) {
        final remaining = 4096 - sample.length;
        sample.addAll(chunk.take(remaining));
        if (sample.length == 4096 ||
            clock.elapsed >= const Duration(seconds: 2)) {
          break;
        }
      }
      final text = utf8.decode(sample, allowMalformed: true).toLowerCase();
      if (_budgetFieldInError.hasMatch(text) &&
          _budgetRangeInError.hasMatch(text)) {
        final match = _budgetInclusiveLimit.firstMatch(text);
        final limit = int.tryParse(
          (match?.group(1) ?? match?.group(2) ?? '').replaceAll(',', ''),
        );
        return _BudgetRejected(status, limit: limit);
      }
    } catch (_) {
      // 原 HTTP 状态仍有效；不要把错误响应读不完变成另一次生成。
    }
  }
  return _httpFailure(status);
}

const _timeout = LessonFailure(LessonFailureKind.timeout, '等待模型超时，请重试');
const _network = LessonFailure(
  LessonFailureKind.network,
  '与模型端点的连接中断，请检查网络后重试',
);
const _incomplete = LessonFailure(LessonFailureKind.incomplete, '模型连接在正常结束前关闭');
const _truncated = LessonFailure(
  LessonFailureKind.truncated,
  '模型达到输出上限，后续步骤未生成完整',
);
const _blocked = LessonFailure(LessonFailureKind.blocked, '模型端点拦截了本次输出');
const _unsupported = LessonFailure(
  LessonFailureKind.unsupported,
  '这个请求没有生成可画的步骤，请试试较简单的图或题目',
);

void _checkFinish(Object? reason) {
  if (reason == 'stop') return;
  if (reason == 'length') throw _truncated;
  if (reason == 'content_filter') throw _blocked;
  throw _incomplete;
}

Stream<List<int>> _boundedBody(Stream<List<int>> body, Stopwatch clock) {
  var bytes = 0;
  return body.timeout(_idle).map((chunk) {
    bytes += chunk.length;
    if (bytes > _maxResponse || clock.elapsed > const Duration(seconds: 90)) {
      throw const LessonFailure(
        LessonFailureKind.truncated,
        '板书超过本次生成的大小或时长限制',
      );
    }
    return chunk;
  });
}

/// 模型接入点：HTTP 与将来的端侧适配器都只向播放器交付完整的板书步骤。
abstract interface class VisualLessonTransport {
  LessonDelivery? get delivery;
  Stream<LessonStep> generate(
    String question, {
    AiBoardMode mode = AiBoardMode.explain,
  });
  void cancel();
}

/// 最小 Chat Completions 子集，服务无 Key 和不支持 Genkit 请求字段的兼容端点。
class HttpVisualLessonTransport implements VisualLessonTransport {
  HttpVisualLessonTransport(
    this.config, {
    http.Client Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? http.Client.new,
       _budgetOverride = null;

  HttpVisualLessonTransport._attempt(
    this.config,
    this._clientFactory,
    this._budgetOverride,
  );

  final AiConfig config;
  final http.Client Function() _clientFactory;
  final int? _budgetOverride;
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
  Stream<LessonStep> generate(
    String question, {
    AiBoardMode mode = AiBoardMode.explain,
  }) async* {
    if (_abort.isCompleted) return;
    final text = question.trim();
    _checkTask(text, mode);
    final uri = _lessonUrl(config.endpoint);
    final dialect = AiDialectCache.get(config.endpoint, config.model);
    final budgetField = _directBudgetField(config);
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
              budgetField: _budgetOverride ?? _lessonOutputTokens(config, mode),
            if (dialect?.thinkingFields ?? true)
              ...thinkingRequestFields(config.thinking),
            'messages': [
              {'role': 'system', 'content': _promptFor(mode)},
              {'role': 'user', 'content': text},
            ],
          });

    final client = _client = _clientFactory();
    final clock = Stopwatch()..start();
    try {
      final response = await client.send(request).timeout(_idle);
      if (_abort.isCompleted) return;
      if (response.statusCode != 200) throw await _lessonHttpFailure(response);
      final input = _boundedBody(response.stream, clock);
      final records = _LessonRecords(mode);
      final contentType = (response.headers['content-type'] ?? '')
          .toLowerCase();
      if (contentType.startsWith('application/json')) {
        // 有些兼容端点忽略 stream=true。只消费这次响应；完整校验后才本地回放。
        _delivery = LessonDelivery.buffered;
        final content = await _bufferedContent(input);
        final steps = records.add(content, ended: true).toList();
        records.checkCount();
        for (final step in steps) {
          if (_abort.isCompleted) return;
          yield step;
        }
        return;
      }
      if (!contentType.startsWith('text/event-stream')) {
        throw const LessonFailure(
          LessonFailureKind.incompatible,
          '模型端点没有返回兼容的 SSE 或 JSON 响应',
        );
      }
      _delivery = LessonDelivery.streaming;
      await for (final event in _sseData(input)) {
        if (_abort.isCompleted) return;
        final packet = event == '[DONE]'
            ? null
            : _object(event, limit: _maxResponse);
        if (packet?['error'] != null) {
          throw const LessonFailure(LessonFailureKind.network, '模型端点报告流式生成失败');
        }
        final choice = _choice(packet);
        final delta = choice?['delta'];
        final content = delta is Map ? delta['content'] : null;
        final reason = choice?['finish_reason'];
        final ended = event == '[DONE]' || reason == 'stop';
        for (final step in records.add(
          content is String ? content : '',
          ended: ended,
        )) {
          if (_abort.isCompleted) return;
          yield step;
        }
        if (ended) {
          records.checkCount();
          return;
        }
        if (reason != null) _checkFinish(reason);
      }
      if (!_abort.isCompleted) throw _incomplete;
    } on TimeoutException {
      if (!_abort.isCompleted) throw _timeout;
    } on http.ClientException {
      if (!_abort.isCompleted) throw _network;
    } on LessonFailure {
      rethrow;
    } on FormatException {
      if (!_abort.isCompleted) {
        throw const LessonFailure(
          LessonFailureKind.incompatible,
          '模型端点返回了无法解析的响应',
        );
      }
    } finally {
      if (identical(_client, client)) {
        _client = null;
        client.close();
      }
    }
  }
}

Future<String> _bufferedContent(Stream<List<int>> input) async {
  final packet = _object(
    await utf8.decoder.bind(input).join(),
    limit: _maxResponse,
  );
  final choice = _choice(packet);
  final reason = choice?['finish_reason'];
  if (reason != null) _checkFinish(reason);
  final message = choice?['message'];
  final content = message is Map ? message['content'] : null;
  if (content is! String) throw _incomplete;
  return content;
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
  bool _legacyDone = false;

  Iterable<LessonStep> add(String content, {bool ended = false}) sync* {
    _pending += content;
    if (ended) _pending += '\n'; // 正常结束可补齐最后一条记录的换行。
    int split;
    while ((split = _pending.indexOf('\n')) >= 0) {
      final row = _pending.substring(0, split).trim();
      _pending = _pending.substring(split + 1);
      if (row.isEmpty ||
          row == '```' ||
          row == '```json' ||
          row == '```jsonl') {
        continue;
      }
      final stepNumber = _steps + 1;
      final Map<String, dynamic> data;
      try {
        data = _object(row);
      } on FormatException {
        throw _invalidStep(stepNumber, '步骤不是完整的 JSON 对象');
      }
      if (data.length == 1 && data['done'] == true) {
        _legacyDone = true; // 兼容旧格式，但模型正文不能作为网络结束信号。
        continue;
      }
      if (_legacyDone) throw _invalidStep(stepNumber, '结束标记后又出现新步骤');
      if (data['unsupported'] == true && _steps == 0) throw _unsupported;
      if (_steps >= _maxSteps) throw _invalidStep(stepNumber, '板书最多四步');
      final step = _parseStep(data, stepNumber);
      _steps++;
      yield step;
    }
    if (_pending.length > 4096) throw _invalidStep(_steps + 1, '单步内容过长');
  }

  void checkCount() => _checkCount(_steps, mode);
}

void _checkCount(int count, AiBoardMode mode) {
  if (count == 0) throw _unsupported;
  if (mode == AiBoardMode.explain && count < 2) {
    throw const LessonFailure(LessonFailureKind.incomplete, '模型正常结束，但只返回了一步图解');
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
  // 部分网关在尾事件后立刻关闭，没有补空行。只交出完整事件的内容；调用者仍要求真实结束信号。
  if (lines.isNotEmpty) yield lines.join('\n');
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

LessonFailure _invalidStep(int number, String detail) =>
    LessonFailure(LessonFailureKind.invalidStep, '第 $number 步未落笔：$detail');

LessonStep _parseStep(Map<String, dynamic> data, int number) {
  Never invalid(String detail) => throw _invalidStep(number, detail);
  String checkedText(Object? value, int limit, String field) {
    if (value is! String) invalid('$field不是文字');
    final clean = value.trim().replaceAll(RegExp(r'[\r\n\t]+'), ' ');
    if (clean.isEmpty ||
        clean.runes.length > limit ||
        clean.contains(RegExp(r'[\x00-\x1F\x7F]'))) {
      invalid('$field必须为 1–$limit 字的短文字');
    }
    return clean;
  }

  final raw = data['marks'];
  if (raw is! List || raw.isEmpty || raw.length > 6) invalid('每步需要 1–6 个图元');
  final title = checkedText(data['title'], 32, '标题');
  final caption = checkedText(data['caption'], 120, '说明');
  final marks = <LessonMark>[];
  for (final mark in raw) {
    final label = '图元 ${marks.length + 1}';
    if (mark is! Map) invalid('$label不是图形对象');
    final kind = (mark['kind'] is String ? mark['kind'] as String : '')
        .trim()
        .toLowerCase();
    final color = (mark['color'] is String ? mark['color'] as String : '')
        .trim()
        .toLowerCase();
    final coords = mark['points'];
    if (!{'white', 'yellow', 'blue'}.contains(color)) {
      invalid('$label使用了不支持的粉笔颜色');
    }
    if (coords is! List) invalid('$label没有坐标列表');
    final validLength = switch (kind) {
      'line' => coords.length >= 2 && coords.length <= 8,
      'arrow' => coords.length == 2,
      'ellipse' => coords.length == 2,
      'curve' => coords.length == 4 || coords.length == 7,
      'label' => coords.length == 1,
      _ => invalid('$label使用了不支持的形状'),
    };
    if (!validLength) invalid('$label的坐标数量不符合该形状');
    final points = <Offset>[];
    for (final pair in coords) {
      if (pair is! List || pair.length != 2) invalid('$label的坐标需为一对数字');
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
        invalid('$label的坐标超出单板范围或不是有限数字');
      }
      points.add(Offset(x.toDouble(), y.toDouble()));
    }
    if (kind != 'label' && points.every((p) => p == points.first)) {
      invalid('$label没有可画出的长度');
    }
    if (kind == 'ellipse') {
      // 两个外接框对角调换不改变图形，不值得使整步失败。
      final a = points.first;
      final b = points.last;
      if ((b.dx - a.dx).abs() < 2 || (b.dy - a.dy).abs() < 2) {
        invalid('$label的椭圆外接框太小');
      }
      points[0] = Offset(math.min(a.dx, b.dx), math.min(a.dy, b.dy));
      points[1] = Offset(math.max(a.dx, b.dx), math.max(a.dy, b.dy));
    }
    marks.add((
      kind: kind,
      color: color,
      points: List.unmodifiable(points),
      text: kind == 'label' ? checkedText(mark['text'], 12, '$label的标签') : null,
    ));
  }
  return (title: title, caption: caption, marks: List.unmodifiable(marks));
}
