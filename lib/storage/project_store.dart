import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute, debugPrint;

import '../document/board_event.dart';
import 'board_codec.dart' show BoardCodec, decodeRecordJson, encodeRecordJson;
import 'journal_codec.dart';
import 'project_record.dart';
import 'project_repo.dart';

export 'project_repo.dart' show ProjectRepo, ProjectStoreException;

/// 文件式项目仓库（原生端：iOS / Android / 桌面）。
///
/// 布局（root = Documents/ChalkboardProjects）：
/// ```
/// root/
/// ├── index.json              # 活跃项目元信息（轻量，列表页直读）
/// ├── {id}/project.json       # 完整正文（compute 编解码，重）
/// ├── {id}/thumb.png          # 列表缩略图（生成节流由会话层负责）
/// └── .trash/                 # 回收站：同构 index.json + {id}/
/// ```
/// 可靠性：正文与缩略图原子写（.tmp + rename）；启动 [open] 时对账
/// （孤儿目录收回索引 / 幽灵索引摘除 / 残留 .tmp 清理）。
/// 并发模型：应用单 isolate 串行调用（自动保存去抖后落盘），无锁。
///
/// web 平台不 import 本文件（repo_factory 条件导入切 WebProjectStore）。
class ProjectStore implements ProjectRepo {
  @override
  bool get supportsJournal => true;
  final Directory root;
  ProjectStore._(this.root);

  static const String _indexName = 'index.json';
  static const String _trashDirName = '.trash';
  static const String _projectName = 'project.json';
  static const String _journalName = 'journal.jsonl';
  static const String _thumbName = 'thumb.png';

  /// 打开（或初始化）仓库并完成一次对账。
  static Future<ProjectStore> open(Directory root) async {
    await root.create(recursive: true);
    await Directory('${root.path}/$_trashDirName').create(recursive: true);
    final s = ProjectStore._(root);
    await s.reconcile();
    return s;
  }

  // ---------------- 查询 ----------------

  /// 活跃项目列表（updatedAt 倒序）。只读 index.json，不触正文。
  @override
  Future<List<ProjectMeta>> listAll() async {
    final idx = List<ProjectMeta>.of(await _readIndex());
    idx.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return idx;
  }

  /// 回收站列表（入站时间倒序）。
  @override
  Future<List<TrashedProject>> listTrashed() async {
    final idx = List<TrashedProject>.of(await _readTrashIndex());
    idx.sort((a, b) => b.trashedAt.compareTo(a.trashedAt));
    return idx;
  }

  bool exists(String id) => Directory(_dirOf(id)).existsSync();

  File thumbOf(String id) => File('${_dirOf(id)}/$_thumbName');

  // ---------------- CRUD ----------------

  /// 新建空项目（1 块空板 + 空无限画布）并落盘。
  @override
  Future<ProjectMeta> create(String name) async {
    final id = _genId();
    final now = DateTime.now();
    final rec = ProjectRecord(
      meta: ProjectMeta(
          id: id, name: name, createdAt: now, updatedAt: now,
          boardCount: 1, strokeCount: 0),
      boards: [const BoardData([])],
      infinite: const InfiniteData([], ui.Offset.zero, 1.0),
    );
    await _saveRecord(rec);
    return rec.meta;
  }

  /// 保存正文（原子写）并同步索引条目。
  @override
  Future<void> save(ProjectRecord rec) => _saveRecord(rec);

  /// 读取完整项目。缺失 / 损坏抛 [ProjectStoreException]。
  @override
  Future<ProjectRecord> load(String id) async {
    final f = File('${_dirOf(id)}/$_projectName');
    if (!f.existsSync()) {
      throw ProjectStoreException('项目不存在: $id');
    }
    try {
      final s = await f.readAsString();
      final rec = await compute(decodeRecordJson, s);
      if (rec.meta.id != id) {
        throw ProjectStoreException('项目 id 不匹配: 目录 $id / 正文 ${rec.meta.id}');
      }
      final journal = await readJournal(id);
      return applyJournal(rec, journal);
    } on ProjectStoreException {
      rethrow;
    } catch (e) {
      throw ProjectStoreException('项目损坏: $id ($e)');
    }
  }

  /// 重命名（同步正文与索引；updatedAt 不变——纯改名不算编辑）。
  @override
  Future<ProjectMeta> rename(String id, String name) async {
    final rec = await load(id);
    final renamed = rec.copyWith(name: name);
    await _saveRecord(renamed);
    return renamed.meta;
  }

