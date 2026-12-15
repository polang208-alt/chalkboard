import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;

import '../ai/ai_storage.dart' as kv;
import '../document/board_document.dart';
import '../document/camera.dart';
import '../engine/stroke.dart';
import '../document/board_event.dart';
import '../storage/project_record.dart';
import '../storage/project_repo.dart';

/// 会话层：当前项目 + 文档集 → 自动落盘。
///
/// 职责边界（对 home 保持克制）：
/// - 只管「何时存 / 存什么」——订阅 [BoardDocument] 变化，去抖后整存；
/// - 不管引擎（home 保留引擎所有权），结构变化（加板/切项目）后重调 [watch]；
/// - bootstrap 只做「选哪个项目恢复」，恢复动作（重建引擎）由 home 执行。
///
/// 保存时机三入口：文档变化（去抖 800ms，持续绘制封顶 3s 强制一次）、
/// 生命周期 pause（home 接 AppLifecycleListener 调 [flush]）、dispose 前尽力。
class ProjectSession {
  ProjectSession(this.repo,
      {this.autosaveDelay = const Duration(milliseconds: 800),
      this.maxWait = const Duration(seconds: 3),
      this.retryDelay = const Duration(seconds: 2)});

  final ProjectRepo repo;
  final Duration autosaveDelay;
  final Duration maxWait;

  /// 保存失败后的自动重试间隔（不需要等用户再编辑一次）。
  final Duration retryDelay;

  static const String _lastIdKey = 'session.currentProject';

  String? currentId;
  ProjectMeta? meta;

  /// 保存成功回调（home 用它做缩略图节流刷新）。
  void Function(ProjectRecord rec)? onSaved;

  Timer? _timer;
  DateTime? _firstDirty;
  bool _dirty = false;
  bool _disposed = false;
  /// 编辑代次：每次 [_markDirty] 自增。落盘 await 期间若又有新编辑，
  /// 代次变化 → 不能把 `_dirty` 清掉（否则新编辑永远不会再落盘）。
  int _changeSeq = 0;
  bool _infiniteMode = false;
  Future<bool> _flushChain = Future<bool>.value(true);
  final List<JournalEntry> _pendingJournal = [];
  int _journalSaves = 0;
  bool _needsFullSnapshot = false;

  List<BoardDocument> _boards = const [];
  BoardDocument? _infiniteDoc;
  CanvasCamera? _camera;
  int _page = 0;

  // ---------------- 订阅 ----------------

  /// 订阅当前文档集（启动恢复后 / 加板 / 未来切项目时重调）。
  /// 相机不监听（视图态不触发保存），由 [onPageChanged] 显式报页码。
  void watch({
    required List<BoardDocument> boards,
    BoardDocument? infinite,
    CanvasCamera? camera,
    int page = 0,
    bool infiniteMode = false,
  }) {
    for (final d in _followed()) {
      d.removeListener(_onDocChange);
    }
    final hadPending = _pendingJournal.isNotEmpty;
    _boards = boards;
    _infiniteDoc = infinite;
    _camera = camera;
    _page = page;
    _infiniteMode = infiniteMode;
    // watch 会丢弃上一组文档的待落盘索引（加板/切项目）；下一次必须写
    // 完整快照，否则这些已提交笔迹只存在于内存，journal 里没有。
    _pendingJournal.clear();
    _journalSaves = 0;
    _needsFullSnapshot = true;
    for (final d in _followed()) {
      d.addListener(_onDocChange);
    }
    // 被丢弃的待落盘事件必须重存（下一次写全量快照）；不标脏的话
    // 下一次 _doFlush 会因 `!_dirty && _pendingJournal.isEmpty` 直接跳过。
    if (hadPending) _markDirty();
  }

  List<BoardDocument> _followed() => <BoardDocument>[
        ..._boards,
        if (_infiniteDoc != null) _infiniteDoc!,
      ];

  void _onDocChange() => _markDirty();

  /// 启动恢复时把「用户在会话就绪前画的笔迹」合并进项目后，显式标脏。
  /// 这些笔画没有经过 listener（watch 之前就存在），不标脏会被 flush 跳过。
  void markDirty() => _markDirty();

  /// 视图态变化（翻板）也算编辑——重启要回到上次停的板。
  void onPageChanged(int page) {
    if (_page == page) return;
    _page = page;
    _markDirty();
  }

