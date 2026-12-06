import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/intent_plan.dart';
import 'package:chalkboard_mvp/ai/readback_guard.dart';

IntentPlan plan(String? readback, {IntentGoal goal = IntentGoal.answer}) =>
    IntentPlan(
      goal: goal,
      understanding: '',
      note: '',
      actions: const [],
      readback: readback,
    );

void main() {
  test('算式被读成孤立数字 → 必须逐字符重读', () {
    expect(
      needsStrictMathReadback(
        plan: plan('板上可见两个 2，按加法理解'),
        userText: '3x+6=?',
      ),
      isTrue,
    );
    expect(
      needsStrictMathReadback(
        plan: plan('2+2=4'),
        userText: '3x+6=?',
      ),
      isFalse,
      reason: '有运算符，已按算式读',
    );
  });

  test('普通文字目标不触发数学重读', () {
    expect(
      needsStrictMathReadback(
        plan: plan('今天天气很好'),
        userText: '把这段续写下去',
      ),
      isFalse,
    );
  });

  test('没有 readback 或目标不需要读板 → 不触发', () {
    expect(
      needsStrictMathReadback(
        plan: plan(null),
        userText: '3x+6=?',
      ),
      isFalse,
    );
    expect(
      needsStrictMathReadback(
        plan: plan('2', goal: IntentGoal.reorganize),
        userText: '整理一下',
      ),
      isFalse,
    );
  });

  test('readback 有数字但用户没有数学意图 → 不触发', () {
    expect(
      needsStrictMathReadback(
        plan: plan('第 3 块板'),
        userText: '把重点框出来',
      ),
      isFalse,
    );
  });
}
