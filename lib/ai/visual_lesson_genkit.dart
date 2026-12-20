part of 'visual_lesson_transport.dart';

/// Endpoint, model and credentials always come from this run's settings.
/// 至多两次请求：兼容降级或预算补救都只发生在没有已展示步骤时。
class AdaptiveVisualLessonTransport implements VisualLessonTransport {
  AdaptiveVisualLessonTransport(
    this.config, {
    http.Client Function()? clientFactory,
  }) : _newClient = clientFactory ?? http.Client.new;

  final AiConfig config;
  final http.Client Function() _newClient;
  VisualLessonTransport? _active;
  bool _cancelled = false;

  @override
  LessonDelivery? get delivery => _active?.delivery;

  @override
  void cancel() {
    _cancelled = true;
    _active?.cancel();
  }

  @override
  Stream<LessonStep> generate(
    String question, {
    AiBoardMode mode = AiBoardMode.explain,
  }) async* {
    if (_cancelled) return;
    final uri = _lessonUrl(config.endpoint);
    // The SDK requires a key and builds its URL from a base path. Keep raw
    // control for unkeyed servers, query-routed gateways and explicit thinking.
    var useSdk =
        config.apiKey.trim().isNotEmpty &&
        !uri.hasQuery &&
        config.thinking == ThinkingMode.auto;
    var budget = config.maxOutputTokens;
    var delivered = false;
    for (var attempt = 0; attempt < 2 && !_cancelled; attempt++) {
      final sentBudget = (useSdk || _directBudgetField(config) != null)
          ? budget
          : null;
      final transport = _active = useSdk
          ? _GenkitLessonTransport(config, uri, _newClient, budget)
          : HttpVisualLessonTransport._attempt(config, _newClient, budget);
      try {
        await for (final step in transport.generate(question, mode: mode)) {
          if (_cancelled) return;
          delivered = true;
          yield step;
        }
        return;
      } on LessonFailure catch (error) {
        if (_cancelled) return;
        if (attempt == 0 && !delivered) {
          if (error is _BudgetRejected && sentBudget != null) {
            // 只用端点明确给出的更低额度，不猜另一个应用默认值。
            final lower = error.limit;
            if (lower != null && lower > 0 && lower < sentBudget) {
              budget = lower;
              continue;
            }
          }
          if (useSdk && const {400, 415, 422, 501}.contains(error.status)) {
            useSdk = false;
            continue;
          }
        }
        if (identical(error, _truncated) || error is _BudgetRejected) {
          final detail = sentBudget != null
              ? '（本次请求上限 $sentBudget tokens）'
              : '（应用未设置 token 上限）';
          throw LessonFailure(
            error.kind,
            '${error.message}$detail。可在设置里检查「思考」和「输出上限」，或把问题缩成一个要点。',
            status: error.status,
          );
        }
        rethrow;
      }
    }
  }
}

final _lessonSchema = SchemanticType.from<Object?>(
  jsonSchema: const {
    'type': 'object',
    'required': ['steps'],
    'additionalProperties': false,
    'properties': {
      'steps': {
        'type': 'array',
        'maxItems': _maxSteps,
        'items': {
          'type': 'object',
          'required': ['title', 'caption', 'marks'],
          'properties': {
            'title': {'type': 'string'},
            'caption': {'type': 'string'},
            'marks': {
              'type': 'array',
              'minItems': 1,
              'maxItems': 6,
              'items': {
                'type': 'object',
                'required': ['kind', 'color', 'points'],
                'properties': {
                  'kind': {
                    'type': 'string',
                    'enum': ['line', 'arrow', 'label', 'ellipse', 'curve'],
                  },
                  'color': {
                    'type': 'string',
                    'enum': ['white', 'yellow', 'blue'],
                  },
                  'points': {
                    'type': 'array',
                    'items': {
                      'type': 'array',
                      'items': {'type': 'number'},
                    },
                  },
                  'text': {'type': 'string'},
                },
              },
            },
          },
        },
      },
    },
  },
  parse: (json) => json,
);

class _GenkitLessonTransport implements VisualLessonTransport {
  _GenkitLessonTransport(this.config, this.uri, this.newClient, this.budget);

  final AiConfig config;
  final Uri uri;
  final http.Client Function() newClient;
  final int? budget;
  final _cancel = kit.CancellationController();
  _LessonWire? _wire;
  @override
  LessonDelivery? delivery;

