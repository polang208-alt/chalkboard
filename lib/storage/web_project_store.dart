import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute, debugPrint;

import '../ai/ai_storage.dart' as kv;
import 'board_codec.dart' show decodeRecordJson, encodeRecordJson;
import 'project_record.dart';
import 'project_repo.dart';

/// web 单项目仓库（M2 权宜方案）：localStorage 存当前一个项目。
///
/// 限制（见 PHASE2_PLAN §2.3）：
/// - 永远只有一个项目（id 固定 'web0'），项目列表/回收站在 web 降级为 no-op；
/// - localStorage 预算 ~2MB（保守值，超限静默放弃本次保存，下次再试）；
/// - 无原子写（单键值覆盖写，崩溃窗口丢最近一次保存）。
/// IndexedDB 完整多项目支持留待后续版本。
class WebProjectStore implements ProjectRepo {
  WebProjectStore();

  static const String _id = 'web0';
  static const String _key = 'chalkboard.project.v1';
  static const int _budget = 2 * 1024 * 1024; // 字符数上限

  String? _readRaw() => kv.read(_key);

  Future<ProjectRecord?> _load0() async {
    final s = _readRaw();
    if (s == null || s.isEmpty) return null;
    try {
      return await compute(decodeRecordJson, s);
    } catch (e) {
      debugPrint('[webstore] 记录损坏，按空处理 ($e)');
      return null;
    }
  }

  @override
  Future<List<ProjectMeta>> listAll() async {
    final rec = await _load0();
    if (rec == null) return const [];
    // 只上报告诓在预算内的项目（超限的记录仍留在 storage 里等瘦身）
    return [rec.meta];
  }

  @override
  Future<List<TrashedProject>> listTrashed() async => const [];

  @override
  Future<ProjectMeta> create(String name) async {
    final now = DateTime.now();
    final rec = ProjectRecord(
      meta: ProjectMeta(
          id: _id, name: name, createdAt: now, updatedAt: now,
          boardCount: 1, strokeCount: 0),
      boards: [const BoardData([])],
      infinite: const InfiniteData([], ui.Offset.zero, 1.0),
    );
    await save(rec);
    return rec.meta;
  }

  @override
  Future<void> save(ProjectRecord rec) async {
    final s = await compute(encodeRecordJson, rec);
    if (s.length > _budget) {
      // 超预算：保留旧值（不写入空/截断数据），本次放弃。
      debugPrint('[webstore] 超 localStorage 预算(${s.length}), 本次放弃保存');
      return;
    }
    kv.write(_key, s);
  }

  @override
  Future<ProjectRecord> load(String id) async {
    if (id != _id) {
      throw ProjectStoreException('web 仅支持单项目: $id');
    }
    final rec = await _load0();
    if (rec == null) {
      throw const ProjectStoreException('web 项目不存在');
    }
    return rec;
  }

  @override
  Future<ProjectMeta> rename(String id, String name) async {
    final rec = await load(id);
    final renamed = rec.copyWith(name: name);
    await save(renamed);
    return renamed.meta;
  }

  @override
  Future<void> trash(String id) async {
    debugPrint('[webstore] web 单项目模式不支持回收站');
  }

  @override
  Future<void> restore(String id) async {
    debugPrint('[webstore] web 单项目模式不支持回收站');
  }

  @override
  Future<void> destroy(String id) async {
    kv.write(_key, '');
  }

  @override
  Future<void> purgeExpired({Duration? retention, DateTime? now}) async {}

  @override
  Future<void> writeThumb(String id, List<int> pngBytes) async {}

  @override
  Future<Uint8List?> readThumb(String id) async => null;
}
