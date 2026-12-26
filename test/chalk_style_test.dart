import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/ui/app_palette.dart';
import 'package:chalkboard_mvp/ui/chalk_presets.dart';
import 'package:chalkboard_mvp/ui/chalk_tray.dart';
import 'package:chalkboard_mvp/ui/chrome/chrome.dart';

Future<void> _pumpTray(
  WidgetTester tester, {
  required Brightness surface,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final palette = AppPalette.of(surface, AccentChoice.yellow);
  await tester.pumpWidget(AppPaletteScope(
    palette: palette,
    child: CupertinoApp(
      home: Center(
        child: ChromeSurfaceTone(
          brightness: surface,
          child: SizedBox(
            width: 374,
            child: ChalkTray(
              tool: Tool.chalk,
              presets: kDefaultChalkPresets,
              activeChalk: 1,
              onPickChalk: (_) {},
              onEditChalk: (_) {},
              onAddChalk: () {},
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('粉笔盒：深色托盘有新盒面绘制、7 支粉笔与选中态，无溢出', (tester) async {
    await _pumpTray(tester, surface: Brightness.dark);

    expect(find.byKey(const Key('chalk-tray-surface')), findsOneWidget);
    expect(find.byType(ChalkStick), findsNWidgets(kDefaultChalkPresets.length));
    expect(find.byKey(const ValueKey('chalk-0')), findsOneWidget);
    expect(find.byKey(const Key('chalk-add')), findsOneWidget);
    final selected = tester.widget<Text>(find.text('白50'));
    expect(selected.style?.color, const Color(0xFFF6F1E4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('粉笔盒：浅色托盘标签使用深色字，选中态清晰', (tester) async {
    await _pumpTray(tester, surface: Brightness.light);

    expect(find.byKey(const Key('chalk-tray-surface')), findsOneWidget);
    expect(find.byType(ChalkStick), findsNWidgets(kDefaultChalkPresets.length));
    final light = AppPalette.of(Brightness.light, AccentChoice.yellow);
    final selected = tester.widget<Text>(find.text('白50'));
    expect(selected.style?.color, light.label);
    final unselected = tester.widget<Text>(find.text('白35'));
    expect(unselected.style?.color, light.secondaryLabel);
    expect(tester.takeException(), isNull);
  });

  testWidgets('粉笔造型：最细 / 最粗 / 工具坞小粉笔都正常绘制', (tester) async {
    final presets = [
      ChalkPreset(color: const Color(0xFFF6F1E4), grade: 5),
      ChalkPreset(color: const Color(0xFFEBD65A), grade: 100),
      const ChalkPreset(color: Color(0xFFF2AEC0), grade: 50),
    ];
    await tester.pumpWidget(CupertinoApp(
      home: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < presets.length; i++)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ChalkStick(
                      color: presets[i].color,
                      width: chalkStickWidth(presets[i]),
                      height: chalkStickHeight(presets[i]),
                      angle: chalkStickAngle(i),
                      seed: i,
                    ),
                    ChalkStick(
                      color: presets[i].color,
                      width: chalkMiniWidth(presets[i]),
                      height: 21,
                      angle: chalkStickAngle(i),
                      seed: i,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ));
    await tester.pump();
    expect(find.byType(ChalkStick), findsNWidgets(6));
    expect(tester.takeException(), isNull);
  });
}
