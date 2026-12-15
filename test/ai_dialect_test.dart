import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_dialect.dart';
import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;

void main() {
  setUp(AiDialectCache.resetForTest);

  test('降级链：从最完整到最简，顺序固定、不重复', () {
    final chain =
        dialectFallbacks(const AiDialect(json: JsonResponseMode.schema));
    expect(chain.first, const AiDialect(json: JsonResponseMode.schema));
    expect(
      chain
          .map((d) =>
              '${d.json.name}/${d.temperature}/${d.thinkingFields}/${d.maxTokens.name}')
          .toList(),
      [
        'schema/true/true/maxTokens',
        'object/true/true/maxTokens',
        'none/true/true/maxTokens',
        'none/false/true/maxTokens',
        'none/false/false/maxTokens',
        'none/false/false/maxCompletionTokens',
        'none/false/false/none',
      ],
    );

    // 从学到的方言出发：已降过的维度不重复出现，也不会回到更强的档位
    final learned = dialectFallbacks(const AiDialect(
      json: JsonResponseMode.object,
      thinkingFields: false,
      temperature: true,
      maxTokens: MaxTokensField.maxCompletionTokens,
    ));
    expect(learned.first.json, JsonResponseMode.object);
    expect(learned.any((d) => d.json == JsonResponseMode.schema), isFalse);
    expect(learned.last.maxTokens, MaxTokensField.none);

    // 最简方言没有更多可降：只有自身一档
    expect(
      dialectFallbacks(const AiDialect(
        json: JsonResponseMode.none,
        thinkingFields: false,
        temperature: false,
        maxTokens: MaxTokensField.none,
      )),
      hasLength(1),
    );
  });

  test('AiDialect JSON 往返 + 垃圾数据容错', () {
    const d = AiDialect(
      json: JsonResponseMode.schema,
      thinkingFields: false,
      temperature: false,
      maxTokens: MaxTokensField.maxCompletionTokens,
    );
    expect(AiDialect.fromJson(d.toJson()), d);
    expect(AiDialect.fromJson('garbage'), isNull);
    final fallback = AiDialect.fromJson({'json': '???', 'max': 42})!;
    expect(fallback.json, JsonResponseMode.object);
    expect(fallback.maxTokens, MaxTokensField.maxTokens);
  });

  test('缓存：put/get/remove + 持久化到 kv + 重启可恢复', () {
    const a = AiDialect(json: JsonResponseMode.object);
    AiDialectCache.put('https://a/v1', 'm1', a);
    expect(AiDialectCache.get('https://a/v1', 'm1'), a);
    // 大小写/首尾空格不敏感
    expect(AiDialectCache.get('HTTPS://A/V1 ', ' m1 '), a);
    expect(kv.read(AiDialectCache.kvKey), contains('object'));

    // 模拟重启：只清内存 → 从 kv 重新加载
    AiDialectCache.debugDropMemoryForTest();
    expect(AiDialectCache.get('https://a/v1', 'm1'), a);

    AiDialectCache.remove('https://a/v1', 'm1');
    expect(AiDialectCache.get('https://a/v1', 'm1'), isNull);
  });

  test('缓存 LRU：超过上限淘汰最久未用的条目', () {
    for (var i = 0; i < AiDialectCache.maxEntries + 2; i++) {
      AiDialectCache.put(
          'https://e/v1', 'm$i', const AiDialect(json: JsonResponseMode.none));
    }
    expect(AiDialectCache.get('https://e/v1', 'm0'), isNull);
    expect(AiDialectCache.get('https://e/v1', 'm1'), isNull);
    expect(
        AiDialectCache.get(
            'https://e/v1', 'm${AiDialectCache.maxEntries + 1}'),
        isNotNull);
  });
}
