import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/overlay_controller.dart';

void main() {
  group('OverlayController', () {
    testWidgets('show 后 5 秒无操作自动隐藏；poke 推迟淡出', (tester) async {
      final c = OverlayController();
      c.show();
      expect(c.visible, isTrue);

      await tester.pump(const Duration(seconds: 4));
      c.poke(); // 活动重置计时
      await tester.pump(const Duration(seconds: 4));
      expect(c.visible, isTrue);

      await tester.pump(const Duration(seconds: 5, milliseconds: 200));
      expect(c.visible, isFalse);
      c.dispose();
    });

    testWidgets('toggle 语义：呼出/隐藏', (tester) async {
      final c = OverlayController();
      c.toggle();
      expect(c.visible, isTrue);
      c.toggle();
      expect(c.visible, isFalse);
      c.dispose();
    });
  });

  group('双指轻点呼出工具（板组模式手势机）', () {
    testWidgets('两指同落、位移<10pt、快速抬起 → 工具出现；5 秒后淡出', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: ChalkboardHome()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final g1 = await tester.startGesture(const Offset(120, 400));
      final g2 = await tester.startGesture(const Offset(170, 440));
      await tester.pump(const Duration(milliseconds: 80));
      await g1.up();
      await g2.up();
      await tester.pump();
      await tester.pumpAndSettle();

      final tray = tester.widget<AnimatedOpacity>(
          find.byKey(const Key('ui-fade-tray')));
      expect(tray.opacity, 1.0);
      final top = tester.widget<AnimatedOpacity>(
          find.byKey(const Key('ui-fade-top')));
      expect(top.opacity, 1.0);

      // 5 秒无操作 → 淡出
      await tester.pump(const Duration(seconds: 5, milliseconds: 300));
      await tester.pumpAndSettle();
      expect(
        tester.widget<AnimatedOpacity>(find.byKey(const Key('ui-fade-tray'))).opacity,
        0.0,
      );
    });

    testWidgets('双指拖动（位移大）→ 判导航而非轻点，工具不出现', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: ChalkboardHome()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final g1 = await tester.startGesture(const Offset(120, 400));
      final g2 = await tester.startGesture(const Offset(170, 440));
      await tester.pump(const Duration(milliseconds: 40));
      await g1.moveBy(const Offset(-60, 0));
      await g2.moveBy(const Offset(-60, 0));
      await tester.pump(const Duration(milliseconds: 40));
      await g1.up();
      await g2.up();
      await tester.pumpAndSettle();

      // 位移 60pt > 阈值 → 导航（切板判定/回弹），不是轻点
      expect(
        tester.widget<AnimatedOpacity>(find.byKey(const Key('ui-fade-tray'))).opacity,
        0.0,
      );
    });

    // 注：两指落下间隔（≤150ms）与抬起时长（≤300ms）的拒判基于 PointerEvent
    // timeStamp；测试环境事件时间戳恒为零值无法模拟时间间隔，这两条阈值
    // 语义由真机验收覆盖（长按不抬/慢落两指均不会误呼出）。
  });
}
