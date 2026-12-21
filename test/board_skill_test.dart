import 'package:chalkboard_mvp/ai/board_skill.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
import 'package:chalkboard_mvp/ai/intent_transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('技能注册表', () {
    test('每个动作种类恰好一个技能', () {
      for (final kind in IntentKind.values) {
        final matches = kBoardSkills.where((s) => s.kind == kind);
        expect(matches, hasLength(1), reason: '${kind.name} 应当恰好一个技能');
        expect(boardSkillFor(kind), isNotNull);
      }
      expect(kBoardSkills, hasLength(IntentKind.values.length));
      expect(kBoardSkills.map((s) => s.type).toSet(), hasLength(kBoardSkills.length),
          reason: 'type 不能重复');
    });

    test('作用范围：新增内容 / 修饰重排 / 视图', () {
      Set<IntentKind> of(SkillScope scope) =>
          {for (final s in kBoardSkills) if (s.scope == scope) s.kind};
      expect(of(SkillScope.content), {
        IntentKind.write,
        IntentKind.draw,
        IntentKind.drawSvg,
        IntentKind.lessonStep,
      });
      expect(of(SkillScope.decoration), {
        IntentKind.move,
        IntentKind.box,
        IntentKind.underline,
        IntentKind.arrow,
        IntentKind.divide,
      });
      expect(of(SkillScope.view), {
        IntentKind.switchBoard,
        IntentKind.addBoard,
        IntentKind.focusRegion,
        IntentKind.fitBoard,
      });
    });

    test('JSON 计划里的动作：draw（Quick Draw）与 lesson_step 不在其中，其余按协议顺序', () {
      expect(
        planActionSkills.map((s) => s.type).toList(),
        [
          'write',
          'draw_svg',
          'move',
          'box',
          'underline',
          'arrow',
          'divide',
          'switch_board',
          'add_board',
          'focus_region',
          'fit_board',
        ],
      );
      // 板书步骤只在工具调用里出现。
      expect(planActionSkills.map((s) => s.kind), isNot(contains(IntentKind.lessonStep)));
      expect(exposedBoardSkills.map((s) => s.type), contains(lessonStepToolType));
      final lesson = boardSkillFor(IntentKind.lessonStep)!;
      expect(lesson.inPlan, isFalse);
      expect(lesson.required, ['title', 'caption', 'marks']);
    });

    test('type 与别名解析（含 draw 带 svg 路径 → draw_svg）', () {
      void expectKind(String raw, IntentKind kind, {bool hasSvg = false}) {
        expect(boardSkillForType(raw, hasSvg: hasSvg)?.kind, kind,
            reason: '「$raw」');
      }

      expectKind('write', IntentKind.write);
      expectKind(' WRITE_TEXT ', IntentKind.write);
      expectKind('写', IntentKind.write);
      expectKind('draw_svg', IntentKind.drawSvg);
      expectKind('svg', IntentKind.drawSvg);
      expectKind('draw', IntentKind.draw);
      expectKind('draw', IntentKind.drawSvg, hasSvg: true);
      expectKind('draw_object', IntentKind.drawSvg, hasSvg: true);
      expectKind('画', IntentKind.draw);
      expectKind('move', IntentKind.move);
      expectKind('group', IntentKind.move);
      expectKind('box', IntentKind.box);
      expectKind('rect', IntentKind.box);
      expectKind('underline', IntentKind.underline);
      expectKind('line', IntentKind.underline);
      expectKind('arrow', IntentKind.arrow);
      expectKind('divide', IntentKind.divide);
      expectKind('separator', IntentKind.divide);
      expectKind('switch_board', IntentKind.switchBoard);
      expectKind('切板', IntentKind.switchBoard);
      expectKind('add_board', IntentKind.addBoard);
      expectKind('focus_region', IntentKind.focusRegion);
      expectKind('fit_board', IntentKind.fitBoard);
      expect(boardSkillForType('nope'), isNull);
      expect(boardSkillForType(''), isNull);
    });

    test('schema 与提示词动作清单都从注册表生成', () {
      final schema = intentPlanJsonSchema['properties']['actions']['items']
          ['oneOf'] as List;
      expect(schema.map((v) => v['properties']['type']['const']).toList(),
          planActionSkills.map((s) => s.type).toList());
      for (final v in schema) {
        expect(v['required'], contains('type'));
        expect(v['additionalProperties'], isTrue);
      }

      final line = boardActionPromptLine();
      expect(
        line,
        '动作：write{text,rect}、draw_svg{svg,rect,label}、move{from,to}、'
        'box{around,label}、underline{around}、arrow{from,to}、divide{at}、'
        'switch_board{index}、add_board、focus_region{rect}、fit_board；'
        'rect=[x,y,宽,高]；每个动作都可以加一个 color 字段。',
      );
      expect(intentSystemPrompt(userText: '画只猫', categories: const []),
          contains(line));
    });
  });
}