  @override
  void cancel() {
    _cancel.cancel();
    _wire?.close();
  }

  @override
  Stream<LessonStep> generate(
    String question, {
    AiBoardMode mode = AiBoardMode.explain,
  }) async* {
    if (_cancel.isCancelled) return;
    final text = question.trim();
    _checkTask(text, mode);
    final wire = _wire = _LessonWire(newClient(), uri);
    final base = uri.replace(
      path: uri.path.substring(0, uri.path.length - '/chat/completions'.length),
    );
    final engine = kit.Genkit(
      isDevEnv: false,
      promptDir: null,
      plugins: [
        compat.openAI(
          baseUrl: base.toString(),
          apiKey: config.apiKey,
          httpClient: wire,
        ),
      ],
    );
    final records = _StructuredRecords(mode);
    try {
      final stream = engine.generateStream(
        model: compat.openAI.model(config.model),
        system: _promptFor(mode, structured: true),
        prompt: text,
        config: budget == null
            ? null
            : compat.OpenAIChatOptions(maxTokens: budget),
        outputSchema: _lessonSchema,
        maxTurns: 1,
        cancel: _cancel.token,
      );
      // A rejected geometry or cancelled consumer can leave before the final
      // future, which is separate from the chunk stream.
      stream.onResult.ignore();
      kit.FinishReason? reason;
      try {
        await for (final chunk in stream) {
          if (_cancel.isCancelled) return;
          delivery = LessonDelivery.streaming;
          for (final step in records.add(chunk.text)) {
            if (_cancel.isCancelled) return;
            yield step;
          }
        }
        reason = (await stream.onResult).finishReason;
      } on LessonFailure {
        rethrow;
      } catch (_) {
        // Prefer the precise cause from the guarded HTTP transport below.
      }
      if (_cancel.isCancelled) return;
      if (wire.failure case final failure?) throw failure;
      if (wire.buffered case final body?) {
        delivery = LessonDelivery.buffered;
        final steps = records.add(body).toList();
        records.finish();
        for (final step in steps) {
          if (_cancel.isCancelled) return;
          yield step;
        }
        return;
      }
      if (reason == kit.FinishReason.unknown && wire.sawDone) {
        records.finish();
        return;
      }
      switch (reason) {
        case kit.FinishReason.stop:
          records.finish();
        case kit.FinishReason.length:
          throw _truncated;
        case kit.FinishReason.blocked:
          throw _blocked;
        default:
          throw _incomplete;
      }
    } finally {
      cancel();
    }
  }
}

/// The protocol adapter may inspect HTTP but cannot redirect, probe, retry, or
/// send to a different URL. A 200 JSON response is played from this same body.
class _LessonWire extends http.BaseClient {
  _LessonWire(this.inner, this.destination);
  final http.Client inner;
  final Uri destination;
  bool _sent = false;
  bool _closed = false;
  LessonFailure? failure;
  String? buffered;
  bool sawDone = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_closed ||
        _sent ||
        request.url != destination ||
        request.method != 'POST') {
      throw const LessonFailure(
        LessonFailureKind.incompatible,
        '已阻止模型请求改址或重复发送',
      );
    }
    _sent = true;
    request.followRedirects = false;
    try {
      final response = await inner.send(request).timeout(_idle);
      if (response.statusCode != 200) throw await _lessonHttpFailure(response);
      final input = response.stream.timeout(_idle);
      final type = response.headers['content-type']?.toLowerCase() ?? '';
      if (type.startsWith('application/json')) {
        buffered = await _bufferedContent(input);
        return http.StreamedResponse(
          const Stream.empty(),
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }
      if (!type.startsWith('text/event-stream')) {
        throw const LessonFailure(
          LessonFailureKind.incompatible,
          '模型端点没有返回兼容的 SSE 或 JSON 响应',
        );
      }
      return http.StreamedResponse(
        _sseData(input).expand(_visibleEvent).handleError((Object error) {
          throw failure = _wireFailure(error);
        }),
        200,
        headers: response.headers,
      );
    } catch (error) {
      throw failure = _wireFailure(error);
    }
  }

  /// The timeout sees all wire bytes. Hidden thinking keeps the connection
  /// alive, but never reaches the SDK's accumulator or the board parser.
  Iterable<List<int>> _visibleEvent(String event) sync* {
    if (event == '[DONE]') {
      sawDone = true;
      yield utf8.encode('data: [DONE]\n\n');
      return;
    }
    final packet = _streamPacket(event);
    final choice = _choice(packet);
    final delta = choice?['delta'];
    final content = delta is Map ? delta['content'] : null;
    final reason = choice?['finish_reason'];
    if ((content is! String || content.isEmpty) && reason == null) return;
    // Forward only text used by the lesson and terminal events, not hidden
    // reasoning, tool calls or other provider extensions.
    yield utf8.encode(
      'data: ${jsonEncode({
        for (final name in ['id', 'object', 'created', 'model'])
          if (packet[name] != null) name: packet[name],
        'choices': [
          {
            'index': 0,
            'delta': {if (content is String) 'content': content},
            'finish_reason': reason,
          },
        ],
      })}\n\n',
    );
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    inner.close();
  }
}

