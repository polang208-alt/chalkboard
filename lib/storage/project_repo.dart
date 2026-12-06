import 'dart:typed_data' show Uint8List;

import '../document/board_event.dart';
import 'project_record.dart';

/// 存储层异常：项目缺失 / 损坏 / 非法状态。上层据此出提示，不裸抛 IO。
///
/// 定义在接口文件（而非文件仓库）：web 实现同样要抛它，而 web 编译不能
/// import dart:io。
class ProjectStoreException implements Exception {
  final String message;
  const ProjectStoreException(this.message);
  @override
  String toString() => 'ProjectStoreException: $message';
}

/// 项目仓库接口：原生文件实现（ProjectStore，Documents 下目录树）与
/// web localStorage 单项目实现的共同契约。
///
/// 会话层（ProjectSession）与未来的项目列表 UI 只依赖本接口。
abstract interface class ProjectRepo {
  /// 是否支持增量 journal；false 时会话层退回整份快照。
  bool get supportsJournal;

  /// 活跃项目（按 updatedAt 倒序）。
  Future<List<ProjectMeta>> listAll();

  /// 回收站列表（入站时间倒序）。
  Future<List<TrashedProject>> listTrashed();

  /// 新建空项目（1 块空板）。
  Future<ProjectMeta> create(String name);

  /// 保存完整快照并同步索引（会清理该项目的 journal）。
  Future<void> save(ProjectRecord rec);

  /// 追加增量事件（不重写正文），并同步索引计数。
  Future<void> appendJournal(
      String id, List<JournalEntry> entries, ProjectMeta meta);

  /// 读取待回放事件（无则空）。
  Future<List<JournalEntry>> readJournal(String id);

  /// 清理 journal（完整快照落盘后调用）。
  Future<void> clearJournal(String id);

  /// 读取完整项目；缺失/损坏抛 [ProjectStoreException]。
  Future<ProjectRecord> load(String id);

  /// 重命名（updatedAt 不变）。
  Future<ProjectMeta> rename(String id, String name);

  /// 移入回收站（30 天）。
  Future<void> trash(String id);

  /// 从回收站恢复。
  Future<void> restore(String id);

  /// 彻底删除（仅限回收站内）。
  Future<void> destroy(String id);

  /// 清理超期回收站。now 可注入（测试）。
  Future<void> purgeExpired({Duration retention, DateTime? now});

  /// 写列表缩略图（web 为 no-op）。
  Future<void> writeThumb(String id, List<int> pngBytes);

  /// 读缩略图字节（不存在返回 null；列表页 Image.memory 直渲）。
  Future<Uint8List?> readThumb(String id);
}
