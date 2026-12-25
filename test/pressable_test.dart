import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ui/pressable.dart';

void main() {
  testWidgets('Pressable：按下有缩放 / 变淡反馈，抬起触发一次并恢复', (tester) async {
    final haptics = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        haptics.add(call.arguments);
      }
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    var taps = 0;
    await tester.pumpWidget(CupertinoApp(
      home: CupertinoPageScaffold(
        child: Center(
          child: Semantics(
            button: true,
            label: '测试按钮',
            child: Pressable(
              onTap: () => taps++,
              child: const SizedBox(
                width: 120,
                height: 44,
                child: Center(child: Text('按钮')),
              ),
            ),
          ),
        ),
      ),
    ));

    final scale = find.descendant(
        of: find.byType(Pressable), matching: find.byType(AnimatedScale));
    final opacity = find.descendant(
        of: find.byType(Pressable), matching: find.byType(AnimatedOpacity));

    final gesture = await tester.startGesture(tester.getCenter(find.text('按钮')));
    await tester.pump();
    expect(tester.widget<AnimatedScale>(scale).scale, lessThan(1));
    expect(tester.widget<AnimatedOpacity>(opacity).opacity, lessThan(1));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(tester.widget<AnimatedScale>(scale).scale, 1);
    expect(tester.widget<AnimatedOpacity>(opacity).opacity, 1);
    expect(haptics, contains('HapticFeedbackType.selectionClick'));
  });

  testWidgets('Pressable：onTap 为 null 时不响应也不报错', (tester) async {
    var taps = 0;
    await tester.pumpWidget(CupertinoApp(
      home: CupertinoPageScaffold(
        child: Center(
          child: Pressable(
            child: GestureDetector(
              onTap: () => taps++,
              child: const SizedBox(width: 80, height: 44, child: Text('禁')),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('禁'));
    await tester.pumpAndSettle();
    expect(taps, 1, reason: '禁用态只关闭 Pressable 自己的反馈，不吞子节点手势');
  });
}
