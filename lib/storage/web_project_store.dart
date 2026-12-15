import 'dart:convert';
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;

import '../ai/ai_storage.dart' as kv;
import '../document/board_event.dart';
import 'journal_codec.dart';
import 'board_codec.dart';
import 'project_record.dart';
import 'project_repo.dart';

/// web 项目仓库：localStorage 里的多项目柜。
///
/// 一个 JSON 信封（projects / trash / thumbs）而不是一堆散键，
/// 这样新建、复制、回收站、缩略图都能在 web 演示里真实工作。
/// 预算按 localStorage 的保守值（2.8M 字符）；超限时先丢缩略图，
/// 再放弃本次写入——不写入截断/空数据。
class WebProjectStore implements ProjectRepo {
  @override
  bool get supportsJournal => true;
  WebProjectStore();

  static const String _key = 'chalkboard.webstore.v2';
  static const String _legacyKey = 'chalkboard.project.v1';
  static const String _migratedKey = 'chalkboard.webstore.migrated';
  static const int _budget = 2800 * 1024;

  // ---------------- 信封读写 ----------------

  Map<String, dynamic> _emptyEnvelope() =>
      <String, dynamic>{
        'projects': <dynamic>[],
        'trash': <dynamic>[],
        'thumbs': <String, dynamic>{},
        'journal': <String, dynamic>{},
      };

