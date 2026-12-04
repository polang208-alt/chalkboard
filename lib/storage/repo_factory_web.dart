import 'project_repo.dart';
import 'web_project_store.dart';

/// web：localStorage 单项目仓库（见 WebProjectStore 注释的限制）。
Future<ProjectRepo> openDefaultRepo() async => WebProjectStore();
