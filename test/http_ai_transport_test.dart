import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/http_ai_transport.dart';

void main() {
  group('normalizeChatUrl', () {
    test('基地址拼接 /chat/completions', () {
      expect(normalizeChatUrl('https://openrouter.ai/api/v1'),
          'https://openrouter.ai/api/v1/chat/completions');
    });

    test('完整 URL 原样保留', () {
      expect(normalizeChatUrl('https://x.io/v1/chat/completions'),
          'https://x.io/v1/chat/completions');
    });

    test('尾斜杠归一', () {
      expect(normalizeChatUrl('https://x.io/v1/'),
          'https://x.io/v1/chat/completions');
    });
  });

  group('extractJsonBlock', () {
    test('裸 JSON', () {
      expect(extractJsonBlock('{"a":1}'), '{"a":1}');
    });

    test('markdown 围栏', () {
      expect(extractJsonBlock('好的\n```json\n{"a":1}\n```\n以上'), '{"a":1}');
    });

    test('散文夹 JSON', () {
      expect(extractJsonBlock('结果如下：{"actions":[]} 请查收'),
          '{"actions":[]}');
    });

    test('字符串内的花括号不破坏配对', () {
      expect(extractJsonBlock('{"note":"a } b { c"}'), '{"note":"a } b { c"}');
    });

    test('无对象抛 FormatException', () {
      expect(() => extractJsonBlock('抱歉我不会'), throwsFormatException);
    });
  });

  group('extractContent', () {
    test('标准 choices 结构', () {
      final res =
          http.Response('{"choices":[{"message":{"content":"hi"}}]}', 200);
      expect(extractContent(res), 'hi');
    });

    test('非 JSON 抛 FormatException', () {
      final res = http.Response('<html>oops</html>', 200);
      expect(() => extractContent(res), throwsFormatException);
    });
  });

  group('AiConfig', () {
    test('save/load 往返（测试环境为内存存储）', () {
      AiConfig.save(const AiConfig(
          endpoint: 'http://localhost:11434/v1', apiKey: '', model: 'qwen'));
      final c = AiConfig.load()!;
      expect(c.endpoint, 'http://localhost:11434/v1');
      expect(c.model, 'qwen');
      expect(c.isUsable, isTrue); // 本地模型无 key 也可用
    });

    test('空配置不可用', () {
      expect(
          const AiConfig(endpoint: '', apiKey: '', model: '').isUsable, isFalse);
    });
  });
}
