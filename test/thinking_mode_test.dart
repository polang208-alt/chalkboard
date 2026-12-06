import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';

void main() {
  test('默认不干预；旧配置缺字段也能读（向后兼容）', () {
    expect(const AiConfig(endpoint: 'e', apiKey: '', model: 'm').thinking,
        ThinkingMode.auto);
    final c = AiConfig.fromJson({'endpoint': 'e', 'model': 'm'});
    expect(c.thinking, ThinkingMode.auto);
  });

  test('JSON 往返保留开关', () {
    for (final m in ThinkingMode.values) {
      final c = AiConfig(endpoint: 'e', apiKey: 'k', model: 'm', thinking: m);
      final back = AiConfig.fromJson(c.toJson());
      expect(back.thinking, m, reason: m.name);
      expect(back.endpoint, 'e');
      expect(back.model, 'm');
    }
  });

  test('copyWith 只改开关', () {
    const c = AiConfig(endpoint: 'e', apiKey: 'k', model: 'm');
    final off = c.copyWith(thinking: ThinkingMode.off);
    expect(off.thinking, ThinkingMode.off);
    expect(off.endpoint, c.endpoint);
    expect(off.apiKey, c.apiKey);
    expect(off.model, c.model);
  });

  group('思考请求字段', () {
    test('auto 不发任何字段', () {
      expect(thinkingRequestFields(ThinkingMode.auto), isEmpty);
    });

    test('off 同时带 reasoning 与 chat_template_kwargs', () {
      final f = thinkingRequestFields(ThinkingMode.off);
      expect((f['reasoning'] as Map)['enabled'], false);
      expect((f['chat_template_kwargs'] as Map)['enable_thinking'], false);
    });

    test('on 显式开启', () {
      final f = thinkingRequestFields(ThinkingMode.on);
      expect((f['reasoning'] as Map)['enabled'], true);
    });
  });
}
