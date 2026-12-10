import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ui/pages/settings_page.dart';

void main() {
  testWidgets('设置页：与项目柜同款标题，并有可用的返回按钮', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(CupertinoApp(
      home: Builder(
        builder: (ctx) => CupertinoButton(
          onPressed: () => Navigator.push(ctx,
              CupertinoPageRoute(builder: (_) => const SettingsPage())),
          child: const Text('go'),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();

    expect(find.text('设置'), findsOneWidget);
    expect(find.byKey(const Key('settings-back')), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings-back')));
    await tester.pumpAndSettle();
    expect(find.text('go'), findsOneWidget);
  });
}
