import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/ui/brush_settings.dart';
import 'package:chalkboard_mvp/ui/pages/settings_page.dart';

Future<void> _openSettings(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(CupertinoApp(
    home: Builder(
      builder: (ctx) => CupertinoButton(
        onPressed: () => Navigator.push(
            ctx, CupertinoPageRoute(builder: (_) => const SettingsPage())),
        child: const Text('go'),
      ),
    ),
  ));
  await tester.tap(find.text('go'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => kv.write(kMachineBrushKey, ''));

  testWidgets('设置页：与项目柜同款标题，并有可用的返回按钮', (tester) async {
    await _openSettings(tester);

    expect(find.text('设置'), findsOneWidget);
    expect(find.byKey(const Key('settings-back')), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings-back')));
    await tester.pumpAndSettle();
    expect(find.text('go'), findsOneWidget);
  });

  testWidgets('设置页：AI 与描摹的笔刷默认经典粉笔，可切到粉笔感并落盘',
      (tester) async {
    await _openSettings(tester);

    expect(loadMachineBrush(), BrushKind.chalk, reason: '没配过 → 经典粉笔');

    // 这一节在长列表下方：先滚到可见，再点。
    await tester.scrollUntilVisible(find.text('AI 与描摹的笔刷'), 300);
    await tester.pumpAndSettle();
    expect(find.text('AI 与描摹的笔刷'), findsOneWidget);

    final dry = find.byKey(const ValueKey('machine-brush-chalk_dry'));
    await tester.ensureVisible(dry);
    await tester.pumpAndSettle();
    await tester.tap(dry);
    await tester.pumpAndSettle();

    expect(loadMachineBrush(), BrushKind.chalkDry);
    expect(kv.read(kMachineBrushKey), 'chalk_dry');
  });

  test('机器笔刷设置：未知值 → 经典粉笔', () {
    kv.write(kMachineBrushKey, 'pencil');
    expect(loadMachineBrush(), BrushKind.chalk);
    saveMachineBrush(BrushKind.chalkDry);
    expect(loadMachineBrush(), BrushKind.chalkDry);
  });
}
