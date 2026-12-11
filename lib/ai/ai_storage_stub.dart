// 非 web 平台（iOS/Android）：shared_preferences 持久化 + 同步内存缓存。
//
// read()/write() 保持同步接口（调用方遍布 UI），真实存储经 ensureStorageReady()
// 在 main() 里预加载进内存缓存；写操作同步更新缓存后异步落盘（失败只记日志，
// 仅本次会话生效）。测试环境无插件时行为退化为进程内存存储。
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:shared_preferences/shared_preferences.dart';

final Map<String, String> _mem = {};

/// 预载尝试过（无论成败）。
bool _attempted = false;

/// 插件真的可用（预载或重试成功）。不可用时写入只更新内存缓存——
/// 既不假装落盘成功，也避免在无插件环境（测试）里反复触发平台通道异常。
bool _pluginOk = false;

/// 插件未注册（MissingPluginException）：永久不可用，不再重试。
bool _pluginMissing = false;

/// 正在做惰性重试（避免每次写入都打一次平台通道）。
bool _retrying = false;

/// 启动时调用一次：把持久化值载入同步缓存。多次调用幂等；
/// 瞬时失败（通道未就绪等）不置位，下次调用可重试。
Future<void> ensureStorageReady() async {
  if (_pluginOk) return;
  _attempted = true;
  try {
    final sp = await SharedPreferences.getInstance();
    for (final k in sp.getKeys()) {
      final v = sp.get(k);
      if (v is String) _mem[k] = v;
    }
    _pluginOk = true;
  } on MissingPluginException catch (e) {
    _pluginMissing = true;
    debugPrint('[storage] 插件未注册，本次仅内存生效: $e');
  } catch (e) {
    // 瞬时失败：保持内存语义，但允许后续写入触发一次惰性重试。
    // 打日志别静默——曾因 main 未初始化 binding，这里每次冷启动都失败，
    // 配置看起来像丢了。
    debugPrint('[storage] 预载失败，稍后重试: $e');
  }
}

String? read(String key) => _mem[key];

void write(String key, String value) {
  _mem[key] = value;
  if (_pluginOk) {
    // ignore: discarded_futures
    _persist(key, value);
    return;
  }
  // 预载因瞬时错误失败过：做一次惰性重试，成功后把内存里的值补写进去。
  // 没尝试过预载（测试环境）或插件未注册时不做，避免无谓的平台通道调用。
  if (_attempted && !_pluginMissing && !_retrying) {
    _retrying = true;
    // ignore: discarded_futures
    _retryThenFlush();
  }
}

Future<void> _persist(String key, String value) async {
  try {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(key, value);
  } catch (e) {
    debugPrint('[storage] 写入失败 $key: $e');
  }
}

Future<void> _retryThenFlush() async {
  try {
    final sp = await SharedPreferences.getInstance();
    _pluginOk = true;
    for (final e in _mem.entries) {
      await sp.setString(e.key, e.value);
    }
    debugPrint('[storage] 重试成功，已补写 ${_mem.length} 项');
  } on MissingPluginException catch (e) {
    _pluginMissing = true;
    debugPrint('[storage] 插件未注册，保持内存语义: $e');
  } catch (e) {
    debugPrint('[storage] 重试预载失败: $e');
  } finally {
    _retrying = false;
  }
}
