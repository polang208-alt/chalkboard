// 非 web 平台的临时实现（进程内存）。web 走 ai_storage_web.dart（localStorage）。

final Map<String, String> _mem = {};

String? read(String key) => _mem[key];

void write(String key, String value) => _mem[key] = value;
