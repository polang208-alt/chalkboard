import 'dart:convert';

import 'ai_storage.dart' as kv;

/// response_format 的形态（从强到弱）。
enum JsonResponseMode {
  /// `response_format: {type: json_schema, json_schema: {...}}`（严格结构化）
  schema,

  /// `response_format: {type: json_object}`
  object,

  /// 不带 response_format（靠提示词约束）
  none,
}

/// 输出预算字段名：不同端点的约定不同。
enum MaxTokensField {
  /// OpenAI 经典字段 `max_tokens`
  maxTokens,

  /// OpenAI 新推理模型字段 `max_completion_tokens`
  maxCompletionTokens,

  /// 不带预算字段（用端点默认值）
  none,
}

/// 某端点 + 模型上学到的「请求方言」：哪些字段能用。
///
/// 由 [HttpIntentTransport] 在请求成功（HTTP 200 且响应体可读）后记录；
/// 下次同一端点/模型直接从这个方言开始，不必重新试错。
class AiDialect {
  final JsonResponseMode json;
  final bool thinkingFields;
  final bool temperature;
  final MaxTokensField maxTokens;

  /// 默认 = 最通用的一档（json_object + 全部字段），
  /// 与 buildIntentBody 的历史行为一致；探测端点时从 [JsonResponseMode.schema] 起试。
  const AiDialect({
    this.json = JsonResponseMode.object,
    this.thinkingFields = true,
    this.temperature = true,
    this.maxTokens = MaxTokensField.maxTokens,
  });

  AiDialect copyWith({
    JsonResponseMode? json,
    bool? thinkingFields,
    bool? temperature,
    MaxTokensField? maxTokens,
  }) =>
      AiDialect(
        json: json ?? this.json,
        thinkingFields: thinkingFields ?? this.thinkingFields,
        temperature: temperature ?? this.temperature,
        maxTokens: maxTokens ?? this.maxTokens,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'json': json.name,
        'think': thinkingFields,
        'temp': temperature,
        'max': maxTokens.name,
      };

  /// 容错解析（缓存损坏/缺字段 → 该字段用默认值）。
  static AiDialect? fromJson(Object? j) {
    if (j is! Map) return null;
    final json = switch (j['json']) {
      'schema' => JsonResponseMode.schema,
      'object' => JsonResponseMode.object,
      'none' => JsonResponseMode.none,
      _ => JsonResponseMode.object,
    };
    final max = switch (j['max']) {
      'maxCompletionTokens' => MaxTokensField.maxCompletionTokens,
      'none' => MaxTokensField.none,
      _ => MaxTokensField.maxTokens,
    };
    return AiDialect(
      json: json,
      thinkingFields: j['think'] != false,
      temperature: j['temp'] != false,
      maxTokens: max,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AiDialect &&
      other.json == json &&
      other.thinkingFields == thinkingFields &&
      other.temperature == temperature &&
      other.maxTokens == maxTokens;

  @override
  int get hashCode => Object.hash(json, thinkingFields, temperature, maxTokens);

  @override
  String toString() =>
      'AiDialect(json:${json.name}, think:$thinkingFields, temp:$temperature, max:${maxTokens.name})';
}

/// 方言降级链：从 [base] 开始，每次只放弃一个最「激进」的能力，直到最简
/// （无 response_format / 无 temperature / 无思考字段 / 无预算字段）。
/// 调用方只在端点返回 400/415/422/501（字段不被接受）时尝试下一档。
List<AiDialect> dialectFallbacks(AiDialect base) {
  final out = <AiDialect>[];
  void add(AiDialect d) {
    if (!out.contains(d)) out.add(d);
  }

  var d = base;
  add(d);
  if (d.json == JsonResponseMode.schema) {
    d = d.copyWith(json: JsonResponseMode.object);
    add(d);
  }
  if (d.json == JsonResponseMode.object) {
    d = d.copyWith(json: JsonResponseMode.none);
    add(d);
  }
  if (d.temperature) {
    d = d.copyWith(temperature: false);
    add(d);
  }
  if (d.thinkingFields) {
    d = d.copyWith(thinkingFields: false);
    add(d);
  }
  if (d.maxTokens == MaxTokensField.maxTokens) {
    d = d.copyWith(maxTokens: MaxTokensField.maxCompletionTokens);
    add(d);
  }
  if (d.maxTokens == MaxTokensField.maxCompletionTokens) {
    d = d.copyWith(maxTokens: MaxTokensField.none);
    add(d);
  }
  return out;
}

/// 端点方言学习缓存：key = endpoint|model，LRU 上限 16 条，存 kv。
///
/// 作用：某个端点不认 json_schema / thinking 字段 / temperature / max_tokens
/// 时，首次会被 400 拒绝并逐级降级；成功后记住「实际能用的组合」，
/// 下次直接用，不再反复吃 400。
class AiDialectCache {
  static const String kvKey = 'chalkboard.ai.dialect.v1';
  static const int maxEntries = 16;
  static Map<String, AiDialect>? _mem;

  static String keyOf(String endpoint, String model) =>
      '${endpoint.trim().toLowerCase()}|${model.trim()}';

  static Map<String, AiDialect> _load() {
    final cached = _mem;
    if (cached != null) return cached;
    final out = <String, AiDialect>{};
    try {
      final raw = kv.read(kvKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final m = jsonDecode(raw);
        if (m is Map) {
          for (final e in m.entries) {
            final d = AiDialect.fromJson(e.value);
            if (d != null) out[e.key.toString()] = d;
          }
        }
      }
    } catch (_) {
      // 缓存损坏 → 按空处理（只损失学习成果，不影响功能）
    }
    return _mem = out;
  }

  static AiDialect? get(String endpoint, String model) =>
      _load()[keyOf(endpoint, model)];

  static void put(String endpoint, String model, AiDialect dialect) {
    final map = _load();
    final k = keyOf(endpoint, model);
    if (map[k] == dialect) return; // 没变化不写盘
    map.remove(k);
    map[k] = dialect; // 插入序 = LRU 序
    while (map.length > maxEntries) {
      map.remove(map.keys.first);
    }
    _flush(map);
  }

  static void remove(String endpoint, String model) {
    final map = _load();
    if (map.remove(keyOf(endpoint, model)) != null) _flush(map);
  }

  static void _flush(Map<String, AiDialect> map) {
    try {
      kv.write(
        kvKey,
        jsonEncode(<String, dynamic>{
          for (final e in map.entries) e.key: e.value.toJson(),
        }),
      );
    } catch (_) {
      // 存储不可用（如 web 隐私模式）：仅保留内存态
    }
  }

  /// 测试用：清空内存与持久化缓存。
  static void resetForTest() {
    _mem = null;
    try {
      kv.write(kvKey, '');
    } catch (_) {}
  }

  /// 测试用：只清内存（模拟重启后从 kv 重新加载）。
  static void debugDropMemoryForTest() {
    _mem = null;
  }
}
