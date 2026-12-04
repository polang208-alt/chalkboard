import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'project_store.dart';

/// 原生：应用 Documents 目录下的 ChalkboardProjects 文件仓库。
/// 路径不受 App 沙盒重装影响（Documents 随 iCloud 备份，可选）。
Future<ProjectRepo> openDefaultRepo() async {
  final docs = await getApplicationDocumentsDirectory();
  return ProjectStore.open(Directory('${docs.path}/ChalkboardProjects'));
}
