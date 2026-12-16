import 'dart:convert';

import 'ai_storage.dart' as kv;

/// 端点实际可接受的输出预算缓存：key = endpoint|model。
///
/// 有些 OpenAI 兼容端点只接受较小的 `max_tokens`（如 16K/8K），
/// 32K 会被 400 拒绝。传输层在预算过大时自动降档；成功后把
/// 「实际能用的上限」记在这里，下次直接从这里开始，不再反复撞 400。
///
/// 注意：这是**端点能力**，不是用户设置。用户设置更小时仍以用户值为准；
/// 这里只负责把「端点允许的最大值」封顶。
class AiBudgetCache {
  static const String kvKey = 'chalkboard.ai.budget.v1';
  static const int maxEntries = 16;
  static Map<String, int>? _mem;

  static String keyOf(String endpoint, String model) =>
      '${endpoint.trim().toLowerCase()}|${model.trim()}';

  static Map<String, int> _load() {
    final cached = _mem;
    if (cached != null) return cached;
    final out = <String, int>{};
    try {
      final raw = kv.read(kvKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final m = jsonDecode(raw);
        if (m is Map) {
          for (final e in m.entries) {
            final v = e.value;
            if (v is num && v > 0) out[e.key.toString()] = v.toInt();
          }
        }
      }
    } catch (_) {
      // 缓存损坏 → 按空处理，只损失学习成果。
    }
    return _mem = out;
  }

  static int? get(String endpoint, String model) =>
      _load()[keyOf(endpoint, model)];

  static void put(String endpoint, String model, int limit) {
    if (limit <= 0) return;
    final map = _load();
    final k = keyOf(endpoint, model);
    if (map[k] == limit) return;
    map.remove(k);
    map[k] = limit; // 插入序 = LRU 序
    while (map.length > maxEntries) {
      map.remove(map.keys.first);
    }
    _flush(map);
  }

  static void remove(String endpoint, String model) {
    final map = _load();
    if (map.remove(keyOf(endpoint, model)) != null) _flush(map);
  }

  static void _flush(Map<String, int> map) {
    try {
      kv.write(
        kvKey,
        jsonEncode(<String, dynamic>{
          for (final e in map.entries) e.key: e.value,
        }),
      );
    } catch (_) {
      // 存储不可用：仅保留内存态。
    }
  }

  /// 测试用：清空内存与持久化缓存。
  static void resetForTest() {
    _mem = null;
    try {
      kv.write(kvKey, '');
    } catch (_) {}
  }

  /// 测试用：只清内存（模拟重启后从 kv 重新加载）。
  static void debugDropMemoryForTest() {
    _mem = null;
  }
}