LessonFailure _wireFailure(Object error) => switch (error) {
  LessonFailure() => error,
  TimeoutException() => _timeout,
  FormatException() => const LessonFailure(
    LessonFailureKind.incompatible,
    '端点响应不是有效的板书数据',
  ),
  _ => _network,
};

/// Genkit exposes partial JSON, which can include a synthesized closing brace.
/// Only publish actual, closed array elements from the original text stream.
class _StructuredRecords {
  _StructuredRecords(this.mode);
  final AiBoardMode mode;
  static final _fence = RegExp(r'^```(?:json)?[ \t]*\r?\n');
  static final _opening = RegExp(
    r'^\s*(?:```(?:json)?[ \t]*\r?\n)?\s*\{\s*"steps"\s*:\s*\[',
  );
  String _text = '';
  int? _cursor;
  int _count = 0;
  bool _separator = false;
  bool _sealed = false;

  Iterable<LessonStep> add(String delta) sync* {
    _text += delta;
    if (_sealed) return;
    _cursor ??= _opening.matchAsPrefix(_text)?.end;
    if (_cursor == null) return;
    var cursor = _cursor!;
    while (cursor < _text.length) {
      final ch = _text[cursor];
      if (ch == ' ' || ch == '\r' || ch == '\n' || ch == '\t') {
        _cursor = ++cursor;
        continue;
      }
      if (ch == ']') {
        _sealed = true;
        return;
      }
      if (_separator && ch == ',') {
        _separator = false;
        _cursor = ++cursor;
        continue;
      }
      if (_separator || ch != '{') throw _invalidStep(_count + 1, '步骤数组格式不正确');
      final end = _objectEnd(_text, cursor);
      if (end == null) {
        if (_text.length - cursor > 4096) {
          throw _invalidStep(_count + 1, '单步内容过长');
        }
        return;
      }
      if (_count >= _maxSteps) throw _invalidStep(_count + 1, '板书最多四步');
      final Map<String, dynamic> data;
      try {
        data = _object(_text.substring(cursor, end));
      } on FormatException {
        throw _invalidStep(_count + 1, '步骤不是合法的 JSON 对象');
      }
      final step = _parseStep(data, ++_count);
      _separator = true;
      _cursor = cursor = end;
      yield step;
    }
  }

  void finish() {
    Object? tail;
    try {
      var text = _text.trim();
      final fence = _fence.matchAsPrefix(text);
      if (fence != null && text.endsWith('```')) {
        text = text.substring(fence.end, text.length - 3);
      }
      tail = jsonDecode(text);
    } on FormatException {
      throw const LessonFailure(
        LessonFailureKind.incomplete,
        '模型已结束，但最后一部分不是完整的板书',
      );
    }
    if (tail is! Map ||
        tail.length != 1 ||
        tail['steps'] is! List ||
        (tail['steps'] as List).length != _count) {
      throw const LessonFailure(
        LessonFailureKind.incompatible,
        '模型已结束，但未返回约定的步骤数组',
      );
    }
    _checkCount(_count, mode);
  }

  static int? _objectEnd(String text, int start) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < text.length; i++) {
      final ch = text.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == 92) {
          escaped = true;
        } else if (ch == 34) {
          inString = false;
        }
      } else if (ch == 34) {
        inString = true;
      } else if (ch == 123) {
        depth++;
      } else if (ch == 125 && --depth == 0) {
        return i + 1;
      }
    }
    return null;
  }
}
