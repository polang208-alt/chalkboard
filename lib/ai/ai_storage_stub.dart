// 非 web 平台（iOS/Android）：shared_preferences 持久化 + 同步内存缓存。
//
// read()/write() 保持同步接口（调用方遍布 UI），真实存储经 ensureStorageReady()
// 在 main() 里预加载进内存缓存；写操作同步更新缓存后异步落盘（失败静默，
// 仅本次会话生效）。测试环境无插件时 getInstance 抛异常被捕获，行为退化为
// 进程内存存储。
import 'package:shared_preferences/shared_preferences.dart';

final Map<String, String> _mem = {};
bool _loaded = false;

/// 启动时调用一次：把持久化值载入同步缓存。多次调用幂等。
Future<void> ensureStorageReady() async {
  if (_loaded) return;
  try {
    final sp = await SharedPreferences.getInstance();
    for (final k in sp.getKeys()) {
      final v = sp.get(k);
      if (v is String) _mem[k] = v;
    }
  } catch (_) {
    // 插件不可用（测试/极端环境）：保持进程内存语义
  }
  _loaded = true;
}

String? read(String key) => _mem[key];

void write(String key, String value) {
  _mem[key] = value;
  // ignore: discarded_futures
  SharedPreferences.getInstance()
      .then((sp) => sp.setString(key, value))
      .catchError((_) => false);
}
