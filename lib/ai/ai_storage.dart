/// AI 配置持久化：web 用 localStorage，其他平台 shared_preferences（预载入同步缓存）。
library;

export 'ai_storage_stub.dart' if (dart.library.html) 'ai_storage_web.dart'
    show read, write, ensureStorageReady;
