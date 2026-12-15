import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/intent_history.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';

void main() {
  IntentTurn turn(String text, {String? summary}) => IntentTurn(
        userText: text,
        goal: IntentGoal.drawObject,
        understanding: '理解',
        summary: [summary ?? '画：猫'],
      );

  test('最多保留最近 3 轮', () {
    final h = IntentHistory();
    for (var i = 1; i <= 5; i++) {
      h.add(turn('第 $i 句'));
    }
    expect(h.turns.length, IntentHistory.maxTurns);
    expect(h.turns.first.userText, '第 3 句');
    expect(h.turns.last.userText, '第 5 句');
  });

  test('promptText 带序号与摘要；空历史返回空串', () {
    final h = IntentHistory();
    expect(h.promptText, '');
    h.add(turn('画一只猫'));
    h.add(const IntentTurn(
      userText: '',
      goal: IntentGoal.enhance,
      understanding: '完善',
      summary: ['写：你好'],
    ));
    final text = h.promptText;
    expect(text, contains('1. 「画一只猫」 → 画物体：画：猫'));
    expect(text, contains('（长按智能完善）'));
  });

  test('clear 清空', () {
    final h = IntentHistory()..add(turn('x'));
    h.clear();
    expect(h.turns, isEmpty);
    expect(h.promptText, '');
  });

  test('长文本在 promptLine 里截断', () {
    final t = turn('长' * 100, summary: '画：${'猫' * 120}');
    final line = t.promptLine;
    expect(line.length, lessThan(220));
    expect(line, contains('…'));
  });
}