  /// 模式是文档语义：切换后写入当前项目，下次打开回到同一模式。
  void onModeChanged(bool infiniteMode) {
    if (_infiniteMode == infiniteMode) return;
    _infiniteMode = infiniteMode;
    _markDirty();
  }

  void _markDirty() {
    if (_disposed) return;
    _dirty = true;
    _changeSeq++;
    final now = DateTime.now();
    _firstDirty ??= now;
    _timer?.cancel();
    // 持续书写不断重置去抖，会无限推迟保存——超 maxWait 强制落盘。
    final elapsed = now.difference(_firstDirty!);
    _timer =
        Timer(elapsed >= maxWait ? Duration.zero : autosaveDelay, _fireFlush);
  }

  void _fireFlush() {
    unawaited(flush());
  }

  // ---------------- 启动 ----------------

  /// 选定恢复哪个项目：lastId → 最近项目 → 新建（[newBoardCount] 块空板）。
  /// 返回 null = 仓库彻底不可用（本次会话不持久化，功能照常）。
  Future<ProjectRecord?> bootstrap(
      {String? lastId, int newBoardCount = 5, String newName = '我的黑板'}) async {
    try {
      await repo.purgeExpired();
    } catch (e) {
      debugPrint('[session] 回收站清理跳过: $e');
    }
    ProjectRecord? rec;
    if (lastId != null && lastId.isNotEmpty) {
      try {
        rec = await repo.load(lastId);
      } catch (e) {
        debugPrint('[session] 上次项目不可恢复: $e');
      }
    }
    if (rec == null) {
      final all = await repo.listAll();
      if (all.isNotEmpty) {
        try {
          rec = await repo.load(all.first.id);
        } catch (e) {
          debugPrint('[session] 最近项目不可恢复: $e');
        }
      }
    }
    if (rec == null) {
      rec = await createProject(newName, boardCount: newBoardCount);
      if (rec == null) return null;
    }
    currentId = rec.meta.id;
    meta = rec.meta;
    kv.write(_lastIdKey, currentId!);
    return rec;
  }

  /// 新建项目（boardCount 块空板）并落盘；不切换——调用方拿到记录后
  /// 自行恢复（与 bootstrap 首建共用一条路径）。
  Future<ProjectRecord?> createProject(String name,
      {int boardCount = 5, bool infiniteMode = false}) async {
    try {
      final m = await repo.create(name);
      final rec = (await repo.load(m.id)).copyWith(
          boards: [for (var i = 0; i < boardCount; i++) const BoardData([])],
          infiniteMode: infiniteMode);
      await repo.save(rec);
      return rec;
    } catch (e) {
      debugPrint('[session] 创建项目失败: $e');
      return null;
    }
  }

  /// 把刚创建的项目设为当前项目（不重新读取正文）。
  /// createProject 本身保持“只创建不切换”的契约；UI 创建后显式 adopt。
  void adopt(ProjectRecord rec) {
    currentId = rec.meta.id;
    meta = rec.meta;
    _dirty = false;
    _firstDirty = null;
    _timer?.cancel();
    kv.write(_lastIdKey, currentId!);
  }

  /// 切换项目：flush 当前 → 载入目标。失败（不存在/损坏/当前项目没落盘成功）
  /// 返回 null 且当前项目不变。成功后调用方应把记录恢复到引擎并重调 [watch]。
  Future<ProjectRecord?> switchTo(String id) async {
    // flush 失败或被推迟（板擦手势进行中）→ 不切：切走后 watch() 会清掉
    // 旧项目未落盘的 pending 事件，这些编辑就丢了。
    final saved = await flush();
    if (!saved) {
      debugPrint('[session] 切换取消：当前项目尚未落盘');
      return null;
    }
    try {
      final rec = await repo.load(id);
      currentId = rec.meta.id;
      meta = rec.meta;
      _dirty = false;
      _firstDirty = null;
      kv.write(_lastIdKey, currentId!);
      return rec;
    } catch (e) {
      debugPrint('[session] 切换失败: $e');
      return null;
    }
  }

  // ---------------- 捕获 / 落盘 ----------------

