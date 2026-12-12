// 尖刺入口的条件导出：veneer 依赖 dart:ffi，web 不能编译。
// web 只拿到 spike_entry_stub（没有 veneer），原生走 spike_entry_io。
export 'spike_entry_stub.dart' if (dart.library.io) 'spike_entry_io.dart';
