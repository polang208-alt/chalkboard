import 'dart:ui' show Offset, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:chalkboard_mvp/ai/ai_collaborator.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/ai_task.dart';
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

  group('parseTransformPlan', () {
    // worldRect 100,200 宽 200 高 100 → 像素 100x50：像素坐标 ×2 + 原点偏移。
    const img = CapturedBoard(
      base64Png: 'AAAA',
      worldRect: Rect.fromLTWH(100, 200, 200, 100),
      pxW: 100,
      pxH: 50,
    );

    test('像素坐标映射回世界坐标（move）', () {
      final plan = parseTransformPlan(
          '{"understanding":"上半是公式，下半是草图",'
          '"actions":[{"type":"move","from":[10,5,40,20],"to":[50,25]}],'
          '"note":"归拢"}',
          img);
      expect(plan.actions, hasLength(1));
      final a = plan.actions.first;
      expect(a.kind, TransformKind.move);
      expect(a.from, const Rect.fromLTWH(120, 210, 80, 40));
      expect(a.to, const Offset(200, 250));
      expect(plan.understanding, '上半是公式，下半是草图');
      expect(plan.note, '归拢');
    });

    test('box / underline / arrow / divide 全类型解析', () {
      final plan = parseTransformPlan(
          '{"understanding":"u","actions":['
          '{"type":"box","around":[10,5,40,20],"label":"重点"},'
          '{"type":"underline","around":[10,30,30,10]},'
          '{"type":"arrow","from":[10,5],"to":[40,40]},'
          '{"type":"divide","at":25}'
          '],"note":"n"}',
          img);
      expect(plan.actions, hasLength(4));
      expect(plan.actions[0].kind, TransformKind.box);
      expect(plan.actions[0].around, const Rect.fromLTWH(120, 210, 80, 40));
      expect(plan.actions[0].label, '重点');
      expect(plan.actions[1].kind, TransformKind.underline);
      expect(plan.actions[2].arrowFrom, const Offset(120, 210));
      expect(plan.actions[2].arrowTo, const Offset(180, 280));
      expect(plan.actions[3].at, 250); // 像素 y=25 → 世界 y=250
    });

    test('无截图：坐标直通为世界坐标', () {
      final plan = parseTransformPlan(
          '{"understanding":"u","actions":['
          '{"type":"move","from":[5,5,40,20],"to":[50,50]}],"note":"n"}',
          null);
      expect(plan.actions.first.from, const Rect.fromLTWH(5, 5, 40, 20));
      expect(plan.actions.first.to, const Offset(50, 50));
    });

    test('未知类型跳过，有效指令保留', () {
      final plan = parseTransformPlan(
          '{"understanding":"u","actions":['
          '{"type":"explode"},'
          '{"type":"divide","at":25}],"note":"n"}',
          img);
      expect(plan.actions, hasLength(1));
      expect(plan.actions.first.kind, TransformKind.divide);
    });

    test('空 actions 合法（AI 判断无需改动）', () {
      final plan = parseTransformPlan(
          '{"understanding":"板子已经整齐","actions":[],"note":"无需整理"}',
          img);
      expect(plan.actions, isEmpty);
      expect(plan.note, '无需整理');
    });

    test('缺少 actions / 非法 JSON 抛 FormatException', () {
      expect(() => parseTransformPlan('{"understanding":"x"}', img),
          throwsFormatException);
      expect(() => parseTransformPlan('not json at all', img),
          throwsFormatException);
    });

    test('understanding/note 缺失时有兜底文案', () {
      final plan = parseTransformPlan(
          '{"actions":[{"type":"divide","at":25}]}', img);
      expect(plan.understanding, isNotEmpty);
      expect(plan.note, isNotEmpty);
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
        const AiRequest(
            bounds: null, strokes: [], task: AiTask.organize, image: img),
      );
      expect(body['model'], 'm');
      final msgs = body['messages'] as List;
      expect((msgs[0] as Map)['content'].toString(), contains('图片像素坐标'));
      expect((msgs[1] as Map)['content'], isA<List>());
      final parts = (msgs[1] as Map)['content'] as List;
      expect((parts[0] as Map)['type'], 'text');
      expect(((parts[1] as Map)['image_url'] as Map)['url'],
          startsWith('data:image/png;base64,'));
      expect((parts[0] as Map)['text'].toString(), contains('粗稿整理'));
    });

    test('无截图：content 为字符串，提示使用世界坐标', () {
      final body = buildChatBody(
        const AiConfig(endpoint: 'https://x/v1', apiKey: 'k', model: 'm'),
        const AiRequest(
            bounds: Rect.fromLTWH(0, 0, 300, 400),
            strokes: [],
            task: AiTask.beautify),
      );
      final msgs = body['messages'] as List;
      expect((msgs[1] as Map)['content'], isA<String>());
      expect((msgs[1] as Map)['content'].toString(), contains('粗稿美化'));
      expect((msgs[0] as Map)['content'].toString(), contains('世界坐标'));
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
