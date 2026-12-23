import 'package:chalkboard_mvp/ai/chalk_palette.dart';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_board_mode.dart';
import 'package:chalkboard_mvp/ai/board_capture.dart';
import 'package:chalkboard_mvp/ai/composition_presets.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
import 'package:chalkboard_mvp/ai/lesson_tool_transport.dart';

void main() {
  const img = CapturedBoard(
    base64Png: '',
    worldRect: ui.Rect.fromLTWH(100, 200, 400, 800),
    pxW: 200,
    pxH: 400,
  );

  IntentPlan parse(String raw, {CapturedBoard? image}) =>
      parseIntentPlan(raw, image);

  group('parseIntentPlan 语义动作', () {
    test('write / draw 解析出区域与内容', () {
      final p = parse('{"goal":"write_text","understanding":"u","note":"n",'
          '"actions":['
          '{"type":"write","text":"你好","rect":[10,20,100,40]},'
          '{"type":"draw","category":"cat","rect":[0,0,50,50]}]}');
      expect(p.goal, IntentGoal.writeText);
      expect(p.actions.length, 2);
      expect(p.actions[0].kind, IntentKind.write);
      expect(p.actions[0].text, '你好');
      expect(p.actions[0].rect, const ui.Rect.fromLTWH(10, 20, 100, 40));
      expect(p.actions[1].kind, IntentKind.draw);
      expect(p.actions[1].category, 'cat');
      expect(p.warnings, isEmpty);
    });

    test('v2 版本解析；无 version 按 v1 兼容；未来版本拒绝', () {
      final v2 = parse('{"version":2,"goal":"draw_object","actions":[]}');
      expect(v2.version, kIntentPlanVersion);
      final v1 = parse('{"goal":"draw_object","actions":[]}');
      expect(v1.version, 1);
      expect(() => parse('{"version":3,"goal":"draw_object","actions":[]}'),
          throwsFormatException);
    });

    test('装饰/移动沿用既有语义字段', () {
      final p = parse('{"goal":"reorganize","actions":['
          '{"type":"box","around":[1,2,30,40],"label":"重点"},'
          '{"type":"underline","around":[1,2,30,10]},'
          '{"type":"arrow","from":[0,0],"to":[50,50]},'
          '{"type":"divide","at":120},'
          '{"type":"move","from":[0,0,40,40],"to":[80,80]}]}');
      expect(p.actions.map((a) => a.kind), [
        IntentKind.box,
        IntentKind.underline,
        IntentKind.arrow,
        IntentKind.divide,
        IntentKind.move,
      ]);
      expect(p.actions.first.label, '重点');
    });

    test('缺 goal 或 goal 不认识 → 抛 FormatException（整份拒绝）', () {
      expect(() => parse('{"actions":[]}'), throwsFormatException);
      expect(() => parse('{"goal":"teleport","actions":[]}'),
          throwsFormatException);
    });

    test('readback / targets / question 被解析', () {
      final p = parse('{"goal":"continue_work",'
          '"readback":"10 + 3 = ?",'
          '"targets":[{"rect":[0,0,100,50],"note":"这道算式"}],'
          '"question":"",'
          '"actions":[{"type":"write","text":"13","rect":[0,60,60,40]}]}');
      expect(p.goal, IntentGoal.continueWork);
      expect(p.readback, '10 + 3 = ?');
      expect(p.targets.single.note, '这道算式');
      expect(p.targets.single.rect, const ui.Rect.fromLTWH(0, 0, 100, 50));
      expect(p.question, isNull);
    });

    test('带截图时像素坐标映射回世界坐标（含 targets）', () {
      final p = parse(
          '{"goal":"draw_object","targets":[{"rect":[0,0,100,200]}],'
          '"actions":[{"type":"draw","category":"cat","rect":[0,0,100,200]}]}',
          image: img);
      expect(p.actions.first.rect, const ui.Rect.fromLTRB(100, 200, 300, 600));
      expect(p.targets.single.rect, const ui.Rect.fromLTRB(100, 200, 300, 600));
    });

    test('未知类型不报错但进 warnings（不静默丢）', () {
      final p = parse(
          '{"goal":"draw_object","actions":[{"type":"teleport","rect":[0,0,10,10]}]}');
      expect(p.actions, isEmpty);
      expect(p.warnings.any((w) => w.contains('teleport')), isTrue);
    });

    test('缺文本/缺类别/缺区域 → 跳过并告警', () {
      final p = parse('{"goal":"write_text","actions":['
          '{"type":"write","rect":[0,0,50,50]},'
          '{"type":"draw","rect":[0,0,50,50]},'
          '{"type":"write","text":"x"}]}');
      expect(p.actions, isEmpty);
      expect(p.warnings.length, 3);
    });

    test('动作数与单段字数有上限', () {
      final many = [
        for (var i = 0; i < 12; i++)
          '{"type":"draw","category":"cat","rect":[0,0,50,50]}',
      ].join(',');
      final p = parse('{"goal":"draw_object","actions":[$many]}');
      expect(p.actions.length, kMaxIntentActions);
      expect(p.warnings.any((w) => w.contains('超过')), isTrue);

      final long = 'x' * (kMaxWriteChars + 20);
      final q = parse('{"goal":"write_text","actions":[{"type":"write",'
          '"text":"$long","rect":[0,0,200,60]}]}');
      expect(q.actions.first.text!.length, kMaxWriteChars);
      expect(q.warnings.any((w) => w.contains('截断')), isTrue);
    });

    test('缺 actions 数组抛 FormatException', () {
      expect(() => parse('{"goal":"draw_object"}'), throwsFormatException);
    });

    test('done / unclear / enhance 省略 actions：容错为空数组', () {
      expect(parse('{"goal":"done"}').actions, isEmpty);
      expect(parse('{"goal":"unclear","question":"哪一道？"}').actions, isEmpty);
      expect(parse('{"goal":"enhance","note":"已经很完整"}').actions, isEmpty);
    });

    test('goal / 动作类型别名：draw_svg、write_text、带 svg 的 draw', () {
      final g = parse('{"goal":"draw_svg","actions":['
          '{"type":"draw_svg","svg":"M 0 0 L 10 10","rect":[0,0,40,40]}]}');
      expect(g.goal, IntentGoal.drawObject);
      expect(g.actions.single.kind, IntentKind.drawSvg);

      final w = parse('{"goal":"write_text","actions":['
          '{"type":"write_text","text":"你好","rect":[0,0,80,40]}]}');
      expect(w.goal, IntentGoal.writeText);
      expect(w.actions.single.kind, IntentKind.write);

      final d = parse('{"goal":"draw_object","actions":['
          '{"type":"draw","svg":"M 0 0 L 20 20","rect":[0,0,40,40]}]}');
      expect(d.actions.single.kind, IntentKind.drawSvg,
          reason: '模型把类型写成 draw 但带了 svg 路径 → 按 draw_svg 处理');
    });

    test('格式失败分型：没 JSON / JSON 坏 / goal 不认识', () {
      expect(
          () => parse('不好意思我不太明白'),
          throwsA(isA<IntentOutputError>()
              .having((e) => e.kind, 'kind', IntentOutputKind.noJson)));
      expect(
          () => parse('{"goal": draw_object, "actions": []}'),
          throwsA(isA<IntentOutputError>()
              .having((e) => e.kind, 'kind', IntentOutputKind.badJson)));
      expect(
          () => parse('{"goal":"teleport","actions":[]}'),
          throwsA(isA<IntentOutputError>()
              .having((e) => e.kind, 'kind', IntentOutputKind.badGoal)));
    });

    test('常见 JSON 坏味道本地修复：尾随逗号 / 中文引号', () {
      final p = parse('{\u201cgoal\u201d:\u201cdraw_object\u201d,'
          '\u201cactions\u201d:[{\u201ctype\u201d:\u201cdraw\u201d,'
          '\u201ccategory\u201d:\u201ccat\u201d,\u201crect\u201d:[0,0,50,50],},],}');
      expect(p.goal, IntentGoal.drawObject);
      expect(p.actions.single.category, 'cat');
    });

    test('repairJson 字符串感知：不破坏字符串内部的中文引号与逗号', () {
      final p = parse('{"goal":"correct","actions":[{"type":"write",'
          '"text":"他说“你好”，然后走了","rect":[0,0,80,40],},],'
          '"readback":"“你好”，世界",}');
      expect(p.actions.single.kind, IntentKind.write);
      expect(p.actions.single.text, '他说“你好”，然后走了');
      expect(p.readback, '“你好”，世界');
    });

    test('非法动作不静默丢弃：缺字段的动作留告警', () {
      final p = parse('{"goal":"reorganize","actions":['
          '"不是对象",'
          '{"type":"move","from":[0,0,40],"to":[80,80]},'
          '{"type":"box","around":[1,2,30]},'
          '{"type":"arrow","from":[0,0]},'
          '{"type":"divide"}]}');
      expect(p.actions, isEmpty);
      expect(p.warnings.length, greaterThanOrEqualTo(5),
          reason: '非对象 + 4 个缺字段动作都要有告警');
    });

    test('understanding 缺失时有人话兜底', () {
      final p = parse('{"goal":"unclear","actions":[]}');
      expect(p.understanding, isNotEmpty);
      expect(p.note, isNotEmpty);
    });
  });

  group('validateIntentPlan 一致性闸门', () {
    IntentPlan plan(IntentGoal goal, List<IntentAction> actions,
            {String? readback}) =>
        IntentPlan(
          goal: goal,
          understanding: 'u',
          note: 'n',
          actions: actions,
          readback: readback,
        );

    final write = const IntentAction(
        kind: IntentKind.write,
        text: 'x',
        rect: ui.Rect.fromLTWH(0, 0, 100, 40));
    final draw = const IntentAction(
        kind: IntentKind.draw,
        category: 'cat',
        rect: ui.Rect.fromLTWH(0, 0, 100, 100));

    test('goal 与动作匹配 → 通过', () {
      expect(validateIntentPlan(plan(IntentGoal.writeText, [write])), isNull);
      expect(validateIntentPlan(plan(IntentGoal.drawObject, [draw])), isNull);
    });

    test('goal 与动作不匹配 → 拒绝', () {
      expect(validateIntentPlan(plan(IntentGoal.writeText, [draw])), isNotNull);
      expect(
          validateIntentPlan(plan(IntentGoal.drawObject, [write])), isNotNull);
      expect(validateIntentPlan(plan(IntentGoal.emphasize, [draw])), isNotNull);
    });

    test('读板类目标必须带 readback', () {
      for (final g in [
        IntentGoal.continueWork,
        IntentGoal.answer,
        IntentGoal.correct,
      ]) {
        expect(validateIntentPlan(plan(g, [write])), isNotNull,
            reason: '${g.name} 缺 readback 应被拒');
        expect(validateIntentPlan(plan(g, [write], readback: '10+3')), isNull);
      }
    });

    test('unclear 不许带动作；没动作也拒（除 unclear）', () {
      expect(validateIntentPlan(plan(IntentGoal.unclear, const [])), isNull);
      expect(validateIntentPlan(plan(IntentGoal.unclear, [draw])), isNotNull);
      expect(
          validateIntentPlan(plan(IntentGoal.drawObject, const [])), isNotNull);
    });
  });

  group('localGoalGuess 本地粗分类', () {
    test('认得各类目标', () {
      expect(localGoalGuess('把这段续写下去'), IntentGoal.continueWork);
      expect(localGoalGuess('这道题怎么算'), IntentGoal.answer);
      expect(localGoalGuess('帮我把重点框出来'), IntentGoal.emphasize);
      expect(localGoalGuess('整理一下排版'), IntentGoal.reorganize);
      expect(localGoalGuess('画只小猫'), IntentGoal.drawObject);
      expect(localGoalGuess('写一句总结'), IntentGoal.writeText);
    });

    test('只有「画物体」有本地兜底', () {
      expect(IntentGoal.drawObject.hasLocalFallback, isTrue);
      for (final g in IntentGoal.values) {
        if (g != IntentGoal.drawObject) {
          expect(g.hasLocalFallback, isFalse, reason: g.name);
        }
      }
    });

    test('认不出就返回 null（由调用方决定）', () {
      expect(localGoalGuess('小猫和房子'), isNull);
      expect(localGoalGuess(''), isNull);
    });
  });

  group('shouldZoomReadback 受限循环判定', () {
    IntentPlan plan(IntentGoal goal, {List<IntentTarget> targets = const []}) =>
        IntentPlan(
          goal: goal,
          understanding: 'u',
          note: 'n',
          actions: const [],
          targets: targets,
        );

    test('读板类目标 + 有区域 → 该重读', () {
      const t = IntentTarget(rect: ui.Rect.fromLTWH(0, 0, 100, 50));
      expect(shouldZoomReadback(plan(IntentGoal.continueWork, targets: [t])),
          isTrue);
      expect(shouldZoomReadback(plan(IntentGoal.answer, targets: [t])), isTrue);
      expect(
          shouldZoomReadback(plan(IntentGoal.correct, targets: [t])), isTrue);
    });

    test('不需要读板 / 没有区域 / 区域过小 → 不重读', () {
      const t = IntentTarget(rect: ui.Rect.fromLTWH(0, 0, 100, 50));
      expect(shouldZoomReadback(plan(IntentGoal.drawObject, targets: [t])),
          isFalse);
      expect(shouldZoomReadback(plan(IntentGoal.continueWork)), isFalse);
      expect(
          shouldZoomReadback(plan(IntentGoal.continueWork, targets: const [
            IntentTarget(rect: ui.Rect.fromLTWH(0, 0, 4, 4)),
          ])),
          isFalse);
    });
  });

  group('intentSystemPrompt', () {
    test('goal-first：先讲目标与 readback 规则，并含类别清单', () {
      final s = intentSystemPrompt(
        userText: '画只猫',
        categories: const [('cat', '猫'), ('house', '房子')],
        img: img,
      );
      expect(s.contains('cat(猫)'), isTrue);
      expect(s.contains('continue_work'), isTrue);
      expect(s.contains('readback'), isTrue);
      expect(s.contains('绝不输出 strokes/points'), isTrue);
      // 单轮消歧：除读不清板面外不许反问；数学子集要在提示里讲清。
      expect(s.contains('不要为了谨慎而反问'), isTrue);
      expect(s.contains(r'\frac'), isTrue);
      expect(s.contains('读不清板面'), isTrue);
      expect(s.contains('逐字符'), isTrue);
      expect(s.contains('画只猫'), isTrue);
    });

    test('放大重读模式有额外说明', () {
      final s = intentSystemPrompt(
        userText: 'x',
        categories: const [],
        img: img,
        zoom: true,
      );
      expect(s.contains('局部放大重读'), isTrue);
    });
  });

  group('画布就是黑板', () {
    test('各条提示词都带这条硬规则', () {
      const rule = '绝不要在画布里再画一块黑板';
      expect(toolSystemPrompt(img: img), contains(rule));
      expect(toolSystemPrompt(enhance: true), contains(rule));
      expect(
          intentSystemPrompt(userText: '画一幅黑板报', categories: const []),
          contains(rule));
      expect(lessonToolSystemPrompt(AiBoardMode.draw), contains(rule));
      expect(lessonToolSystemPrompt(AiBoardMode.explain), contains(rule));
      // 「黑板报」预设自己也要说清：直接排在画布上。
      expect(compositionPresetPrompt(), contains('不画黑板外框'));
    });
  });

  group('智能完善（enhance）', () {
    test('goal 解析与全部动作白名单', () {
      expect(IntentGoal.parse('enhance'), IntentGoal.enhance);
      expect(IntentGoal.parse('智能完善'), IntentGoal.enhance);

      final p = parse('{"goal":"enhance","readback":"猫","actions":['
          '{"type":"write","text":"猫住在房子里","rect":[10,20,100,40]},'
          '{"type":"draw","category":"cat","rect":[0,0,50,50]},'
          '{"type":"move","from":[0,0,40,40],"to":[80,80]},'
          '{"type":"box","around":[1,2,30,40],"label":"重点"},'
          '{"type":"divide","at":120}]}');
      expect(p.goal, IntentGoal.enhance);
      expect(validateIntentPlan(p), isNull, reason: '全部动作都允许');
    });

    test('空动作合法（板面已经很完善）；其它目标仍拒绝', () {
      final p = parse('{"goal":"enhance","understanding":"u",'
          '"note":"已足够完善","actions":[]}');
      expect(validateIntentPlan(p), isNull);

      final other = parse('{"goal":"write_text","actions":[]}');
      expect(validateIntentPlan(other), isNotNull);
    });

    test('readback 必填；板面为空时豁免', () {
      final p = parse('{"goal":"enhance","actions":['
          '{"type":"write","text":"x","rect":[10,20,100,40]}]}');
      expect(validateIntentPlan(p), isNotNull, reason: '板面非空必须 readback');
      expect(validateIntentPlan(p, boardEmpty: true), isNull);
    });

    test('系统提示：智能完善以「完整作品」为目标，并带作品预设；普通请求不带', () {
      final s = intentSystemPrompt(
        userText: '',
        categories: const [],
        img: img,
        enhance: true,
      );
      expect(s, contains('完整作品'));
      expect(s, contains('作品类型'));
      for (final p in kCompositionPresets) {
        expect(s, contains(p.name), reason: '预设「${p.name}」要进提示词');
        expect(p.layout, isNotEmpty);
        expect(p.style, isNotEmpty);
      }
      expect(s, contains('自由画面'));
      // 先定作品与构图，再给动作；不是机械地堆元素。
      expect(s, contains('note'));
      expect(s, contains('不要机械地堆元素'));

      final normal = intentSystemPrompt(
        userText: '画只猫',
        categories: const [],
        img: img,
      );
      expect(normal, isNot(contains('作品类型')));
      // 预设清单（标题行）不进普通请求；「黑板报」三个字会作为画布规则出现。
      expect(normal, isNot(contains('可选的作品类型')));
    });

    test('系统提示：enhance 段与空板指令；普通请求不带这段', () {
      final s = intentSystemPrompt(
        userText: '',
        categories: const [('cat', '猫')],
        img: img,
        enhance: true,
        emptyDirective: '请直接画一个有意思的场景。',
      );
      expect(s, contains('智能完善'));
      expect(s, contains('enhance'));
      expect(s, contains('请直接画一个有意思的场景'));
      expect(s, contains('readback'));

      final normal = intentSystemPrompt(
        userText: '画只猫',
        categories: const [('cat', '猫')],
        img: img,
      );
      expect(normal, isNot(contains('本次是「智能完善」')));
    });
  });

  group('动作颜色', () {
    test('色名解析为粉笔色；色板外的颜色回退默认并告警', () {
      final p = parse('{"goal":"write_text","understanding":"u","note":"n",'
          '"actions":['
          '{"type":"write","text":"标题","rect":[10,10,200,60],"color":"黄"},'
          '{"type":"write","text":"过程","rect":[10,80,200,60],"color":" 白 "},'
          '{"type":"write","text":"答案","rect":[10,150,200,60]},'
          '{"type":"box","around":[10,220,200,60],"color":"#123456"}]}');
      expect(p.actions, hasLength(4));
      expect(p.actions[0].color, ChalkPalette.defaults['黄']);
      expect(p.actions[0].colorName, '黄');
      expect(p.actions[1].color, ChalkPalette.defaults['白']);
      expect(p.actions[2].color, isNull, reason: '没写颜色 → 默认色');
      expect(p.actions[3].color, isNull, reason: '不在色板里 → 默认色');
      expect(p.warnings.any((w) => w.contains('#123456')), isTrue,
          reason: '未识别的颜色要告警');
      expect(p.actions[0].summary, contains('黄'));
      expect(p.actions[2].summary, isNot(contains('·')));
    });

    test('色板只认色名；深色十六进制不会被接受（黑板上看不见）', () {
      const pal = ChalkPalette.builtin;
      expect(pal.parse('黄'), ChalkPalette.defaults['黄']);
      expect(pal.parse('#000000'), isNull);
      expect(pal.parse(42), isNull);
      expect(pal.parse(''), isNull);
      expect(pal.nameOf(ChalkPalette.defaults['红']!), '红');
      expect(pal.nameOf(const ui.Color(0xFF010203)), isNull);
    });

    test('从用户粉笔盒构建：同名取第一支；对比度不够的剔除；全被剔除回退内置', () {
      const dark = ui.Color(0xFF101010);
      final pal = ChalkPalette.fromChalks(const [
        ('浅蓝', ui.Color(0xFFA7C6E9)),
        ('浅蓝', ui.Color(0xFF7FA8D8)),
        ('黑', dark),
        ('  ', ui.Color(0xFFF6F1E4)),
      ]);
      expect(pal.names, ['浅蓝']);
      expect(pal.parse('浅蓝'), const ui.Color(0xFFA7C6E9));
      expect(pal.parse('黑'), isNull, reason: '与底色对比度不足，已剔除');
      expect(
          ChalkPalette.contrast(const ui.Color(0xFFF6F1E4), ChalkPalette.board),
          greaterThan(10));
      expect(ChalkPalette.contrast(dark, ChalkPalette.board), lessThan(1.5));
      expect(ChalkPalette.fromChalks(const [('黑', dark)]).names,
          ChalkPalette.builtin.names,
          reason: '一支都不剩 → 内置色板');
    });

    test('用自定义色板解析：内置色名不在用户色板里也算色板外', () {
      final pal = ChalkPalette.fromChalks(const [('浅蓝', ui.Color(0xFFA7C6E9))]);
      final p = parseIntentPlan(
          '{"goal":"write_text","understanding":"u","note":"n","actions":['
          '{"type":"write","text":"标题","rect":[10,10,200,60],"color":"浅蓝"},'
          '{"type":"write","text":"过程","rect":[10,80,200,60],"color":"黄"}]}',
          null,
          palette: pal);
      expect(p.actions[0].color, const ui.Color(0xFFA7C6E9));
      expect(p.actions[1].color, isNull);
      expect(p.warnings.any((w) => w.contains('黄')), isTrue);
    });

    test('提示词列出的是请求色板的颜色', () {
      final pal = ChalkPalette.fromChalks(const [('浅蓝', ui.Color(0xFFA7C6E9))]);
      final s = intentSystemPrompt(
        userText: '画只猫',
        categories: const [('cat', '猫')],
        img: img,
        palette: pal,
      );
      expect(s, contains('color'));
      expect(s, contains('浅蓝'));
      expect(s, isNot(contains('深绿')));
      expect(s, contains('不同部分可以用不同颜色'));
    });
  });
}