  /// 当前文档集 → 记录。提交笔（不含进行中的 active）全量拷贝。
  ProjectRecord capture() {
    final now = DateTime.now();
    final m = meta ??
        ProjectMeta(
            id: currentId ?? '',
            name: '我的黑板',
            createdAt: now,
            updatedAt: now,
            boardCount: 0,
            strokeCount: 0);
    return ProjectRecord(
      meta: m.copyWith(updatedAt: now, boardCount: _boards.length),
      page: _page,
      boards: [
        for (final d in _boards)
          BoardData(List<Stroke>.of(d.strokes), revision: d.revision),
      ],
      infinite: _infiniteDoc == null
          ? null
          : InfiniteData(
              List<Stroke>.of(_infiniteDoc!.strokes),
              _camera?.pan ?? ui.Offset.zero,
              _camera?.scale ?? 1.0,
              revision: _infiniteDoc!.revision,
            ),
      infiniteMode: _infiniteMode,
    );
  }

  /// 立即落盘（生命周期 pause / 切项目 / dispose 用）。串行化防重入。
  /// 返回 true = 本次数据已写盘（或没有需要写的变化）；false = 失败/被推迟
  /// （`_dirty` 与 `_pendingJournal` 保留，稍后自动重试）。
  Future<bool> flush({bool full = false}) {
    _flushChain = _flushChain.then((_) => _doFlush(full: full));
    return _flushChain;
  }

  List<JournalEntry> _drainAll() {
    final out = <JournalEntry>[];
    for (var i = 0; i < _boards.length; i++) {
      for (final e in _boards[i].drainEvents()) {
        out.add(JournalEntry(i, e));
      }
    }
    if (_infiniteDoc != null) {
      for (final e in _infiniteDoc!.drainEvents()) {
        out.add(JournalEntry(-1, e));
      }
    }
    return out;
  }

  Future<bool> _doFlush({bool full = false}) async {
    _timer?.cancel();
    if (_disposed || currentId == null) return false;
    // 板擦手势进行中：文档正被实时改写，而替换事件要等抬笔才产生。
    // 此时落盘会让「快照 + journal」错位（重启回放多出重复保留段），推迟到手势结束。
    if (_followed().any((d) => d.erasing)) {
      _timer = Timer(const Duration(milliseconds: 200), _fireFlush);
      return false;
    }
    if (!full && !_dirty && _pendingJournal.isEmpty) return true;
    final rec = capture();
    final seqAtWrite = _changeSeq;
    _pendingJournal.addAll(_drainAll());
    final compact = full ||
        _needsFullSnapshot ||
        !repo.supportsJournal ||
        _pendingJournal.isEmpty ||
        _journalSaves >= 8 ||
        _pendingJournal.length > 300;
    try {
      if (compact) {
        await repo.save(rec);
        _pendingJournal.clear();
        _journalSaves = 0;
        _needsFullSnapshot = false;
      } else {
        await repo.appendJournal(
            currentId!, List<JournalEntry>.of(_pendingJournal), rec.meta);
        // 这些事件已经落进 journal：清空待落盘队列，否则下一次落盘会把它们
        // 再追加一遍（journal 出现重复行；StrokesReplaced 回放不幂等会多出笔画）。
        _pendingJournal.clear();
        _journalSaves++;
      }
      meta = rec.meta;
      if (_changeSeq == seqAtWrite) {
        _dirty = false;
        _firstDirty = null;
      } else {
        // 落盘期间又有新编辑（事件还在文档里、去抖定时器已由 _markDirty 挂好）：
        // 保持 dirty，下一轮继续落盘，不能把这次编辑连同标记一起丢掉。
        _dirty = true;
      }
      onSaved?.call(rec);
      return true;
    } catch (e) {
      // 事件已从文档取走：留在 session 里等下次重试，不能丢。
      _dirty = true;
      _firstDirty ??= DateTime.now();
      debugPrint('[session] 自动保存失败(将重试): $e');
      if (!_disposed) {
        _timer?.cancel();
        _timer = Timer(retryDelay, _fireFlush);
      }
      return false;
    }
  }

  /// 摘除全部订阅并停表。不在此 flush——真正退出窗口是生命周期
  /// paused/inactive（home 已接），dispose 时 flush 链未必跑得完。
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    for (final d in _followed()) {
      d.removeListener(_onDocChange);
    }
  }
}
