import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;
import 'package:chalkboard_mvp/ui/board_page.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pumpHome(WidgetTester tester) async {
  saveStudioMode(StudioMode.paged);
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
}

void main() {
  setUp(() {
    kv.write(kOnboardingHintSeenKey, '');
  });

  tearDown(() {
    kv.write(kOnboardingHintSeenKey, '');
  });

  testWidgets('首次进入空画板显示上手提示，点「知道了」收起并记住', (tester) async {
    await _pumpHome(tester);

    expect(find.byKey(const Key('onboarding-hint')), findsOneWidget);
    expect(find.textContaining('直接写画'), findsOneWidget);

    await tester.tap(find.byKey(const Key('onboarding-dismiss')));
    await tester.pump();

    expect(find.byKey(const Key('onboarding-hint')), findsNothing);
    expect(kv.read(kOnboardingHintSeenKey), '1');

    // 再开一次不再出现。
    await _pumpHome(tester);
    expect(find.byKey(const Key('onboarding-hint')), findsNothing);
  });

  testWidgets('第一次在画布落笔即收起提示并记住，不打断书写', (tester) async {
    await _pumpHome(tester);
    expect(find.byKey(const Key('onboarding-hint')), findsOneWidget);

    final g = await tester.startGesture(const Offset(195, 300));
    await g.moveBy(const Offset(40, 10));
    await g.up();
    await tester.pump();

    expect(find.byKey(const Key('onboarding-hint')), findsNothing);
    expect(kv.read(kOnboardingHintSeenKey), '1');
    final page = tester.widget<BoardPage>(find.byType(BoardPage).first);
    expect(page.engine.doc.strokes, isNotEmpty);
  });

  testWidgets('已读过的用户不再看到提示', (tester) async {
    kv.write(kOnboardingHintSeenKey, '1');
    await _pumpHome(tester);
    expect(find.byKey(const Key('onboarding-hint')), findsNothing);
  });

  testWidgets('大号字体（2.0×）：首次画布与上手提示不溢出', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pumpHome(tester);
    expect(find.byKey(const Key('onboarding-hint')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('onboarding-dismiss')));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
