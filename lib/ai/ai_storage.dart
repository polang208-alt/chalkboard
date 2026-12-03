/// AI 配置持久化：web 用 localStorage，其他平台进程内存（后续接文件系统）。
library;

export 'ai_storage_stub.dart' if (dart.library.html) 'ai_storage_web.dart';
