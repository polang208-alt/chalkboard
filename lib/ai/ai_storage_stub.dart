// 非 web 平台（iOS/Android）：shared_preferences 持久化 + 同步内存缓存。
//
// read()/write() 保持同步接口（调用方遍布 UI），真实存储经 ensureStorageReady()
// 在 main() 里预加载进内存缓存；写操作同步更新缓存后异步落盘（失败只记日志，
// 仅本次会话生效）。测试环境无插件时 getInstance 抛异常被捕获，行为退化为
// 进程内存存储。
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

final Map<String, String> _mem = {};
bool _loaded = false;

/// 插件是否真的可用（预载成功）。不可用时写入只更新内存缓存——
/// 既不假装落盘成功，也避免在无插件环境（测试）里反复触发平台通道异常。
bool _pluginOk = false;

/// 启动时调用一次：把持久化值载入同步缓存。多次调用幂等。
Future<void> ensureStorageReady() async {
  if (_loaded) return;
  try {
    final sp = await SharedPreferences.getInstance();
    for (final k in sp.getKeys()) {
      final v = sp.get(k);
      if (v is String) _mem[k] = v;
    }
    _pluginOk = true;
  } catch (e) {
    // 插件不可用（测试/极端环境）：保持进程内存语义。打日志别静默——
    // 曾因 main 未初始化 binding，这里每次冷启动都失败，配置看起来像丢了。
    debugPrint('[storage] 预载失败，本次仅内存生效: $e');
  }
  _loaded = true;
}

String? read(String key) => _mem[key];

void write(String key, String value) {
  _mem[key] = value;
  if (!_pluginOk) return; // 未预载/插件不可用：仅本次会话生效
  // ignore: discarded_futures
  Future<void>.sync(() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(key, value);
    } catch (e) {
      debugPrint('[storage] 写入失败 $key: $e');
    }
  });
}
