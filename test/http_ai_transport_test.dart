import 'dart:ui' show Color, Offset, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:chalkboard_mvp/ai/ai_collaborator.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/board_capture.dart';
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
      expect(extractJsonBlock('结果如下：{"strokes":[]} 请查收'), '{"strokes":[]}');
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
      final res = http.Response(
          '{"choices":[{"message":{"content":"hi"}}]}', 200);
      expect(extractContent(res), 'hi');
    });

    test('非 JSON 抛 FormatException', () {
      final res = http.Response('<html>oops</html>', 200);
      expect(() => extractContent(res), throwsFormatException);
    });
  });

  group('parseModelReply', () {
    const img = CapturedBoard(
      base64Png: 'AAAA',
      worldRect: Rect.fromLTWH(100, 200, 200, 100),
      pxW: 100,
      pxH: 50,
    );

    test('像素坐标映射回世界坐标', () {
      final reply = parseModelReply(
          '{"strokes":[{"color":"#FF0000","size":6,'
          '"points":[[50,25],[60,30]]}],"note":"ok"}',
          img);
      expect(reply.strokes, hasLength(1));
      expect(reply.strokes.first.points.first, const Offset(200, 250));
      expect(reply.strokes.first.points.last, const Offset(220, 260));
      expect(reply.strokes.first.color, const Color(0xFFFF0000));
      expect(reply.note, 'ok');
    });

    test('颜色缺失 → AI 青色兜底；size 越界钳制', () {
      final reply = parseModelReply(
          '{"strokes":[{"size":999,"points":[[0,0],[10,10]]}],"note":""}', img);
      expect(reply.strokes.first.color, const Color(0xFF9FD8E8));
      expect(reply.strokes.first.size, 40.0);
      expect(reply.note, isNotEmpty); // 空 note 有兜底文案
    });

    test('无截图：坐标直通为世界坐标', () {
      final reply = parseModelReply(
          '{"strokes":[{"points":[[5,5],[9,9]]}],"note":"n"}', null);
      expect(reply.strokes.first.points.first, const Offset(5, 5));
    });

    test('缺少/空 strokes 抛 FormatException', () {
      expect(() => parseModelReply('{"note":"x"}', img), throwsFormatException);
      expect(
          () => parseModelReply('{"strokes":[]}', img), throwsFormatException);
    });

    // ---- v0.4.1 回归：真模型坐标变体（用户真机 1+1=2 冒烟实锤） ----

    test('扁平数字序列 [x,y,x,y,…] 两两配对（真机失败场景回归）', () {
      // 截图实况：模型返回 points:[1200,330,1230,310,1250,330,1260,360,...]
      final reply = parseModelReply(
          '{"strokes":[{"color":"#9FD8E8","size":6,'
          '"points":[10,25,20,30,30,25]}],"note":"回答圈选"}',
          img);
      expect(reply.strokes, hasLength(1));
      expect(reply.strokes.first.points, hasLength(3));
      // (10,25)→世界(120,250)；(20,30)→(140,260)
      expect(reply.strokes.first.points.first, const Offset(120, 250));
      expect(reply.strokes.first.points[1], const Offset(140, 260));
    });

    test('扁平序列奇数长度：丢弃末位单数', () {
      final reply = parseModelReply(
          '{"strokes":[{"points":[10,25,20,30,99]}],"note":"n"}', img);
      expect(reply.strokes.first.points, hasLength(2));
    });

    test('字典点 {"x":…,"y":…} 也接受', () {
      final reply = parseModelReply(
          '{"strokes":[{"points":[{"x":10,"y":25},{"x":20,"y":30}]}],'
          '"note":"n"}',
          img);
      expect(reply.strokes.first.points.first, const Offset(120, 250));
    });

    test('混合无效元素被跳过，有效数对仍保留', () {
      final reply = parseModelReply(
          '{"strokes":[{"points":[[10,25],"bad",null,[20,30]]}],"note":"n"}',
          img);
      expect(reply.strokes.first.points, hasLength(2));
    });
  });

  group('buildChatBody', () {
    test('带截图：user content 为 text+image_url 分段，系统提示含像素契约', () {
      const img = CapturedBoard(
        base64Png: 'QUJD',
        worldRect: Rect.fromLTWH(0, 0, 100, 100),
        pxW: 50,
        pxH: 50,
      );
      final body = buildChatBody(
        const AiConfig(endpoint: 'https://x/v1', apiKey: 'k', model: 'm'),
        AiRequest(
            bounds: null, strokes: const [], prompt: 'p', mark: null, image: img),
      );
      expect(body['model'], 'm');
      final msgs = body['messages'] as List;
      expect((msgs[0] as Map)['content'].toString(), contains('图片像素坐标'));
      expect((msgs[1] as Map)['content'], isA<List>());
      final parts = (msgs[1] as Map)['content'] as List;
      expect((parts[0] as Map)['type'], 'text');
      expect(((parts[1] as Map)['image_url'] as Map)['url'],
          startsWith('data:image/png;base64,'));
    });

    test('无截图：content 为字符串', () {
      final body = buildChatBody(
        const AiConfig(endpoint: 'https://x/v1', apiKey: 'k', model: 'm'),
        AiRequest(bounds: null, strokes: const [], prompt: 'p', mark: null),
      );
      final msgs = body['messages'] as List;
      expect((msgs[1] as Map)['content'], isA<String>());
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
