import 'package:chalkboard_mvp/ai/agent_roles.dart';
import 'package:chalkboard_mvp/ai/board_skill.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('本地路由', () {
    test('单一意图 → 专职角色', () {
      expect(routeAgentRole('画只猫'), AgentRole.drawer);
      expect(routeAgentRole('在右上角画一座房子'), AgentRole.drawer);
      expect(routeAgentRole('写个标题'), AgentRole.writer);
      expect(routeAgentRole('把这段续写下去'), AgentRole.writer);
      expect(routeAgentRole('帮我把重点框出来'), AgentRole.organizer);
      expect(routeAgentRole('整理一下版面'), AgentRole.organizer);
      expect(routeAgentRole('讲讲这道题为什么'), AgentRole.explainer);
      expect(routeAgentRole('把这一步讲清楚'), AgentRole.explainer);
    });

    test('多意图或拿不准 → 全能（null），行为与拆分前一致', () {
      expect(routeAgentRole('画只猫并把重点框出来'), isNull);
      expect(routeAgentRole('写个标题并画个边框'), isNull);
      expect(routeAgentRole('帮我看看这块板'), isNull);
      expect(routeAgentRole(''), isNull);
      expect(routeAgentRole('   '), isNull);
    });
  });

  group('角色边界', () {
    test('每个角色只拿自己的工具；全能拿全部', () {
      expect(kAgentRoles[AgentRole.drawer]!.tools, ['draw_svg', 'lesson_step']);
      expect(kAgentRoles[AgentRole.writer]!.tools, ['write']);
      expect(kAgentRoles[AgentRole.organizer]!.tools, [
        'move',
        'divide',
        'box',
        'underline',
        'arrow',
        'focus_region',
        'fit_board',
      ]);
      expect(kAgentRoles[AgentRole.explainer]!.tools, ['lesson_step']);
      expect(kAgentRoles[AgentRole.general]!.tools, isNull);
      expect(kAgentRoles[AgentRole.general]!.promptNote, isNull);
    });

    test('工具都在注册表里且对模型开放；写手不画图、整理者不新增内容', () {
      for (final spec in kAgentRoles.values) {
        final skills = spec.skills;
        if (skills == null) continue;
        for (final s in skills) {
          expect(s.exposed, isTrue, reason: s.type);
        }
      }
      final writer =
          kAgentRoles[AgentRole.writer]!.skills!.map((s) => s.type).toList();
      expect(writer, isNot(contains('draw_svg')));
      expect(writer, isNot(contains('box')));
      final organizer =
          kAgentRoles[AgentRole.organizer]!.skills!.map((s) => s.type).toList();
      expect(organizer, isNot(contains('write')));
      expect(organizer, isNot(contains('draw_svg')));
      final explainer =
          kAgentRoles[AgentRole.explainer]!.skills!.map((s) => s.type).toList();
      expect(explainer, [lessonStepToolType]);
    });

    test('角色说明写清职责与边界', () {
      final note = kAgentRoles[AgentRole.drawer]!.promptNote!;
      expect(note, contains('画师'));
      expect(note, contains('不写大段文字'));
      expect(note, contains('只能使用上面列出的工具'));
    });
  });
}