  /// 写缩略图（原子写；重渲染节流由会话层负责）。
  @override
  Future<void> writeThumb(String id, List<int> pngBytes) async {
    if (!exists(id)) return;
    await _atomicWrite(File('${_dirOf(id)}/$_thumbName'), pngBytes);
  }

  @override
  Future<Uint8List?> readThumb(String id) async {
    final f = File('${_dirOf(id)}/$_thumbName');
    if (!f.existsSync()) return null;
    try {
      return await f.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  // ---------------- 回收站 ----------------

  /// 移入回收站（目录原子改名 + 双索引更新）。30 天后可被 [purgeExpired] 清理。
  @override
  Future<void> trash(String id) async {
    final dir = Directory(_dirOf(id));
    if (!dir.existsSync()) {
      throw ProjectStoreException('项目不存在: $id');
    }
    final meta = await _metaOfActive(id) ??
        (throw ProjectStoreException('索引缺少该项目: $id'));
    // 先写站内索引再搬目录：中途崩溃 → 目录在旧位、站索引有条目但目录
    // 不在站内 → reconcile 会摘除；反向顺序可能短暂双列。选择前者。
    await _writeTrashIndex([
      ...await _readTrashIndex(),
      TrashedProject(meta, DateTime.now()),
    ]);
    final dest = Directory('${root.path}/$_trashDirName/$id');
    if (dest.existsSync()) dest.deleteSync(recursive: true);
    await dir.rename(dest.path);
    await _writeIndex([
      for (final m in await _readIndex())
        if (m.id != id) m,
    ]);
  }

  /// 从回收站恢复（原地搬回 + 重建活跃索引条目）。
  @override
  Future<void> restore(String id) async {
    final trashed = await _readTrashIndex();
    final hit = trashed.where((t) => t.meta.id == id).toList();
    if (hit.isEmpty) {
      throw ProjectStoreException('回收站没有该项目: $id');
    }
    final src = Directory('${root.path}/$_trashDirName/$id');
    if (!src.existsSync()) {
      throw ProjectStoreException('回收站目录丢失: $id');
    }
    final dest = Directory(_dirOf(id));
    if (dest.existsSync()) dest.deleteSync(recursive: true);
    await src.rename(dest.path);
    await _writeIndex([
      ...await _readIndex(),
      hit.first.meta,
    ]);
    await _writeTrashIndex([
      for (final t in trashed)
        if (t.meta.id != id) t,
    ]);
  }

  /// 彻底删除（仅允许对回收站内的项目执行——先 trash 再 destroy）。
  @override
  Future<void> destroy(String id) async {
    final trashed = await _readTrashIndex();
    if (!trashed.any((t) => t.meta.id == id)) {
      throw ProjectStoreException('只能彻底删除回收站内的项目: $id');
    }
    final dir = Directory('${root.path}/$_trashDirName/$id');
    if (dir.existsSync()) await dir.delete(recursive: true);
    await _writeTrashIndex([
      for (final t in trashed)
        if (t.meta.id != id) t,
    ]);
  }

  /// 清理超期回收站（默认 30 天）。now 可注入供测试。
  @override
  Future<void> purgeExpired({
    Duration retention = const Duration(days: 30),
    DateTime? now,
  }) async {
    final at = now ?? DateTime.now();
    final trashed = await _readTrashIndex();
    final expired = [
      for (final t in trashed)
        if (at.difference(t.trashedAt) > retention) t.meta.id,
    ];
    if (expired.isEmpty) return;
    debugPrint('[store] 回收站超期清理: ${expired.length} 个');
    for (final id in expired) {
      await destroy(id);
    }
  }

  // ---------------- 对账（启动自愈） ----------------

  /// 索引与磁盘互相对账：
  /// - 正文目录在、索引无 → 收回（崩溃于"写正文后、写索引前"）；
  /// - 索引在、目录无 → 摘除（外力删除）；
  /// - 残留 .tmp → 清理（崩溃于写一半）。
  /// 回收站同理。
  Future<void> reconcile() async {
    await _cleanTmp(root);
    final indexed = await _readIndex();
    final known = {for (final m in indexed) m.id};
    final orphans = <ProjectMeta>[];
    final alive = <ProjectMeta>[];
    for (final e in root.listSync()) {
      if (e is! Directory) continue;
      final name = _baseName(e.path);
      if (name == _trashDirName || name.startsWith('.')) continue;
      if (known.contains(name)) {
        final m = indexed.firstWhere((x) => x.id == name);
        alive.add(m);
      } else if (File('${e.path}/$_projectName').existsSync()) {
        try {
          orphans.add(await _metaOfOrphan(name));
        } catch (err) {
          // 损坏的孤儿目录（project.json 截断/非法 JSON 等）：跳过并保留现场。
          // 不能让它把 reconcile 整个抛掉——否则 open() 失败，所有项目都打不开。
          debugPrint('[store] 跳过损坏的孤儿项目 $name: $err');
        }
      }
    }
    if (orphans.isNotEmpty) {
      debugPrint('[store] 对账收回孤儿项目: ${orphans.length} 个');
    }
    // 索引里的幽灵条目（目录已不在）被 alive 过滤掉
    final merged = [...alive, ...orphans];
    if (merged.length != indexed.length || orphans.isNotEmpty) {
      await _writeIndex(merged);
    }

    // 回收站对账
    final tdir = Directory('${root.path}/$_trashDirName');
    await _cleanTmp(tdir);
    final tidx = await _readTrashIndex();
    final tAlive = [
      for (final t in tidx)
        if (Directory('${tdir.path}/${t.meta.id}').existsSync()) t,
    ];
    if (tAlive.length != tidx.length) {
      await _writeTrashIndex(tAlive);
    }
  }

  // ---------------- 内部 ----------------

  /// 清理残留 .tmp（崩溃于写一半的自愈）。
  Future<void> _cleanTmp(Directory dir) async {
    if (!dir.existsSync()) return;
    for (final e in dir.listSync()) {
      if (e is File && e.path.endsWith('.tmp')) {
        try {
          e.deleteSync();
        } catch (_) {}
      }
    }
  }

  String _dirOf(String id) => '${root.path}/$id';

  static String _baseName(String p) =>
      p.split(Platform.pathSeparator).where((s) => s.isNotEmpty).last;

  /// 文件名安全 id：p{时间36进制}_{4位随机hex}。碰撞时重摇（上限 8 次）。
  String _genId() {
    final r = math.Random();
    for (var i = 0; i < 8; i++) {
      final ts = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
      final id =
          'p${ts}_${r.nextInt(1 << 16).toRadixString(16).padLeft(4, '0')}';
      if (!exists(id)) return id;
    }
    throw const ProjectStoreException('id 生成碰撞');
  }

  Future<void> _saveRecord(ProjectRecord rec) async {
    final dir = Directory(_dirOf(rec.meta.id));
    await dir.create(recursive: true);
    final json = await compute(encodeRecordJson, rec);
    await _atomicWrite(File('${dir.path}/$_projectName'),
        utf8.encode(json));
    await clearJournal(rec.meta.id);
    // 索引计数从正文派生（单一真源）：调用方构造的 meta 可能携带
    // 陈旧计数字段，不信任它（recordFromJson 解码时同样派生）。
    final meta = rec.meta.copyWith(
        boardCount: rec.boards.length, strokeCount: rec.totalStrokes);
    // 正文先落盘、索引后落盘：中途崩溃 → orphan → reconcile 收回。
    final idx = await _readIndex();
    final replaced = <ProjectMeta>[
      for (final m in idx)
        m.id == rec.meta.id ? meta : m,
      if (!idx.any((m) => m.id == rec.meta.id)) meta,
    ];
    await _atomicWrite(
        File('${root.path}/$_indexName'), utf8.encode(jsonEncode(_indexToJson(replaced))));
  }

  File _journalOf(String id) =>
      File('${_dirOf(id)}/$_journalName');

  @override
  Future<void> appendJournal(
      String id, List<JournalEntry> entries, ProjectMeta meta) async {
    if (entries.isEmpty) return;
    final dir = Directory(_dirOf(id));
    await dir.create(recursive: true);
    final buf = StringBuffer();
    for (final e in entries) {
      buf.writeln(jsonEncode(JournalCodec.encode(e)));
    }
    await _journalOf(id).writeAsString(buf.toString(),
        mode: FileMode.append, flush: true);
    // 正文已落盘。索引只是列表展示用的派生缓存：这里若失败不能让整个
    // appendJournal 抛错——否则会话层会重试整批事件，journal 出现重复行。
    try {
      final idx = await _readIndex();
      final replaced = <ProjectMeta>[
        for (final m in idx)
          if (m.id == meta.id) meta else m,
        if (!idx.any((m) => m.id == meta.id)) meta,
      ];
      await _writeIndex(replaced);
    } catch (e) {
      debugPrint('[store] journal 索引更新失败（正文已落盘，下次保存会补）: $e');
    }
  }

  @override
  Future<List<JournalEntry>> readJournal(String id) async {
    final f = _journalOf(id);
    if (!f.existsSync()) return const [];
    final out = <JournalEntry>[];
    for (final line in await f.readAsLines()) {
      if (line.trim().isEmpty) continue;
      try {
        out.add(JournalCodec.decode(
            (jsonDecode(line) as Map).cast<String, dynamic>()));
      } catch (e) {
        debugPrint('[store] 跳过损坏 journal 行: $e');
      }
    }
    return out;
  }

  @override
  Future<void> clearJournal(String id) async {
    final f = _journalOf(id);
    if (f.existsSync()) {
      try {
        await f.delete();
      } catch (e) {
        debugPrint('[store] 清理 journal 失败: $e');
      }
    }
  }

  Future<ProjectMeta?> _metaOfActive(String id) async {
    final idx = await _readIndex();
    for (final m in idx) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// 孤儿目录元信息：读正文（重，但只发生在崩溃自愈路径）。
  Future<ProjectMeta> _metaOfOrphan(String id) async {
    final rec = await load(id);
    return rec.meta;
  }

  /// 原子写：先 .tmp 落盘（flush），再 rename 顶替。崩溃时旧文件完好。
  Future<void> _atomicWrite(File f, List<int> bytes) async {
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(f.path);
  }

  Future<List<ProjectMeta>> _readIndex() async {
    final f = File('${root.path}/$_indexName');
    if (!f.existsSync()) return const [];
    try {
      return _indexFromJson(jsonDecode(await f.readAsString()));
    } catch (e) {
      debugPrint('[store] index.json 损坏，按空重建 ($e)');
      return const [];
    }
  }

  Future<void> _writeIndex(List<ProjectMeta> list) async {
    await _atomicWrite(File('${root.path}/$_indexName'),
        utf8.encode(jsonEncode(_indexToJson(list))));
  }

  Future<List<TrashedProject>> _readTrashIndex() async {
    final f = File('${root.path}/$_trashDirName/$_indexName');
    if (!f.existsSync()) return const [];
    try {
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      return [
        for (final e in (j['projects'] as List? ?? const []))
          TrashedProject(
            _metaFromJson(e as Map<String, dynamic>),
            DateTime.fromMillisecondsSinceEpoch(
                (e['trashedAt'] as num?)?.toInt() ?? 0),
          ),
      ];
    } catch (e) {
      debugPrint('[store] 回收站索引损坏，按空重建 ($e)');
      return const [];
    }
  }

  Future<void> _writeTrashIndex(List<TrashedProject> list) async {
    final f = File('${root.path}/$_trashDirName/$_indexName');
    await _atomicWrite(f, utf8.encode(jsonEncode({
          'projects': [
            for (final t in list)
              {
                ..._metaToJson(t.meta),
                'trashedAt': t.trashedAt.millisecondsSinceEpoch,
              }
          ]
        })));
  }

  static Map<String, dynamic> _indexToJson(List<ProjectMeta> list) => {
        'fmt': BoardCodec.fmt,
        'projects': [for (final m in list) _metaToJson(m)],
      };

  static List<ProjectMeta> _indexFromJson(Map<String, dynamic> j) => [
        for (final e in (j['projects'] as List? ?? const []))
          _metaFromJson(e as Map<String, dynamic>),
      ];

  static Map<String, dynamic> _metaToJson(ProjectMeta m) => {
        'id': m.id,
        'name': m.name,
        'createdAt': m.createdAt.millisecondsSinceEpoch,
        'updatedAt': m.updatedAt.millisecondsSinceEpoch,
        'boardCount': m.boardCount,
        'strokeCount': m.strokeCount,
      };

  static ProjectMeta _metaFromJson(Map<String, dynamic> j) => ProjectMeta(
        id: j['id'] as String,
        name: j['name'] as String? ?? '未命名',
        createdAt: DateTime.fromMillisecondsSinceEpoch(
            (j['createdAt'] as num?)?.toInt() ?? 0),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
            (j['updatedAt'] as num?)?.toInt() ?? 0),
        boardCount: (j['boardCount'] as num?)?.toInt() ?? 0,
        strokeCount: (j['strokeCount'] as num?)?.toInt() ?? 0,
      );
}
