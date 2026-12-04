import '../ai/ai_storage.dart' as store;

const _studioModeKey = 'session.mode';

/// 工作室模式：板组（模式1）/ 无限画布（模式2）。
/// 壳层据此切换 surface；两种引擎互不知道对方存在。
enum StudioMode { paged, infinite }

/// 上次使用的模式（重启回到；与 trace_mode 同款 KV 模式）。
StudioMode loadStudioMode() {
  final v = store.read(_studioModeKey);
  return v == 'infinite' ? StudioMode.infinite : StudioMode.paged;
}

void saveStudioMode(StudioMode m) => store.write(_studioModeKey, m.name);
