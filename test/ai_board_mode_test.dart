import 'package:chalkboard_mvp/ai/ai_board_mode.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('明确的画图和图解请求优先去临时板', () {
    expect(guessAiBoardMode('请帮我画一只猫'), AiBoardMode.draw);
    expect(guessAiBoardMode('画一只猫，再标注耳朵'), AiBoardMode.draw);
    expect(guessAiBoardMode('三角形面积为什么除以二？'), AiBoardMode.explain);
    expect(guessAiBoardMode('用图讲讲分数的乘法'), AiBoardMode.explain);
  });

  test('只有明确涉及板面操作才自动建议当前板', () {
    expect(guessAiBoardMode('把这段续写下去'), AiBoardMode.edit);
    expect(guessAiBoardMode('画只小猫在右上角'), AiBoardMode.edit);
    expect(guessAiBoardMode('帮我整理当前板'), AiBoardMode.edit);
    expect(guessAiBoardMode('帮我把重点框出来'), AiBoardMode.edit);
    for (final text in ['', '小猫', '解释这一步', '把这个改一下']) {
      expect(guessAiBoardMode(text), isNull, reason: text);
    }
  });
}