  Map<String, dynamic> _readEnvelope() {
    final raw = kv.read(_key);
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final m = jsonDecode(raw);
        if (m is Map<String, dynamic>) {
          m['projects'] = (m['projects'] as List?) ?? <dynamic>[];
          m['trash'] = (m['trash'] as List?) ?? <dynamic>[];
          m['thumbs'] = (m['thumbs'] as Map?)?.cast<String, dynamic>() ??
              <String, dynamic>{};
          m['journal'] = (m['journal'] as Map?)?.cast<String, dynamic>() ??
              <String, dynamic>{};
          return m;
        }
      } catch (e) {
        debugPrint('[webstore] 信封损坏，按空处理 ($e)');
      }
    }
    // 迁移旧版单项目 key：旧项目不能因为升级消失。
    final legacy = kv.read(_legacyKey);
    if (kv.read(_migratedKey) != '1' &&
        legacy != null &&
        legacy.trim().isNotEmpty) {
      try {
        final recJson = jsonDecode(legacy) as Map<String, dynamic>;
        final env = _emptyEnvelope();
        env['projects'] = <dynamic>[recJson];
        env['current'] = recJson['id'];
        _writeEnvelope(env);
        kv.write(_migratedKey, '1');
        return env;
      } catch (e) {
        debugPrint('[webstore] 旧记录迁移失败 ($e)');
      }
    }
    return _emptyEnvelope();
  }

  void _writeEnvelope(Map<String, dynamic> env) {
    var raw = jsonEncode(env);
    if (raw.length > _budget && (env['thumbs'] as Map).isNotEmpty) {
      // 先牺牲缩略图：正文优先。
      env['thumbs'] = <String, dynamic>{};
      raw = jsonEncode(env);
    }
    if (raw.length > _budget) {
      debugPrint('[webstore] 超出 localStorage 预算(${raw.length})，本次放弃保存');
      // 必须抛出：静默返回会让会话以为已落盘而清掉 dirty/pendingJournal，
      // 刷新后这次及后续保存全部丢失且无提示。
      throw ProjectStoreException(
          '浏览器本地存储空间不足（超出预算 ${raw.length}/$_budget），本次保存未完成');
    }
    try {
      kv.write(_key, raw);
    } catch (e) {
      debugPrint('[webstore] localStorage 写入失败: $e');
      throw ProjectStoreException('浏览器本地存储写入失败：$e');
    }
  }

  static Map<String, dynamic>? _recordJson(dynamic value) {
    if (value is! Map) return null;
    try {
      return value.cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  List<Map<String, dynamic>> _projectMaps(Map<String, dynamic> env) {
    return [
      for (final v in env['projects'] as List)
        if (_recordJson(v) != null) _recordJson(v)!,
    ];
  }

  // ---------------- 查询 ----------------

  @override
  Future<List<ProjectMeta>> listAll() async {
    final env = _readEnvelope();
    final out = <ProjectMeta>[];
    for (final j in _projectMaps(env)) {
      try {
        out.add(BoardCodec.recordFromJson(j).meta);
      } catch (e) {
        debugPrint('[webstore] 跳过损坏项目: $e');
      }
    }
    out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  @override
  Future<List<TrashedProject>> listTrashed() async {
    final env = _readEnvelope();
    final out = <TrashedProject>[];
    for (final v in env['trash'] as List) {
      try {
        final m = v as Map;
        final recJson = _recordJson(m['record']);
        if (recJson == null) continue;
        final rec = BoardCodec.recordFromJson(recJson);
        final at = (m['at'] as num?)?.toInt() ?? 0;
        out.add(TrashedProject(
            rec.meta, DateTime.fromMillisecondsSinceEpoch(at)));
      } catch (e) {
        debugPrint('[webstore] 跳过损坏回收项: $e');
      }
    }
    out.sort((a, b) => b.trashedAt.compareTo(a.trashedAt));
    return out;
  }

  // ---------------- CRUD ----------------

  @override
  Future<ProjectMeta> create(String name) async {
    final now = DateTime.now();
    final id = 'w${now.microsecondsSinceEpoch}';
    final rec = ProjectRecord(
      meta: ProjectMeta(
          id: id,
          name: name,
          createdAt: now,
          updatedAt: now,
          boardCount: 1,
          strokeCount: 0),
      boards: const [BoardData([])],
      infinite: const InfiniteData([], ui.Offset.zero, 1.0),
      infiniteMode: false,
    );
    final env = _readEnvelope();
    (env['projects'] as List).add(jsonDecode(encodeRecordJson(rec)));
    env['current'] = id;
    _writeEnvelope(env);
    return rec.meta;
  }

  @override
  Future<void> save(ProjectRecord rec) async {
    final env = _readEnvelope();
    final j = jsonDecode(encodeRecordJson(rec)) as Map<String, dynamic>;
    final projects = env['projects'] as List;
    var replaced = false;
    for (var i = 0; i < projects.length; i++) {
      final m = _recordJson(projects[i]);
      if (m != null && m['id'] == rec.meta.id) {
        projects[i] = j;
        replaced = true;
        break;
      }
    }
    if (!replaced) projects.add(j);
    (env['journal'] as Map).remove(rec.meta.id);
    env['current'] = rec.meta.id;
    _writeEnvelope(env);
  }

  @override
  Future<void> appendJournal(
      String id, List<JournalEntry> entries, ProjectMeta meta) async {
    if (entries.isEmpty) return;
    final env = _readEnvelope();
    final journal = env['journal'] as Map<String, dynamic>;
    final list = (journal[id] as List?) ?? <dynamic>[];
    list.addAll([for (final e in entries) JournalCodec.encode(e)]);
    journal[id] = list;
    // 索引计数/更新时间：web 直接把 meta 写回项目 JSON（体量小）。
    final projects = env['projects'] as List;
    for (var i = 0; i < projects.length; i++) {
      final m = _recordJson(projects[i]);
      if (m != null && m['id'] == id) {
        final rec = BoardCodec.recordFromJson(m).copyWith(
            name: meta.name, updatedAt: meta.updatedAt);
        projects[i] = jsonDecode(encodeRecordJson(rec));
        break;
      }
    }
    _writeEnvelope(env);
  }

  @override
  Future<List<JournalEntry>> readJournal(String id) async {
    final env = _readEnvelope();
    final list = (env['journal'] as Map)[id] as List? ?? const [];
    final out = <JournalEntry>[];
    for (final j in list) {
      try {
        out.add(JournalCodec.decode((j as Map).cast<String, dynamic>()));
      } catch (e) {
        debugPrint('[webstore] 跳过损坏 journal: $e');
      }
    }
    return out;
  }

  @override
  Future<void> clearJournal(String id) async {
    final env = _readEnvelope();
    (env['journal'] as Map).remove(id);
    _writeEnvelope(env);
  }

  @override
  Future<ProjectRecord> load(String id) async {
    final env = _readEnvelope();
    for (final j in _projectMaps(env)) {
      if (j['id'] == id) {
        final rec = BoardCodec.recordFromJson(j);
        return applyJournal(rec, await readJournal(id));
      }
    }
    throw const ProjectStoreException('web 项目不存在');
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
    final env = _readEnvelope();
    final projects = env['projects'] as List;
    Map<String, dynamic>? target;
    for (var i = 0; i < projects.length; i++) {
      final m = _recordJson(projects[i]);
      if (m != null && m['id'] == id) {
        target = m;
        projects.removeAt(i);
        break;
      }
    }
    if (target == null) throw const ProjectStoreException('web 项目不存在');
    (env['trash'] as List).add(<String, dynamic>{
      'record': target,
      'at': DateTime.now().millisecondsSinceEpoch,
    });
    if (env['current'] == id) env['current'] = null;
    (env['thumbs'] as Map).remove(id);
    _writeEnvelope(env);
  }

  @override
  Future<void> restore(String id) async {
    final env = _readEnvelope();
    final trash = env['trash'] as List;
    for (var i = 0; i < trash.length; i++) {
      final m = trash[i] as Map;
      final recJson = _recordJson(m['record']);
      if (recJson != null && recJson['id'] == id) {
        trash.removeAt(i);
        (env['projects'] as List).add(recJson);
        _writeEnvelope(env);
        return;
      }
    }
    throw const ProjectStoreException('回收站里没有这个项目');
  }

  @override
  Future<void> destroy(String id) async {
    final env = _readEnvelope();
    final trash = env['trash'] as List;
    for (var i = 0; i < trash.length; i++) {
      final m = trash[i] as Map;
      final recJson = _recordJson(m['record']);
      if (recJson != null && recJson['id'] == id) {
        trash.removeAt(i);
        (env['thumbs'] as Map).remove(id);
        _writeEnvelope(env);
        return;
      }
    }
  }

  @override
  Future<void> purgeExpired(
      {Duration retention = const Duration(days: 30), DateTime? now}) async {
    final env = _readEnvelope();
    final cutoff =
        (now ?? DateTime.now()).subtract(retention).millisecondsSinceEpoch;
    final trash = env['trash'] as List;
    final before = trash.length;
    trash.removeWhere((dynamic v) {
      final at = ((v as Map)['at'] as num?)?.toInt() ?? 0;
      return at > 0 && at < cutoff;
    });
    if (trash.length != before) _writeEnvelope(env);
  }

  // ---------------- 缩略图 ----------------

  @override
  Future<void> writeThumb(String id, List<int> pngBytes) async {
    final env = _readEnvelope();
    (env['thumbs'] as Map)[id] = base64Encode(pngBytes);
    _writeEnvelope(env);
  }

  @override
  Future<Uint8List?> readThumb(String id) async {
    final env = _readEnvelope();
    final b64 = (env['thumbs'] as Map)[id];
    if (b64 is! String || b64.isEmpty) return null;
    try {
      return base64Decode(b64);
    } catch (_) {
      return null;
    }
  }
}
