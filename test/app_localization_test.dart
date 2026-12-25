import 'package:chalkboard_mvp/main.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Chinese locale provides Cupertino localizations',
      (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);

    await tester.pumpWidget(const ChalkboardApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    final context = tester.element(find.byType(ChalkboardHome));
    expect(CupertinoLocalizations.of(context).alertDialogLabel, isNotEmpty);
  });

  testWidgets('English system locale falls back to Simplified Chinese',
      (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);

    await tester.pumpWidget(const ChalkboardApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    final context = tester.element(find.byType(ChalkboardHome));
    expect(Localizations.localeOf(context), const Locale('zh', 'CN'));
    expect(CupertinoLocalizations.of(context).alertDialogLabel, isNotEmpty);
  });
}
