import 'package:flutter/widgets.dart' show Brightness;
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;
import 'package:chalkboard_mvp/ui/appearance.dart';
import 'package:chalkboard_mvp/ui/board_tone.dart';

void main() {
  setUp(() {
    kv.write(kAppearanceKey, '');
    kv.write(kCanvasTopBarKey, '');
    kv.write(kBoardToneKey, '');
    canvasTopBarMode.value = CanvasTopBarMode.canvas;
    boardTone.value = BoardTone.inkGreen;
    loadAppearance();
  });

  tearDown(() {
    canvasTopBarMode.value = CanvasTopBarMode.canvas;
    boardTone.value = BoardTone.inkGreen;
  });

  test('外观：没配过 → 跟随系统；改过能落盘并读回', () {
    expect(appearanceMode.value, AppearanceMode.system);

    saveAppearance(AppearanceMode.dark);
    expect(appearanceMode.value, AppearanceMode.dark);

    appearanceMode.value = AppearanceMode.system; // 模拟重启
    loadAppearance();
    expect(appearanceMode.value, AppearanceMode.dark);
  });

  test('外观：解析亮度（跟随系统用系统深浅）', () {
    expect(resolveAppearance(AppearanceMode.system, Brightness.light),
        Brightness.light);
    expect(resolveAppearance(AppearanceMode.system, Brightness.dark),
        Brightness.dark);
    expect(resolveAppearance(AppearanceMode.light, Brightness.dark),
        Brightness.light);
    expect(resolveAppearance(AppearanceMode.dark, Brightness.light),
        Brightness.dark);
  });

  test('画布顶栏：默认适配黑板；改过能落盘并读回，坏值回退默认', () {
    expect(canvasTopBarMode.value, CanvasTopBarMode.canvas);

    saveCanvasTopBarMode(CanvasTopBarMode.appearance);
    expect(canvasTopBarMode.value, CanvasTopBarMode.appearance);
    expect(kv.read(kCanvasTopBarKey), 'appearance');

    canvasTopBarMode.value = CanvasTopBarMode.canvas; // 模拟重启
    loadAppearance();
    expect(canvasTopBarMode.value, CanvasTopBarMode.appearance);

    kv.write(kCanvasTopBarKey, 'not-a-mode');
    loadAppearance();
    expect(canvasTopBarMode.value, CanvasTopBarMode.canvas);
  });

  test('外观初始化：一并读回黑板色', () {
    kv.write(kBoardToneKey, 'deep_green');
    boardTone.value = BoardTone.inkGreen;
    loadAppearance();
    expect(boardTone.value, BoardTone.deepGreen);
  });
}
