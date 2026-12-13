import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/ui/app_palette.dart';
import 'package:chalkboard_mvp/ui/chalk_presets.dart';
import 'package:chalkboard_mvp/ui/chalk_theme.dart';
import 'package:chalkboard_mvp/ui/chrome/chrome_types.dart';
import 'package:chalkboard_mvp/ui/compact_dock.dart';

void main() {
  testWidgets('浅色玻璃上工具坞用深色前景（文字与 AI 图标）', (tester) async {
    final palette = AppPalette.of(Brightness.light, AccentChoice.yellow);
    await tester.pumpWidget(CupertinoApp(
      home: AppPaletteScope(
        palette: palette,
        child: ChromeSurfaceTone(
          brightness: Brightness.light,
          child: Center(
            child: CompactDock(
              tool: Tool.chalk,
              presets: kDefaultChalkPresets,
              activeChalk: 1,
              trayOpen: false,
              aiBusy: false,
              canUndo: true,
              canRedo: false,
              onOpenTray: () {},
              onToggleEraser: () {},
              onUndo: () {},
              onRedo: () {},
              onAi: () {},
              onFocus: () {},
            ),
          ),
        ),
      ),
    ));

    // 浅色玻璃：粉笔名不能再是奶油白，AI 也不能是淡青。
    final label = tester.widget<Text>(find.text('白50'));
    expect(label.style!.color, palette.label);
    final ai = tester.widget<Icon>(find.byIcon(CupertinoIcons.sparkles));
    expect(ai.color, palette.ai);
    // 撤销/重做/专注：浅色玻璃上用深灰，不用原来的浅绿灰。
    final undo = tester.widget<Icon>(find.descendant(
      of: find.byKey(const Key('undo')),
      matching: find.byType(Icon),
    ));
    expect(undo.color, palette.icon);
  });

  testWidgets('深色卡片（cupertino 后端）上仍用浅色前景', (tester) async {
    // web/桌面：ChromeGlass 是固定的深绿卡片，浅色外观下也不能换成深色字。
    final palette = AppPalette.of(Brightness.light, AccentChoice.yellow);
    await tester.pumpWidget(CupertinoApp(
      home: AppPaletteScope(
        palette: palette,
        child: ChromeSurfaceTone(
          brightness: Brightness.dark,
          child: Center(
            child: CompactDock(
              tool: Tool.chalk,
              presets: kDefaultChalkPresets,
              activeChalk: 1,
              trayOpen: false,
              aiBusy: false,
              canUndo: true,
              canRedo: false,
              onOpenTray: () {},
              onToggleEraser: () {},
              onUndo: () {},
              onRedo: () {},
              onAi: () {},
              onFocus: () {},
            ),
          ),
        ),
      ),
    ));

    final label = tester.widget<Text>(find.text('白50'));
    expect(label.style!.color, ChalkColors.cream);
    final ai = tester.widget<Icon>(find.byIcon(CupertinoIcons.sparkles));
    expect(ai.color, ChalkColors.cyan);
  });
}
