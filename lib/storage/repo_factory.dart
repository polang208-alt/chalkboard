/// 仓库工厂：按平台选择实现。
///
/// - 原生（iOS/Android/桌面）：Documents/ChalkboardProjects 文件仓库；
/// - web：localStorage 单项目仓库。
///
/// 与 ai_storage.dart 同款条件导入模式；调用方只依赖 ProjectRepo 接口。
library;

export 'project_repo.dart' show ProjectRepo, ProjectStoreException;
export 'repo_factory_stub.dart' if (dart.library.html) 'repo_factory_web.dart'
    show openDefaultRepo;
