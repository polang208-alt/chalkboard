import 'package:flutter/widgets.dart' show Brightness, ValueNotifier;

import '../ai/ai_storage.dart' as kv;

/// 外观模式：跟随系统 / 浅色 / 深色。
enum AppearanceMode { system, light, dark }

const String kAppearanceKey = 'appearance.mode.v1';

/// 当前外观模式。启动时由 [loadAppearance] 读入；设置页改它，整棵树跟着重建。
final ValueNotifier<AppearanceMode> appearanceMode =
    ValueNotifier(AppearanceMode.system);

/// 读设置；没配过 / 未知值 → 跟随系统。
void loadAppearance() {
  final saved = kv.read(kAppearanceKey);
  appearanceMode.value = AppearanceMode.values.firstWhere(
    (m) => m.name == saved,
    orElse: () => AppearanceMode.system,
  );
}

/// 落盘并立刻生效。
void saveAppearance(AppearanceMode mode) {
  appearanceMode.value = mode;
  kv.write(kAppearanceKey, mode.name);
}

/// 解析出实际亮度：跟随系统时用系统的深浅。
Brightness resolveAppearance(AppearanceMode mode, Brightness platform) =>
    switch (mode) {
      AppearanceMode.system => platform,
      AppearanceMode.light => Brightness.light,
      AppearanceMode.dark => Brightness.dark,
    };
