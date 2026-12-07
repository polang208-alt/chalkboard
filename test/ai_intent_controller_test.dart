import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ui/controllers/ai_intent_controller.dart';

void main() {
  test('规划/落笔/取消状态转移', () {
    final c = AiIntentController();
    expect(c.busy, isFalse);
    c.beginPlanning();
    expect(c.busy, isTrue);
    expect(c.cancelRequested, isFalse);
    c.requestCancel();
    expect(c.cancelRequested, isTrue);
    c.endPlanning();
    expect(c.planning, isFalse);

    c.beginWriting();
    expect(c.busy, isTrue);
    c.endWriting();
    expect(c.busy, isFalse);
    c.clear();
    expect(c.cancelRequested, isFalse);
  });

  test('新一轮规划会清掉上一轮取消标记', () {
    final c = AiIntentController()..requestCancel();
    expect(c.cancelRequested, isTrue);
    c.beginPlanning();
    expect(c.cancelRequested, isFalse);
  });
}
