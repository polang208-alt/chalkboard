import 'package:flutter/services.dart';

/// 誊写字体按需注册：字体只作为普通 asset 打包，不进 FontManifest，
/// 避免引擎启动即预取（旧版每次冷开多下 20MB）。仅在真正要渲染誊写时调用。
Future<void> ensureFontsReady() => _pending ??= _load();

Future<void>? _pending;

Future<void> _load() async {
  try {
    final loader = FontLoader('LXGWWenKai')
      ..addFont(rootBundle.load('assets/fonts/LXGWWenKai-Medium.gbk.ttf'));
    await loader.load();
  } catch (_) {
    _pending = null; // 允许下次重试
  }
}
