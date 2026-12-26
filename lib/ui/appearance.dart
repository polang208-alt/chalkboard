import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart'
    show Brightness, ValueNotifier, WidgetsBinding;

import '../ai/ai_storage.dart' as kv;
import 'app_palette.dart';
import 'board_tone.dart';

/// 外观模式：跟随系统 / 浅色 / 深色。
enum AppearanceMode { system, light, dark }

/// 画布顶栏配色：画布始终是深色黑板，顶栏可单独选适配黑板或跟随 app 外观。
enum CanvasTopBarMode {
  /// 深色顶栏 + 浅色文字图标（推荐；浅色外观下也清晰）。
  canvas,

  /// 跟随 app 的浅色 / 深色主题（浅色主题下顶栏变浅）。
  appearance,
}

const String kAppearanceKey = 'appearance.mode.v1';
const String kAccentKey = 'appearance.accent.v1';
const String kCanvasTopBarKey = 'appearance.canvas_top_bar.v1';

/// 当前外观模式。启动时由 [loadAppearance] 读入；设置页改它，整棵树跟着重建。
final ValueNotifier<AppearanceMode> appearanceMode =
    ValueNotifier(AppearanceMode.system);

/// 当前画布顶栏配色。
final ValueNotifier<CanvasTopBarMode> canvasTopBarMode =
    ValueNotifier(CanvasTopBarMode.canvas);

/// 当前强调色。
final ValueNotifier<AccentChoice> accentChoice =
    ValueNotifier(AccentChoice.yellow);

/// 读设置；没配过 / 未知值 → 跟随系统、粉笔黄。
void loadAppearance() {
  final saved = kv.read(kAppearanceKey);
  appearanceMode.value = AppearanceMode.values.firstWhere(
    (m) => m.name == saved,
    orElse: () => AppearanceMode.system,
  );
  final accent = kv.read(kAccentKey);
  accentChoice.value = AccentChoice.values.firstWhere(
    (a) => a.name == accent,
    orElse: () => AccentChoice.yellow,
  );
  final topBar = kv.read(kCanvasTopBarKey);
  canvasTopBarMode.value = CanvasTopBarMode.values.firstWhere(
    (m) => m.name == topBar,
    orElse: () => CanvasTopBarMode.canvas,
  );
  loadBoardTone();
}

/// 落盘并立刻生效。
void saveAppearance(AppearanceMode mode) {
  appearanceMode.value = mode;
  kv.write(kAppearanceKey, mode.name);
  applyNativeAppearance();
}

/// 落盘并立刻生效。
void saveAccent(AccentChoice choice) {
  accentChoice.value = choice;
  kv.write(kAccentKey, choice.name);
  applyNativeAppearance();
}

/// 落盘并立刻生效。
void saveCanvasTopBarMode(CanvasTopBarMode mode) {
  canvasTopBarMode.value = mode;
  kv.write(kCanvasTopBarKey, mode.name);
}

/// 解析出实际亮度：跟随系统时用系统的深浅。
Brightness resolveAppearance(AppearanceMode mode, Brightness platform) =>
    switch (mode) {
      AppearanceMode.system => platform,
      AppearanceMode.light => Brightness.light,
      AppearanceMode.dark => Brightness.dark,
    };

/// 当前的实际亮度（主 app 里用）。
Brightness get currentBrightness => resolveAppearance(appearanceMode.value,
    WidgetsBinding.instance.platformDispatcher.platformBrightness);

const _nativeAppearance = MethodChannel('chalkboard/appearance');

/// 把外观设置告诉原生层：原生导航栏、玻璃面板、警告框跟 app 的设置走，
/// 而不是只跟系统（app 里选深色、系统是浅色时两边要一致）。
/// web 与没有原生层的平台没有处理器，失败就当没发生。
void applyNativeAppearance() {
  final accent = accentColors(accentChoice.value);
  _nativeAppearance.invokeMethod<void>('setAppearance', {
    'style': appearanceMode.value.name,
    'accentLight': accent.light.toARGB32(),
    'accentDark': accent.dark.toARGB32(),
  }).catchError((Object _) {});
}
