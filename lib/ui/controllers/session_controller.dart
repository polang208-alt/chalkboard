import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../engine/stroke.dart';
import '../../session/project_session.dart';
import '../../storage/project_record.dart';
import '../../storage/repo_factory.dart';
import '../studio_mode.dart';

/// 启动恢复前用户已经落下的笔迹（按板快照；合并而不是覆盖）。
class StartupInk {
  final List<List<Stroke>> boards;
  final List<int> boardRevisions;
  final List<Stroke> infinite;
  final int infiniteRevision;
  final int page;
  final StudioMode mode;

  /// 启动窗口内用户是否改过现场状态（切模式 / 翻板），即便还没落笔。
  /// 只看笔画会把「只切了模式或翻了板」的现场动作当没发生，恢复时被磁盘记录盖掉。
  final bool stateChanged;

  const StartupInk({
    required this.boards,
    required this.boardRevisions,
    required this.infinite,
    required this.infiniteRevision,
    required this.page,
    required this.mode,
    this.stateChanged = false,
  });

  bool get hasInk => infinite.isNotEmpty || boards.any((b) => b.isNotEmpty);

  /// 有现场状态需要在恢复时保留（落过笔，或切过模式/翻过板）。
  bool get hasLiveState => hasInk || stateChanged;
}

/// 项目会话生命周期：打开仓库 → bootstrap → 恢复合并 → 重试。
/// 不持有引擎；恢复动作由 Home 注入的回调执行。
class SessionController {
  SessionController({this.retryDelay = const Duration(seconds: 2)});

  /// 启动失败后的重试间隔（可注入便于测试）。
  final Duration retryDelay;

  ProjectSession? session;
  bool _initializing = false;
  bool _disposed = false;
  int _attempts = 0;
  Timer? _retryTimer;

  Future<void> start({
    required Future<ProjectRepo> Function() openRepo,
    required void Function(ProjectRecord rec) onSaved,
    required StartupInk Function() snapshotInk,
    required void Function(ProjectRecord rec, StartupInk ink) onRestore,
    required void Function(String message) onError,
  }) async {
    if (_disposed || session != null || _initializing) return;
    _initializing = true;
    try {
      final ProjectRepo repo;
      try {
        repo = await openRepo();
      } catch (e) {
        debugPrint('[session] 仓库打开失败: $e');
        _retry(openRepo, onSaved, snapshotInk, onRestore, onError);
        return;
      }
      if (_disposed) return;
      final s = ProjectSession(repo);
      s.onSaved = onSaved;
      final rec = await s.bootstrap(newBoardCount: 5);
      if (_disposed) {
        s.dispose();
        return;
      }
      if (rec == null) {
        debugPrint('[session] 启动恢复失败，稍后重试');
        _retry(openRepo, onSaved, snapshotInk, onRestore, onError);
        return;
      }
      session = s;
      final ink = snapshotInk();
      onRestore(rec, ink);
      if (ink.hasInk) {
        s.markDirty();
        unawaited(s.flush());
      }
    } catch (e) {
      debugPrint('[session] 启动异常: $e');
      if (!_disposed) _retry(openRepo, onSaved, snapshotInk, onRestore, onError);
    } finally {
      _initializing = false;
    }
  }

  void _retry(
    Future<ProjectRepo> Function() openRepo,
    void Function(ProjectRecord) onSaved,
    StartupInk Function() snapshotInk,
    void Function(ProjectRecord, StartupInk) onRestore,
    void Function(String) onError,
  ) {
    if (_disposed) return;
    if (_attempts >= 3) {
      onError('项目保存暂不可用（多次恢复失败），请重启 App');
      return;
    }
    _attempts++;
    _retryTimer?.cancel();
    _retryTimer = Timer(retryDelay, () {
      _retryTimer = null;
      if (_disposed || session != null) return;
      unawaited(start(
        openRepo: openRepo,
        onSaved: onSaved,
        snapshotInk: snapshotInk,
        onRestore: onRestore,
        onError: onError,
      ));
    });
  }

  Future<void> flush({bool full = false}) async {
    await session?.flush(full: full);
  }

  /// 页面销毁时调用：停掉重试定时器并取消进行中的启动回调，
  /// 避免销毁后仍触发 onRestore/onError 或重新拉起会话。
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    session?.dispose();
  }
}
