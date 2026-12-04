import 'dart:async';

import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart'
    show CupertinoIcons, CupertinoPageRoute, showCupertinoDialog,
        CupertinoAlertDialog, CupertinoDialogAction, showCupertinoModalPopup,
        CupertinoActionSheet, CupertinoActionSheetAction;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart'
    show kIsWeb, kDebugMode, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../ai/ai_collaborator.dart';
import '../ai/ai_config.dart';
import '../ai/ai_task.dart';
import '../ai/http_ai_transport.dart';
import '../document/board_document.dart';
import '../engine/board_engine.dart';
import '../engine/stroke.dart';
import '../infinite/infinite_engine.dart';
import '../trace/hanzi_strokes.dart';
import '../trace/image_source.dart';
import '../trace/local_ocr.dart';
import '../trace/transcribe_geometry.dart';
import '../trace/local_skeleton.dart';
import '../trace/ocr_boxes.dart';
import '../trace/trace_mode.dart';
import '../trace/remote_skeleton.dart';
import '../ai/stroke_library.dart' show AiStrokeSpec;
import '../trace/skeleton.dart' as skel;
import '../trace/punct_strokes.dart';
import '../trace/svg_to_strokes.dart';
import '../trace/vtracer_bridge.dart';
import '../session/project_session.dart';
import '../storage/project_record.dart';
import '../storage/repo_factory.dart' show openDefaultRepo, ProjectRepo;
import '../export/board_export.dart';
import 'board_thumb.dart';
import 'bench.dart';
import 'board_page.dart';
import 'chalk_tray.dart';
import '../infinite/infinite_view.dart';
import 'overlay_controller.dart';
import 'pages/projects_page.dart';
import 'pages/settings_page.dart';
import 'studio_mode.dart';
import 'top_bar.dart';

/// 壳层：路由 + 工具浮层（双指轻点呼出，5 秒无操作淡出）。
/// 模式1（板组）与模式2（无限画布）各自的指针状态机在各自 surface 内，
/// 互不共享状态——解耦规则①：模式之间零感知。
class ChalkboardHome extends StatefulWidget {
  const ChalkboardHome({super.key});

  @override
  State<ChalkboardHome> createState() => _ChalkboardHomeState();
}

class _PtrTrack {
  final PointerDeviceKind kind;
  Offset pos;
  final Offset downPos;
  final Duration downStamp; // 事件时间戳（单调，不受挂钟回拨影响）
  _PtrTrack(this.kind, this.pos, this.downPos, this.downStamp);
}

class _ChalkboardHomeState extends State<ChalkboardHome> {
  // ---- 模式1：板组 ----
  final List<BoardEngine> _engines = [];
  final PageController _pages = PageController();

  // ---- 模式2：无限画布（懒初始化，壳层只持引用） ----
  late final InfiniteEngine _infinite = InfiniteEngine();

  // ---- 模式3：AI 协作者 ----
  final AiCollaborator _ai = AiCollaborator();

  // ---- 工具浮层 ----
  final OverlayController _overlay = OverlayController();
  bool _hintVisible = true;
  Timer? _hintTimer;

  /// 图片描摹状态（顶部提示条临时覆盖）。
  String? _traceStatus;
  Timer? _traceTimer;

  String get _hintText => _traceStatus ?? '双指轻点呼出工具（web：右键）';

  // ---- 模式3（v0.5）：左下角 AI 助理 ----
  bool _aiMenuOpen = false;

  // ---- 手势助手（v0.7）：按住 AI 钮 + 画布触点 = 单指平移/双指缩放 ----
  final ValueNotifier<bool> _assistPan = ValueNotifier<bool>(false);
  bool _assistConsumed = false;

  /// 粉笔盒预设：7 支（颜色 × 粗细）。
  static const List<StrokeStyle> _chalkPresets = [
    StrokeStyle(color: Color(0xFFF6F1E4), size: 7.0), // 白·中
    StrokeStyle(color: Color(0xFFF6F1E4), size: 4.5), // 白·细
    StrokeStyle(color: Color(0xFFF6F1E4), size: 11.0), // 白·粗
    StrokeStyle(color: Color(0xFFEBD65A), size: 5.0), // 黄
    StrokeStyle(color: Color(0xFFF2AEC0), size: 5.0), // 粉
    StrokeStyle(color: Color(0xFFA7C6E9), size: 5.0), // 蓝
    StrokeStyle(color: Color(0xFFA5D6A8), size: 5.0), // 绿
  ];

  StudioMode _mode = StudioMode.paged;
  Tool _tool = Tool.chalk;
  int _chalk = 0;
  int _page = 0;
  BenchResult? _bench;
  bool _benchRunning = false;
  bool _infiniteSeeded = false;

  // ---- 会话持久化（M2）：自动保存 + 杀 App 重启恢复 ----
  ProjectSession? _session;
  DateTime _lastThumbAt = DateTime.fromMillisecondsSinceEpoch(0);
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onStateChange: (s) {
      // 后台/锁屏/来电都是丢失窗口：立即 flush（仅脏时写盘）。
      if (s == AppLifecycleState.inactive ||
          s == AppLifecycleState.paused ||
          s == AppLifecycleState.hidden) {
        unawaited(_session?.flush() ?? Future<void>.value());
      }
    },
  );

  // ---- 模式1手势机：单指/笔=书写；双指拖动=切板；双指轻点=呼出工具 ----
  final Map<int, _PtrTrack> _pointers = {};
  bool _flipping = false;
  double _flipBase = 0;
  double _flipCentroid0 = 0;
  int? _strokePtr;
  bool _tapPair = false;
  Duration? _tapSecondDown;
  final List<double> _tapMoves = [];

  // 双指轻点：两指同落（间隔 ≤150ms）· 每指位移 <10pt · 第二指落到全抬 ≤300ms。
  // 导航（切板）在任一指位移 >12pt 后才武装，武装瞬间以当前位置为基线——画布零跳动。
  static const double _tapMaxMove = 10.0;
  static const double _navArmThreshold = 12.0;
  static const int _tapMaxGapMs = 150;
  static const int _tapMaxDurationMs = 300;

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < 5; i++) {
      _engines.add(BoardEngine(id: i));
    }
    _mode = loadStudioMode();
    _pages.addListener(() {
      if (!_pages.hasClients) return;
      final p = _pages.page;
      if (p != null) {
        final r = p.round();
        if (r != _page && mounted) {
          setState(() => _page = r);
          _session?.onPageChanged(r);
        }
      }
    });
    // 会话恢复（异步）：首次帧空板 → 磁盘记录就绪后重建引擎/相机。
    // 启动窗口极短（索引+正文一次读），期间落笔的笔画会被恢复覆盖——
    // 人手速达不到（<100ms），风险接受（后续版本可改 main 里预载）。
    unawaited(_sessionInit());
    // 首次使用提示：6 秒后自动淡出
    _hintTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _hintVisible = false);
    });
    // web 预览自动化：?ui=1 呼出工具 / ?mode=infinite / ?bench=1|2 / ?ai=1
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (!mounted || !kIsWeb) return;
      final qp = Uri.base.queryParameters;
      if (qp['mode'] == 'infinite' || qp['bench'] == '2') {
        setState(() => _mode = StudioMode.infinite);
        await Future<void>.delayed(const Duration(milliseconds: 400));
        if (mounted && qp['mode'] == 'infinite') _ensureInfiniteSeeded();
      }
      if (qp['ui'] == '1') _overlay.show();
      if (qp['bench'] == '1' || qp['bench'] == '2') {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (mounted) _runBench();
      }
      if (qp['ai'] == '1') {
        // v0.5 自动化验收：直接跑一次整理任务（未配置真实 AI 时为 Mock）。
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (mounted) _runAiTask(AiTask.organize);
      }
      if (qp['traceimg'] != null) {
        // v0.6 自动化验收：从同源路径拉图走描摹管线。
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (mounted) await _traceTestImage(qp['traceimg']!);
      }
      if (qp['settings'] == '1') {
        // v0.4 自动化验收/直达：打开设置页（AI 配置表单）。
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (mounted) _openSettings();
      }
    });
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _lifecycle.dispose();
    _session?.dispose();
    _overlay.dispose();
    _pages.dispose();
    for (final e in _engines) {
      e.dispose();
    }
    _infinite.dispose();
    _ai.dispose();
    _assistPan.dispose();
    super.dispose();
  }

  StrokeStyle get _style =>
      _tool == Tool.eraser ? const StrokeStyle.eraser() : _chalkPresets[_chalk];

  BoardDocument get _activeDoc =>
      _mode == StudioMode.paged ? _engines[_page].doc : _infinite.doc;

  void _ensureInfiniteSeeded() {
    if (_infiniteSeeded) return;
    _infiniteSeeded = true;
    if (_infinite.doc.isEmpty) seedSpreadScribbles(_infinite.doc);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _infinite.zoomToFit();
    });
  }

  void _switchMode(StudioMode m) {
    if (m == _mode) return;
    saveStudioMode(m); // 重启回到上次模式
    HapticFeedback.selectionClick();
    setState(() => _mode = m);
    // 持久化时代不再种子演示涂鸦（原行为：空无限画布切换即播种）；
    // 演示内容仅保留给 ?mode=infinite 自动化入口。
  }

  void _openProjects() {
    final s = _session;
    Navigator.of(context).push(CupertinoPageRoute(
      builder: (_) => ProjectsPage(
        multiProject: !kIsWeb,
        currentId: s?.currentId,
        loadList: () async => s?.repo.listAll() ?? const <ProjectMeta>[],
        loadTrash: () async => s?.repo.listTrashed() ?? const <TrashedProject>[],
        readThumb: (id) async => s?.repo.readThumb(id),
        onOpen: _openProjectById,
        onCreate: _createProject,
        onRename: _renameProject,
        onDuplicate: _duplicateProject,
        onTrash: _trashProject,
        onRestore: _restoreTrashedProject,
        onDestroy: _destroyProject,
      ),
    ));
  }

  void _openSettings() {
    Navigator.of(context)
        .push(CupertinoPageRoute(builder: (_) => const SettingsPage()));
  }

  // ---- 项目管理（M3，供项目列表页回调） ----

  Future<bool> _openProjectById(String id) async {
    final s = _session;
    if (s == null) return false;
    if (id == s.currentId) return true;
    final rec = await s.switchTo(id);
    if (rec == null) return false;
    _restoreProject(rec);
    if (mounted) setState(() {});
    return true;
  }

  Future<ProjectMeta?> _createProject(String name) async {
    final s = _session;
    if (s == null) return null;
    final rec = await s.createProject(name);
    if (rec == null) return null;
    _restoreProject(rec);
    if (mounted) setState(() {});
    return rec.meta;
  }

  Future<ProjectMeta?> _renameProject(String id, String name) async {
    final s = _session;
    if (s == null) return null;
    try {
      return await s.repo.rename(id, name);
    } catch (e) {
      debugPrint('[session] 重命名失败: $e');
      return null;
    }
  }

  Future<ProjectMeta?> _duplicateProject(String id) async {
    final s = _session;
    if (s == null) return null;
    try {
      final src = await s.repo.load(id);
      final name = '${src.meta.name} 副本';
      final m = await s.repo.create(name);
      await s.repo.save(ProjectRecord(
          meta: m, boards: src.boards, infinite: src.infinite, page: src.page));
      return m;
    } catch (e) {
      debugPrint('[session] 复制失败: $e');
      return null;
    }
  }

  Future<bool> _trashProject(String id) async {
    final s = _session;
    if (s == null) return false;
    try {
      await s.repo.trash(id);
      if (s.currentId == id) {
        // 删的是当前项目：切到最近的其他项目，没有则新建空项目
        final all = await s.repo.listAll();
        final next = all.isNotEmpty ? all.first.id : null;
        final rec = next != null
            ? await s.switchTo(next)
            : await s.createProject('我的黑板');
        if (rec != null) {
          _restoreProject(rec);
          if (mounted) setState(() {});
        }
      }
      return true;
    } catch (e) {
      debugPrint('[session] 删除失败: $e');
      return false;
    }
  }

  Future<bool> _restoreTrashedProject(String id) async {
    try {
      await _session!.repo.restore(id);
      return true;
    } catch (e) {
      debugPrint('[session] 恢复失败: $e');
      return false;
    }
  }

  Future<bool> _destroyProject(String id) async {
    try {
      await _session!.repo.destroy(id);
      return true;
    } catch (e) {
      debugPrint('[session] 彻底删除失败: $e');
      return false;
    }
  }

  // ---- 导出分享（M4） ----

  /// 平台能力：存相册仅 iOS/Android（Gal 插件域）。
  bool get _canSavePhotos =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  Future<void> _shareAction() async {
    final singleLabel =
        _mode == StudioMode.paged ? '分享这块板' : '分享画布内容';
    final hasMoreBoards =
        _mode == StudioMode.paged && _engines.length > 1;
    final action = await showCupertinoModalPopup<String>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        actions: [
          CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(ctx, 'single'),
              child: Text(singleLabel)),
          if (hasMoreBoards)
            CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(ctx, 'all'),
                child: Text('分享全部板（${_engines.length} 张）')),
          if (_canSavePhotos)
            CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(ctx, 'save'),
                child: Text(_mode == StudioMode.paged ? '存入「照片」（当前板）' : '存入「照片」')),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'single':
        await _exportSingle();
      case 'all':
        await _exportAllBoards();
      case 'save':
        await _exportSavePhotos();
    }
  }

  Future<void> _exportSingle() async {
    _setTrace('正在导出…', holdSeconds: 8);
    final png = await BoardExport.renderDoc(_activeDoc);
    if (png == null) {
      _toast('这块板还没有内容');
      return;
    }
    final name = _mode == StudioMode.paged
        ? '粉笔黑板-板${_page + 1}.png'
        : '粉笔黑板-画布.png';
    final ok = await BoardExport.shareImages([png], [name]);
    if (!mounted) return;
    if (!ok) _toast('分享未能完成（检查系统分享是否可用）');
  }

  Future<void> _exportAllBoards() async {
    final nonEmpty = <int>[
      for (var i = 0; i < _engines.length; i++)
        if (_engines[i].doc.strokes.isNotEmpty) i
    ];
    if (nonEmpty.isEmpty) {
      _toast('所有板都是空的');
      return;
    }
    _setTrace('正在导出 ${nonEmpty.length} 块板…', holdSeconds: 12);
    final pngs = await BoardExport.renderBoards(
        [for (final i in nonEmpty) _engines[i].doc]);
    if (pngs.length != nonEmpty.length) return; // 防御
    final names = [for (final i in nonEmpty) '粉笔黑板-板${i + 1}.png'];
    final ok = await BoardExport.shareImages(pngs, names);
    if (!mounted) return;
    if (!ok) _toast('分享未能完成（检查系统分享是否可用）');
  }

  Future<void> _exportSavePhotos() async {
    _setTrace('正在导出…', holdSeconds: 8);
    final png = await BoardExport.renderDoc(_activeDoc);
    if (png == null) {
      _toast('这块板还没有内容');
      return;
    }
    final ok = await BoardExport.saveToPhotos(png);
    if (!mounted) return;
    if (ok) {
      HapticFeedback.selectionClick();
      _toast('已存入「照片」');
    } else {
      _toast('存入照片失败（可能没有相册权限）');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    showCupertinoDialog(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        content: Text(msg),
        actions: [
          CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.pop(ctx),
              child: const Text('好')),
        ],
      ),
    );
  }

  // ================= 模式1手势机 =================

  int get _touchCount =>
      _pointers.values.where((p) => p.kind == PointerDeviceKind.touch).length;
  bool get _stylusBusy =>
      _pointers.values.any((p) => p.kind == PointerDeviceKind.stylus);

  double _pressureOf(PointerEvent e) {
    if (e.kind == PointerDeviceKind.stylus) {
      return e.pressure <= 0 ? 0.5 : e.pressure.clamp(0.08, 1.0).toDouble();
    }
    return 0.5;
  }

  void _beginStroke(PointerEvent e) {
    _strokePtr = e.pointer;
    _engines[_page].beginStroke(
      e.position,
      _pressureOf(e),
      _style,
      simulatedPressure: e.kind != PointerDeviceKind.stylus,
    );
  }

  void _onDown(PointerDownEvent e) {
    _pointers[e.pointer] = _PtrTrack(e.kind, e.position, e.position, e.timeStamp);

    if (e.kind == PointerDeviceKind.mouse) {
      if ((e.buttons & kSecondaryButton) != 0) {
        _overlay.toggle(); // 桌面/web：右键呼出/隐藏工具
        return;
      }
      if (!_flipping && _strokePtr == null) _beginStroke(e);
      return;
    }
    if (e.kind == PointerDeviceKind.stylus) {
      if (!_flipping && _strokePtr == null) _beginStroke(e);
      return;
    }
    if (e.kind != PointerDeviceKind.touch) return;
    if (_flipping || _stylusBusy) return; // 翻页中加指 / 笔在写时手掌=忽略

    // 板组手势助手（v0.7.3）：按住 AI 钮 + 单指左右拖 = 切换板组。
    if (_assistPan.value && _strokePtr == null) {
      _assistDragPage = _page;
      _assistDragX = e.position.dx.round();
      return;
    }

    final touches = _touchCount;
    if (touches == 1) {
      if (_strokePtr == null) _beginStroke(e);
    } else if (touches == 2) {
      if (_strokePtr != null) {
        // 第二指落下：首笔刚起步（<16px）→ 弃笔转双指；已在认真书写 → 手掌，忽略
        final eng = _engines[_page];
        if (eng.activeLen < 16.0) {
          eng.cancelActive();
          _strokePtr = null;
        } else {
          return;
        }
      }
      if (_strokePtr == null) {
        // 双指候选：可能是轻点（呼出工具）或拖动（切板），先不动画布
        final stamps = _pointers.values
            .where((p) => p.kind == PointerDeviceKind.touch)
            .map((p) => p.downStamp)
            .toList()
          ..sort();
        _tapPair = stamps.length == 2 &&
            (stamps.last - stamps.first).inMilliseconds <= _tapMaxGapMs;
        _tapSecondDown = e.timeStamp;
        _tapMoves.clear();
      }
    } else {
      _tapPair = false; // 第三指：取消轻点判定
    }
  }

  Offset _touchCentroid() {
    var x = 0.0, y = 0.0, n = 0;
    for (final p in _pointers.values) {
      if (p.kind != PointerDeviceKind.touch) continue;
      x += p.pos.dx;
      y += p.pos.dy;
      n++;
    }
    return n == 0 ? Offset.zero : Offset(x / n, y / n);
  }

  void _onMove(PointerMoveEvent e) {
    final t = _pointers[e.pointer];
    if (t != null) t.pos = e.position;

    // 板组助手拖动：按住 AI 钮 + 单指横拖 = 翻板（可连续翻）
    if (_assistPan.value && _assistDragX != null) {
      final dx = e.position.dx - _assistDragX!;
      if (dx.abs() >= 96) {
        final dir = dx < 0 ? 1 : -1; // 左拖=下一块，右拖=上一块
        final target = (_assistDragPage + dir).clamp(0, _engines.length - 1);
        if (target != _assistDragPage) _jumpBoard(target);
        _assistDragPage = target;
        _assistDragX = e.position.dx.round();
      }
      return;
    }

    if (_flipping) {
      if (_touchCount >= 2 && _pages.hasClients) {
        final dx = _flipCentroid0 - _touchCentroid().dx;
        final pos = _pages.position;
        final target = (_flipBase + dx)
            .clamp(pos.minScrollExtent, pos.maxScrollExtent)
            .toDouble();
        pos.jumpTo(target);
      }
      return;
    }
    if (e.pointer == _strokePtr) {
      _engines[_page].extendStroke(e.position, _pressureOf(e));
      return;
    }
    if (_strokePtr != null) return; // 手掌移动

    // 双指候选期：位移超阈值才武装切板（此刻为基线，画布零跳动）
    if (_touchCount >= 2) {
      var maxMove = 0.0;
      for (final p in _pointers.values) {
        if (p.kind != PointerDeviceKind.touch) continue;
        final d = (p.pos - p.downPos).distance;
        if (d > maxMove) maxMove = d;
      }
      if (maxMove > _navArmThreshold) _startFlip();
    }
  }

  void _onUp(PointerEvent e) {
    final t = _pointers.remove(e.pointer);
    if (e.pointer == _strokePtr) {
      _engines[_page].endStroke();
      _strokePtr = null;
    }
    if (_flipping && _touchCount < 2) _settleFlip();

    // 双指轻点判定：全部抬起时核对时长与位移
    if (_tapPair && t != null && t.kind == PointerDeviceKind.touch) {
      _tapMoves.add((e.position - t.downPos).distance);
      if (_touchCount == 0) {
        final second = _tapSecondDown;
        final durMs = second == null
            ? _tapMaxDurationMs + 1
            : (e.timeStamp - second).inMilliseconds;
        if (durMs <= _tapMaxDurationMs && _tapMoves.every((d) => d < _tapMaxMove)) {
          _onTwoFingerTapAction();
        }
        _tapPair = false;
        _tapMoves.clear();
      }
    }
  }

  void _startFlip() {
    _tapPair = false;
    _flipping = true;
    _flipBase = _pages.hasClients ? _pages.position.pixels : 0.0;
    _flipCentroid0 = _touchCentroid().dx;
  }

  void _settleFlip() {
    _flipping = false;
    if (!_pages.hasClients) return;
    final pos = _pages.position;
    final pageW = pos.viewportDimension;
    final cur = _pages.page ?? _page.toDouble();
    final moved = pos.pixels - _flipBase;
    var target = cur.round();
    if (moved.abs() > pageW * 0.2) target = (cur + (moved > 0 ? 1 : -1)).round();
    final clamped = target.clamp(0, _engines.length - 1).toInt();
    _pages.animateToPage(
      clamped,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  // ================= 跨模式动作 =================

  void _undo() {
    HapticFeedback.lightImpact();
    if (_mode == StudioMode.paged) {
      _engines[_page].removeLastStroke();
    } else {
      _infinite.undo();
    }
  }

  /// 清板是破坏性操作（撤销栈随 clear 一起清空）：HIG 要求确认。
  Future<void> _confirmClear() async {
    final doc = _activeDoc;
    if (doc.isEmpty) return; // 空板无可清，免弹窗
    final ok = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(_mode == StudioMode.paged ? '清空这块黑板？' : '清空无限画布？'),
        content: const Text('板上的全部字迹将被移除，且不可撤销。'),
        actions: [
          CupertinoDialogAction(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('清空')),
        ],
      ),
    );
    if (ok == true) {
      HapticFeedback.mediumImpact();
      _clear();
    }
  }

  void _clear() {
    if (_mode == StudioMode.paged) {
      _engines[_page].clearBoard();
    } else {
      _infinite.clear();
    }
  }

  void _addBoard() {
    HapticFeedback.lightImpact();
    setState(() => _engines.add(BoardEngine(id: _engines.length)));
    _rewatchSession();
  }

  // ---- 会话持久化（M2）----

  /// 启动恢复：打开仓库 → 选定项目 → 重建引擎/相机。仓库不可用则静默
  /// 降级（本次会话不持久化，功能照常）。
  Future<void> _sessionInit() async {
    final ProjectRepo repo;
    try {
      repo = await openDefaultRepo();
    } catch (e) {
      debugPrint('[session] 仓库打开失败(不持久化): $e');
      return;
    }
    final session = ProjectSession(repo);
    session.onSaved = _onSessionSaved;
    final rec = await session.bootstrap(newBoardCount: 5);
    if (rec == null) return;
    _session = session;
    _restoreProject(rec);
    if (mounted) setState(() {}); // 触发 PageView 重建到新引擎集
  }

  /// 把磁盘记录应用到引擎集：重建板组（数量以记录为准，≥1 块），
  /// 恢复无限画布笔画与相机、回到上次停的板。
  void _restoreProject(ProjectRecord rec) {
    for (final e in _engines) {
      e.dispose();
    }
    _engines.clear();
    final n = math.max(1, rec.boards.length);
    for (var i = 0; i < n; i++) {
      final doc = BoardDocument()
        ..restoreStrokes(i < rec.boards.length
            ? rec.boards[i].strokes
            : const <Stroke>[]);
      _engines.add(BoardEngine(id: i, document: doc));
    }
    final inf = rec.infinite;
    _infinite.doc.restoreStrokes(inf?.strokes ?? const <Stroke>[]);
    if (inf != null) {
      _infinite.camera.restore(inf.pan, inf.scale);
    }
    _page = rec.page.clamp(0, n - 1);
    if (_pages.hasClients) {
      _pages.jumpToPage(_page);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pages.hasClients) _pages.jumpToPage(_page);
      });
    }
    _rewatchSession();
  }

  /// 结构变化（加板/恢复）后重新订阅文档集。
  void _rewatchSession() {
    _session?.watch(
      boards: [for (final e in _engines) e.doc],
      infinite: _infinite.doc,
      camera: _infinite.camera,
      page: _page,
    );
  }

  /// 保存成功回调：节流 5s 重生成缩略图（首块非空板，否则无限画布）。
  /// 渲染走真实 StrokeRenderer 管线，与画布所见一致（含 AI 笔画）。
  Future<void> _onSessionSaved(ProjectRecord rec) async {
    final now = DateTime.now();
    if (now.difference(_lastThumbAt).inMilliseconds < 5000) return;
    _lastThumbAt = now;
    try {
      final doc = _firstNonEmptyDoc();
      if (doc == null) return;
      final png = await BoardThumb.render(doc);
      if (png != null) await _session?.repo.writeThumb(rec.meta.id, png);
    } catch (e) {
      debugPrint('[session] 缩略图更新失败: $e');
    }
  }

  BoardDocument? _firstNonEmptyDoc() {
    for (final e in _engines) {
      if (!e.doc.isEmpty) return e.doc;
    }
    if (!_infinite.doc.isEmpty) return _infinite.doc;
    return null;
  }

  // ---- 图片描摹（VTracer WASM：即时、本地、免服务器） ----

  void _setTrace(String? s, {int holdSeconds = 4}) {
    if (!mounted) return;
    setState(() {
      _traceStatus = s;
      _hintVisible = true;
    });
    _traceTimer?.cancel();
    if (s != null && s.isNotEmpty) {
      _traceTimer = Timer(Duration(seconds: holdSeconds), () {
        if (mounted) setState(() => _traceStatus = null);
      });
    }
  }

  bool _tracing = false;
  int? _assistDragX; // 板组助手：当前拖动的参考 x
  int _assistDragPage = 0;
  /// 仅自动化验收（?tracemode=）用的强制档位；正常导入每次从设置读最新模式。
  TraceMode? _urlTraceMode;

  /// 自动化验收：fetch 同源图片直接走描摹管线（绕过文件选择器）。
  /// URL 参数 tracemode=lineart|transcribe 可强制档位。
  Future<void> _traceTestImage(String url) async {
    if (_tracing) return;
    final urlMode = Uri.base.queryParameters['tracemode'];
    if (urlMode == 'transcribe') _urlTraceMode = TraceMode.transcribe;
    if (urlMode == 'lineart') _urlTraceMode = TraceMode.lineArt;
    _tracing = true;
    debugPrint('[trace] 开始 $url');
    _setTrace('描摹中…');
    try {
      final resp = await http.get(Uri.parse(url));
      debugPrint('[trace] fetch ${resp.statusCode} ${resp.bodyBytes.length}B');
      if (resp.statusCode != 200) throw 'HTTP ${resp.statusCode}';
      final img = await _decodeScaled(resp.bodyBytes, 1600);
      debugPrint('[trace] 解码 ${img.$2}x${img.$3}');
      final result = await _traceDispatch(img.$1, img.$2, img.$3,
          originalBytes: resp.bodyBytes);
      debugPrint('[trace] 笔画 ${result.strokes.length}/${result.pathCount}');
      if (result.strokes.isEmpty) {
        _setTrace('没能识别出轮廓');
        return;
      }
      final doc = _activeDoc;
      final swWrite = Stopwatch()..start();
      final strokeScale = loadStrokeScale();
      // 自动验收通道：同步批量写入（headless 后台页 timer 节流会拖慢逐笔动画）
      if (_mode == StudioMode.paged) _engines[_page].beginImport();
      try {
        for (final spec in result.strokes) {
          final style = StrokeStyle(
              color: spec.color,
              size: spec.size * strokeScale,
              streamline: 0.25);
          final pres = spec.pressures;
          doc.beginStroke(spec.points.first,
              pres != null ? pres.first : 0.5, style,
              simulatedPressure: false, author: StrokeAuthor.ai);
          for (var j = 1; j < spec.points.length; j++) {
            doc.extendStroke(spec.points[j],
                pres != null ? pres[j] : 0.5);
          }
          doc.endStroke();
        }
      } finally {
        if (_mode == StudioMode.paged) _engines[_page].endImport();
      }
      swWrite.stop();
      debugPrint('[trace] 写入烘焙 ${swWrite.elapsedMilliseconds}ms');
      _setTrace(
          '${result.modeLabel}：已描摹 ${result.strokes.length} 笔');
    } catch (e) {
      _setTrace('描摹失败: $e', holdSeconds: 30);
    } finally {
      _tracing = false;
      _urlTraceMode = null; // URL 强制档位只作用于本次，避免粘住后续手动导入
    }
  }

  Future<void> _importImage() async {
    if (_tracing) return;
    // 三平台统一（image_picker）：iOS/Android 走原生相册，web 走文件选择
    _setTrace('等待选择图片…', holdSeconds: 60);
    final Uint8List? bytes;
    try {
      bytes = await pickImageBytes();
    } catch (e) {
      _setTrace('图片入口异常：$e', holdSeconds: 8);
      return;
    }
    debugPrint('[trace] 已选文件: ${bytes == null ? "取消" : "${bytes.length}B"}');
    if (bytes == null) {
      _setTrace(null);
      return;
    }
    _tracing = true;
    _setTrace('描摹中…');
    try {
      final img = await _decodeScaled(bytes, 1600);
      debugPrint('[trace] 解码 ${img.$2}x${img.$3}');
      final result = await _traceDispatch(img.$1, img.$2, img.$3,
          originalBytes: bytes);
      debugPrint('[trace] 笔画 ${result.strokes.length}/${result.pathCount} '
          'anchor=$_traceAnchor()');
      if (result.strokes.isNotEmpty) {
        final all = result.strokes.expand((s) => s.points);
        var loX = 1e9, loY = 1e9, hiX = -1e9, hiY = -1e9;
        for (final p in all) {
          if (p.dx < loX) loX = p.dx;
          if (p.dy < loY) loY = p.dy;
          if (p.dx > hiX) hiX = p.dx;
          if (p.dy > hiY) hiY = p.dy;
        }
        debugPrint('[trace] 内容世界范围 x[$loX~$hiX] y[$loY~$hiY] '
            '板尺寸=${_activeDoc == _engines[_page].doc ? _engines[_page].size : _infinite.viewport}');
      }
      if (result.strokes.isEmpty) {
        // 区分「没识别出」与「能力边界」（原生彩色图）：后者给明确指引。
        _setTrace(result.emptyHint ?? '没能识别出轮廓，换张边缘清晰的图试试',
            holdSeconds: result.emptyHint != null ? 10 : 4);
        return;
      }
      final doc = _activeDoc;
      var drawn = 0;
      final total = result.strokes.length;
      final strokeScale = loadStrokeScale();
      if (_mode == StudioMode.paged) _engines[_page].beginImport();
      try {
        for (final spec in result.strokes) {
          final style = StrokeStyle(
              color: spec.color,
              size: spec.size * strokeScale,
              streamline: 0.25);
          final pres = spec.pressures;
          doc.beginStroke(spec.points.first,
              pres != null ? pres.first : 0.5, style,
              simulatedPressure: false, author: StrokeAuthor.ai);
          for (var j = 1; j < spec.points.length; j++) {
            doc.extendStroke(spec.points[j],
                pres != null ? pres[j] : 0.5);
            if (++drawn % 40 == 0) {
              await Future<void>.delayed(const Duration(milliseconds: 1));
            }
          }
          doc.endStroke();
          if (drawn % 60 == 0) {
            // 阶段面包屑：闪退时用户能看到卡在哪一步
            _setTrace('${result.modeLabel}：写入中 $drawn/$total 笔…',
                holdSeconds: 30);
          }
          await Future<void>.delayed(const Duration(milliseconds: 8));
        }
      } finally {
        if (_mode == StudioMode.paged) _engines[_page].endImport();
      }
      _setTrace(
          '${result.modeLabel}：已描摹 ${result.strokes.length} 笔');
    } catch (e) {
      _setTrace('描摹失败: $e', holdSeconds: 6);
    } finally {
      _tracing = false;
    }
  }

  /// 解码图片并缩放到 maxSide 内，返回 (rgba, w, h)。
  Future<ui.Image> _decodeList(Uint8List bytes) {
    final c = Completer<ui.Image>();
    ui.decodeImageFromList(bytes, (img) {
      if (!c.isCompleted) c.complete(img);
    });
    // 浏览器不支持 HEIC 等格式时回调永不触发——8 秒超时兜底
    Future<void>.delayed(const Duration(seconds: 8), () {
      if (!c.isCompleted) {
        c.completeError('图片解码失败：可能是 HEIC 等浏览器不支持的格式，试试截图后再导入');
      }
    });
    return c.future;
  }

  Future<(Uint8List, int, int)> _decodeScaled(
      Uint8List bytes, int maxSide) async {
    final src = await _decodeList(bytes);
    final long = src.width > src.height ? src.width : src.height;
    final s = long > maxSide ? maxSide / long : 1.0;
    final w = (src.width * s).round();
    final h = (src.height * s).round();
    if (w == src.width && h == src.height) {
      final bd = await src.toByteData(format: ui.ImageByteFormat.rawRgba);
      return (bd!.buffer.asUint8List(), w, h);
    }
    final rec = ui.PictureRecorder();
    final cv = ui.Canvas(rec);
    cv.drawImageRect(
      src,
      ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final scaled = await rec
        .endRecording()
        .toImage(w, h);
    final bd = await scaled.toByteData(format: ui.ImageByteFormat.rawRgba);
    return (bd!.buffer.asUint8List(), w, h);
  }

  /// RGBA 下采样到 maxSide 内（2x2 box 平均）。
  static (Uint8List, int, int) _downsample(
      Uint8List rgba, int w, int h, int maxSide) {
    final long = w > h ? w : h;
    if (long <= maxSide) return (rgba, w, h);
    final s = maxSide / long;
    final nw = (w * s).floor(), nh = (h * s).floor();
    final out = Uint8List(nw * nh * 4);
    final step = (1 / s).round().clamp(1, w);
    for (var y = 0; y < nh; y++) {
      for (var x = 0; x < nw; x++) {
        var r = 0, g = 0, b = 0, a = 0, n = 0;
        for (var dy = 0; dy < step; dy++) {
          final sy = y * step + dy;
          if (sy >= h) break;
          for (var dx = 0; dx < step; dx++) {
            final sx = x * step + dx;
            if (sx >= w) break;
            final si = (sy * w + sx) * 4;
            r += rgba[si];
            g += rgba[si + 1];
            b += rgba[si + 2];
            a += rgba[si + 3];
            n++;
          }
        }
        final di = (y * nw + x) * 4;
        out[di] = r ~/ n;
        out[di + 1] = g ~/ n;
        out[di + 2] = b ~/ n;
        out[di + 3] = a ~/ n;
      }
    }
    return (out, nw, nh);
  }

  /// 誊写重写：识别文本 → 汉字按板书排版取标准笔画中线（Make Me a Hanzi），
  /// 标点/数字用自绘粉笔笔画（PunctStrokes）；框外涂鸦保持原图临摹。
  /// 不依赖任何字体（无位图渲染、无骨架化兜底）——除 OCR 外完全离线。
  Future<SvgTraceResult> _transcribe(
      List<OcrLine> lines, Uint8List rgba, int w, int h,
      {List<AiStrokeSpec>? remoteStrokes}) async {
    final box = _traceContentBox();
    final contentW = box.width, contentH = box.height;
    const renderScale = 2.5;
    final anchor = _traceAnchor();
    final gScale = math.min(contentW / w, contentH / h);
    final rw = (contentW * renderScale).round();
    final rh = (contentH * renderScale).round();

    // 布局几何（字号/行距/行中心）抽到纯函数 TranscribeLayout，单一真源，
    // 便于单测与渲染验证。
    final geo = TranscribeLayout.compute(
      lines: [for (final l in lines) (l.rect, l.text)],
      w: w,
      h: h,
      contentW: contentW,
      contentH: contentH,
      renderScale: renderScale,
    );
    final fontSize = geo.fontSize;
    final laid = [for (final g in geo.laid) (g.text, g.cx, g.cy)];
    double advanceOf(int cp) => cp >= 0x2E80 ? 1.0 : 0.5;
    // 逐字符生成粉笔笔画：汉字查 medians（板书笔顺），标点/数字查自绘库；
    // 都没有的字符（字母/生僻字）跳过并计数——不再引入字体位图兜底。
    final hanziOk = await HanziStrokes.ensureLoaded();
    final all = <AiStrokeSpec>[];
    var lineCount = 0;
    final skipped = <String>{};
    final cellScale = fontSize / 1024.0;
    // 笔宽：以「原图检测到的笔画粗细」为基准（full skeleton 每笔 size 即
    // 距离变换宽度，与临摹同源），但**必须压缩**——誊写用的是标准稠密字形，
    // 同样绝对笔宽在密排笔画上会比稀疏连笔原稿更容易粘连，故 ×0.62 并封顶
    // 字格 3.2%；无骨架时按字格 2.4% 估算。最终再乘设置页的粗细倍率。
    final cellWorld = fontSize / renderScale;
    double detectedStrokeW = 0;
    if (remoteStrokes != null && remoteStrokes.isNotEmpty) {
      final sizes = [for (final s in remoteStrokes) s.size]..sort();
      detectedStrokeW = sizes[sizes.length ~/ 2];
    }
    final baseW = detectedStrokeW > 0
        ? math.min(detectedStrokeW * 0.62, cellWorld * 0.032)
        : cellWorld * 0.024;
    final strokeWorld = baseW.clamp(1.0, 5.0);
    for (final (text, cx, cy) in laid) {
      lineCount++;
      var cursor = cx;
      final cellTop = cy - fontSize / 2;
      final baseline = cellTop + fontSize * 0.86;
      for (final cp in text.runes) {
        final adv = advanceOf(cp) * fontSize;
        final glyph = hanziOk ? HanziStrokes.strokes(cp) : null;
        if (glyph != null) {
          for (final sp in glyph) {
            final pts = <ui.Offset>[
              for (final gp in sp)
                ui.Offset(
                  // 位图像素 → 世界坐标（与远程骨架回映一致）
                  anchor.dx + (cursor + gp.dx * cellScale - rw / 2) / renderScale,
                  anchor.dy + (baseline - gp.dy * cellScale - rh / 2) / renderScale,
                ),
            ];
            all.add(AiStrokeSpec(
              color: const ui.Color(0xFFF6F1E4),
              size: strokeWorld,
              points: pts,
              pressures: List<double>.filled(pts.length, 1.0),
            ));
          }
          cursor += adv;
          continue;
        }
        final punct = PunctStrokes.strokes(cp);
        if (punct != null) {
          all.addAll(PunctStrokes.specsFor(
            cp,
            cellOrigin: ui.Offset(
              anchor.dx + (cursor - rw / 2) / renderScale,
              anchor.dy + (cellTop - rh / 2) / renderScale,
            ),
            cellW: fontSize / renderScale,
            cellH: fontSize / renderScale,
            color: const ui.Color(0xFFF6F1E4),
            size: strokeWorld,
          ));
          cursor += adv;
          continue;
        }
        final ch = String.fromCharCode(cp);
        if (ch.trim().isNotEmpty) skipped.add(ch); // 空格静默跳过
        cursor += adv;
      }
    }
    debugPrint('[trace] 誊写: 笔画 ${all.length} 笔 · $lineCount 行'
        '${skipped.isEmpty ? "" : " · 未收录跳过: ${skipped.join()}"}');

    // 非文字区域（涂鸦/图形）：原图骨架化临摹，文本框内笔画剔除
    if (remoteStrokes != null) {
      const pad = 6.0;
      for (final s in remoteStrokes) {
        final mid = s.points[s.points.length ~/ 2];
        // remoteStrokes 是世界坐标；lines.rect 是原图像素坐标，
        // 必须先逆变换回原图再判是否落在文本框内，否则原文字笔画剔不掉。
        final ox = (mid.dx - anchor.dx) / gScale + w / 2;
        final oy = (mid.dy - anchor.dy) / gScale + h / 2;
        final inside =
            lines.any((l) => l.rect.inflate(pad).contains(ui.Offset(ox, oy)));
        if (!inside) all.add(s);
      }
    } else {
      // 涂鸦兜底骨架化：降分辨率跑（纯 Dart 形态学耗时随像素数平方增长，
      // 不得在主图≤1600 上跑）；行位置在原图坐标，textBoxes 直接用。
      final (fRgba, fw, fh) = _downsample(rgba, w, h, 768);
      final doodle = skel.SkeletonTrace.trace(fRgba, fw, fh,
          anchor: anchor,
          maxW: contentW,
          maxH: contentH,
          textBoxes: [for (final l in lines) l.rect.inflate(6)]);
      all.addAll(doodle);
    }
    return SvgTraceResult(all, ui.Rect.zero, all.length,
        modeLabel: '誊写模式 · $lineCount 行');
  }

  /// 分流：线稿走骨架化（中心线笔画），彩色图走 VTracer 色块描边。
  /// 线稿分支尝试获取 OCR 文本框（服务不可达时静默降级），用于格线过滤。
  Future<SvgTraceResult> _traceDispatch(
      Uint8List rgba, int w, int h,
      {Uint8List? originalBytes}) async {
    final isLineArt = skel.SkeletonTrace.looksLikeLineArt(rgba, w, h);
    debugPrint('[trace] 分流: ${isLineArt ? "线稿骨架化" : "色块描边"}');
    if (isLineArt) {
      final box = _traceContentBox();
      final gScale = math.min(box.width / w, box.height / h);
      // 深底浅字照片（黑板/暗色笔记）：反相后所有下游（模型/OCR/骨架化）
      // 按浅底处理——实测模型直推深底照片 IoU 0.015，反相后 0.85。
      var workRgba = rgba;
      var srcBytes = originalBytes ?? rgba;
      if (skel.SkeletonTrace.isDarkBoardPhoto(rgba, w, h)) {
        workRgba = skel.SkeletonTrace.invertRgba(rgba);
        srcBytes = await _encodePng(workRgba, w, h);
        debugPrint('[trace] 深底照片: 已反相预处理');
      }
      // 档位分流：临摹=纯骨架化；誊写=OCR 识别行重写+框外临摹。
      // 每次导入都从设置读最新模式（设置页切换后无需重启）。
      final wantTranscribe =
          (_urlTraceMode ?? loadTraceMode()) == TraceMode.transcribe;
      var ocr = <OcrLine>[];
      var ocrFailed = false;
      if (wantTranscribe) {
        _setTrace('识别文字行…', holdSeconds: 20);
        // 纯离线：原生端（iOS/Android）只跑随包 PP-OCRv3 det+rec，
        // 绝不调用远程 OCR 服务——功能承诺是本地运行。本地不可用或
        // 检不出文字行 → 明确提示并降级临摹，不静默上传照片。
        // web 无原生 ONNX 插件，才走远程（双尺度：原图优先、放大重试）。
        if (!kIsWeb) {
          final localLines = await LocalOcr.instance.recognize(workRgba, w, h);
          if (localLines == null) {
            ocrFailed = true;
            _setTrace('本地 OCR 不可用，已按临摹处理', holdSeconds: 6);
          } else {
            ocr = _mergeOcrLines(localLines
                .where((l) => l.text.trim().isNotEmpty)
                .toList());
            debugPrint('[trace] OCR 本地: ${ocr.length} 行');
          }
        }
        if (kIsWeb) {
          var res = await fetchOcrBoxes(
                  (originalBytes != null && identical(workRgba, rgba))
                      ? originalBytes
                      : await _encodePng(workRgba, w, h),
                  w)
              .timeout(const Duration(seconds: 15), onTimeout: () => null);
          var prepW = w;
          var prepH = h;
          ocrFailed = res == null;
          if (_cjkCount(res) < 4) {
            final prep = await _ocrPrep(workRgba, w, h);
            final alt = await fetchOcrBoxes(prep.$1, w).timeout(
                const Duration(seconds: 15), onTimeout: () => null);
            if (_cjkCount(alt) > _cjkCount(res)) {
              res = alt;
              prepW = prep.$2;
              prepH = prep.$3;
              debugPrint('[trace] OCR 放大重试更优: ${_cjkCount(alt)} 字');
            }
            ocrFailed = ocrFailed && alt == null;
          }
          if (res != null) {
            final sx = w / prepW, sy = h / prepH;
            ocr = _mergeOcrLines(res
                .where((l) => l.text.trim().isNotEmpty)
                .map((l) => OcrLine(
                    ui.Rect.fromLTRB(
                        l.rect.left * sx,
                        l.rect.top * sy,
                        l.rect.right * sx,
                        l.rect.bottom * sy),
                    l.text,
                    l.score))
                .toList());
          } else {
            ocrFailed = true;
          }
          if (ocrFailed && ocr.isEmpty) {
            _setTrace('OCR 服务不可达，已按临摹处理（检查网络/服务地址）',
                holdSeconds: 6);
          }
          // web 兜底结束；原生端的离线 OCR 已在上面完成，绝不走到这里。
        }
      }
      // 降级链（纯离线红线）：
      // - 原生（iOS/Android）：本地 ONNX 推理 → 降分辨率 Otsu 兜底，零网络。
      //   此前本地推理失败会静默退远程（照片外发 demo 端点），违反离线
      //   承诺——已改死：原生端绝不外发，失败直接落本地兜底。
      // - web：无原生 ONNX 插件，远程端点是唯一保留远程的例外 → Otsu 兜底。
      // v0.7.6/7 的致命 bug（历史教训保留）：本地推理成功后结果被丢弃，
      // 永远掉进主图（≤1600）分辨率纯 Dart Otsu 骨架化——数十亿内层循环 +
      // 每轮 MB 级临时数组，UI 冻结数分钟，iOS 上被系统杀进程（用户实测
      // "导入即闪退、偶尔正常"=本地推理恰好失败走远程的时候）。
      List<AiStrokeSpec>? local;
      local = await traceLocal(srcBytes,
          anchor: _traceAnchor(), maxW: box.width, maxH: box.height);
      final remote = kIsWeb
          ? await fetchRemoteSkeleton(
              srcBytes,
              anchor: _traceAnchor(),
              maxW: box.width,
              maxH: box.height,
              gScale: gScale,
              origW: w,
              origH: h,
            )
          : null;
      // 图上的尺寸标注/孤立字母也会被 OCR 命中，但把工程图改写成几行字
      // 属于「完全不相干」；没有足够中文就当无文字，改走临摹。
      final cjkCount = ocr.fold<int>(
          0, (n, l) => n + RegExp(r'[\u3400-\u9fff]').allMatches(l.text).length);
      final transcribeOk = wantTranscribe && cjkCount >= 4;
      debugPrint('[trace] OCR ${ocr.length} 行/中文 $cjkCount 字 | '
          '${local != null ? "本地推理 ${local.length} 笔" : kIsWeb ? (remote == null ? "web 远程不可用" : "web 远程 ${remote.strokes.length} 笔") : "本地推理失败，落 Otsu 兜底"}');
      if (wantTranscribe && !transcribeOk && !ocrFailed) {
        _setTrace(
            ocr.isEmpty ? '未检测到文字行，已按临摹处理' : '未检测到足够文字，已按临摹处理',
            holdSeconds: 5);
      }
      // 整图骨架（世界坐标）：原生=本地推理，web=远程；誊写的框外涂鸦与
      // 临摹输出都从这里拿。
      final skeletonStrokes = local ?? remote?.strokes;
      if (transcribeOk) {
        return await _transcribe(ocr, workRgba, w, h,
            remoteStrokes: skeletonStrokes);
      }
      if (skeletonStrokes != null && skeletonStrokes.isNotEmpty) {
        return SvgTraceResult(skeletonStrokes, ui.Rect.zero,
            skeletonStrokes.length,
            modeLabel: '临摹');
      }
      // 兜底：降分辨率 Otsu 骨架化（本地/远程都不可用时；不得在主图
      //（≤1600）上跑——纯 Dart 形态学耗时随像素数平方增长）。
      final (fRgba, fw, fh) = _downsample(workRgba, w, h, 768);
      final strokes = skel.SkeletonTrace.trace(fRgba, fw, fh,
          anchor: _traceAnchor(), maxW: box.width, maxH: box.height);
      return SvgTraceResult(strokes, ui.Rect.zero, strokes.length,
          modeLabel: '临摹·本地');
    }
    // 彩色图（VTracer WASM 色块描边）是 web 专属能力。原生端没有实现，
    // 不让 stub 的 UnsupportedError 裸抛给用户——返回带人话提示的空结果，
    // 引导用手写/线稿照片（骨架化路径原生可用）。
    if (!kIsWeb) {
      return SvgTraceResult(const [], ui.Rect.zero, 0,
          modeLabel: '彩色图片',
          emptyHint: '彩色图片描摹暂仅支持 web 版；手写、线稿照片可正常导入');
    }
    final (srgba, sw, sh) = _downsample(rgba, w, h, 512);
    final svg = await traceSvg(srgba, sw, sh,
        '{"preset":"poster","mode":"spline","simplify":1.2,'
        '"filter_speckle":6,"max_colors":6,"optimize":2}')
        .timeout(const Duration(seconds: 30), onTimeout: () => throw '描摹超时');
    debugPrint('[trace] svg ${svg.length}B');
    return SvgToStrokes.convert(svg, anchor: _traceAnchor(),
        modeLabel: '图片');
  }

  /// 描摹内容可用框：按「实际可见视口」留边，而非固定 720×480。
  /// 之前固定 720 宽在手机上会被裁掉两侧，导致导入结果只剩中间一条。
  ui.Size _traceContentBox() {
    double vw, vh;
    if (_mode == StudioMode.paged) {
      final s = _engines[_page].size;
      vw = s.width;
      vh = s.height;
    } else {
      final vp = _infinite.viewport;
      final vis = _infinite.camera.visibleWorld(vp);
      vw = vis.width;
      vh = vis.height;
    }
    if (vw <= 0 || vh <= 0) {
      vw = 360;
      vh = 480;
    }
    // 横向留 8%；纵向留 22%（避开顶部工具栏/底部笔盒遮挡）。
    final out = ui.Size(vw * 0.92, vh * 0.78);
    return out;
  }

  /// RGBA 重编码 PNG（深底照片反相后送模型/远程用）。
  Future<Uint8List> _encodePng(Uint8List rgba, int w, int h) async {
    final img = await _imageFromRgba(rgba, w, h);
    final bd = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    return bd!.buffer.asUint8List();
  }

  Future<ui.Image> _imageFromRgba(Uint8List rgba, int w, int h) async {
    final buf = await ui.ImmutableBuffer.fromUint8List(rgba);
    final desc = ui.ImageDescriptor.raw(buf,
        width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
    final codec = await desc.instantiateCodec();
    return (await codec.getNextFrame()).image;
  }

  /// OCR 前把图放大到长边约 2000（最多 2x，超出则降采样）并重编码为 PNG。
  /// 实测 1x 会把「窗外的花影摇曳」读成「窗列…摇电」，放大后纠正。
  Future<(Uint8List, int, int)> _ocrPrep(
      Uint8List rgba, int w, int h) async {
    final long = math.max(w, h);
    final s = math.min(2.0, 2000.0 / long);
    final nw = (w * s).round().clamp(1, 4000);
    final nh = (h * s).round().clamp(1, 4000);
    final src = await _imageFromRgba(rgba, w, h);
    final rec = ui.PictureRecorder();
    final cv = ui.Canvas(rec);
    cv.drawImageRect(
        src,
        ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        ui.Rect.fromLTWH(0, 0, nw.toDouble(), nh.toDouble()),
        ui.Paint()..filterQuality = ui.FilterQuality.medium);
    final im = await rec.endRecording().toImage(nw, nh);
    final png = await im.toByteData(format: ui.ImageByteFormat.png);
    return (png!.buffer.asUint8List(), nw, nh);
  }

  /// OCR 结果中的中文字符数（双尺度择优的判据）。
  static int _cjkCount(List<OcrLine>? lines) {
    if (lines == null) return 0;
    return lines.fold<int>(0,
        (n, l) => n + RegExp(r'[\u3400-\u9fff]').allMatches(l.text).length);
  }

  /// 合并同一基线上被 OCR 拆开的相邻框（放大后常见「却写下」+「了你」）。
  static List<OcrLine> _mergeOcrLines(List<OcrLine> src) {
    if (src.length < 2) return src;
    final ls = [...src]
      ..sort((a, b) {
        final c = a.rect.center.dy.compareTo(b.rect.center.dy);
        return c != 0 ? c : a.rect.left.compareTo(b.rect.left);
      });
    final out = <OcrLine>[];
    for (final l in ls) {
      if (out.isEmpty) {
        out.add(l);
        continue;
      }
      final p = out.last;
      final hh = math.max(p.rect.height, l.rect.height);
      final sameRow = (l.rect.center.dy - p.rect.center.dy).abs() < 0.6 * hh;
      final gap = l.rect.left - p.rect.right;
      if (sameRow && gap < 1.2 * hh && gap > -0.5 * hh) {
        final sep = RegExp(r'[A-Za-z0-9]$').hasMatch(p.text) ? ' ' : '';
        out[out.length - 1] = OcrLine(
            p.rect.expandToInclude(l.rect),
            p.text + sep + l.text,
            math.min(p.score, l.score));
      } else {
        out.add(l);
      }
    }
    return out;
  }

  /// 描摹内容放置中心：板组=板中心；无限画布=当前视口中心。
  ui.Offset _traceAnchor() {
    if (_mode == StudioMode.paged) {
      final sz = _engines[_page].size;
      return sz == ui.Size.zero
          ? const ui.Offset(400, 300)
          : ui.Offset(sz.width / 2, sz.height / 2);
    }
    final vp = _infinite.viewport;
    if (vp == ui.Size.zero) return _infinite.camera.toWorld(vp.center(Offset.zero));
    return _infinite.camera.visibleWorld(vp).center;
  }

  void _jumpBoard(int i) {
    if (!_pages.hasClients) return;
    HapticFeedback.selectionClick();
    final t = i.clamp(0, _engines.length - 1).toInt();
    _pages.animateToPage(
      t,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _runBench() async {
    if (_benchRunning) return;
    setState(() {
      _benchRunning = true;
      _bench = null;
    });
    final res = _mode == StudioMode.paged
        ? await runBenchmark(_engines[_page])
        : await runInfiniteBenchmark(_infinite);
    if (mounted) {
      setState(() {
        _bench = res;
        _benchRunning = false;
      });
    }
  }

  // ================= 模式3（v0.5）：右下角 AI 助理 =================

  /// 跑一次整板任务：真实 AI 已配置则走模型，否则离线演示。
  Future<void> _runAiTask(AiTask task) async {
    if (_ai.busy) return;
    setState(() => _aiMenuOpen = false);
    _overlay.poke();
    final cfg = AiConfig.load();
    final transport =
        cfg != null && cfg.isUsable ? HttpAiTransport(cfg) : null;
    await _ai.runTask(_activeDoc, task, transport: transport);
  }

  void _undoAiEdit() {
    if (!_ai.canUndoAi) return;
    setState(() => _aiMenuOpen = false);
    _ai.undoAi();
  }

  /// 双指轻点：AI 菜单开着先收起；否则呼出/隐藏工具。
  void _onTwoFingerTapAction() {
    if (_aiMenuOpen) {
      setState(() => _aiMenuOpen = false);
      return;
    }
    _overlay.toggle();
  }

  // ================= AI 助理浮钮（左下角 + 手势助手） =================

  static const _aiColor = Color(0xFF9FD8E8);

  Widget _aiAssistant(double safeBottom) {
    // 同时监听 AI 状态与工具浮层：浮层出现时浮钮上移，避免压住粉笔盒。
    return ListenableBuilder(
      listenable: Listenable.merge([_ai, _overlay]),
      builder: (_, __) {
        final busy = _ai.busy;
        return Positioned(
          left: 14,
          bottom: 20 + safeBottom + (_overlay.visible ? 98 : 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_aiMenuOpen && !busy) ...[
                _aiMenu(),
                const SizedBox(height: 10),
              ],
              _aiFab(busy: busy),
            ],
          ),
        );
      },
    );
  }

  /// 按钮指针生命周期：按下武装手势助手（无限画布单指平移），
  /// 期间画布实际被拖过（onAssistConsumed）→ 抬指不算点击、不弹菜单。
  void _onFabPointerDown(PointerDownEvent _) {
    if (_mode != StudioMode.infinite) return;
    _assistConsumed = false;
    _assistPan.value = true;
  }

  void _onFabPointerUp(PointerEvent _) => _assistPan.value = false;

  void _onFabTap() {
    if (_assistConsumed) {
      _assistConsumed = false; // 刚才是按住拖画布，不是点击
      return;
    }
    setState(() => _aiMenuOpen = !_aiMenuOpen);
  }

  Widget _aiFab({required bool busy}) {
    final icon = _aiMenuOpen ? CupertinoIcons.xmark : CupertinoIcons.sparkles;
    return Listener(
      onPointerDown: _onFabPointerDown,
      onPointerUp: _onFabPointerUp,
      onPointerCancel: _onFabPointerUp,
      child: GestureDetector(
        key: const Key('ai-fab'),
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : _onFabTap,
        child: Container(
          width: 50,
          height: 50,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xF0202A24),
            border: Border.all(
              color: busy ? const Color(0xCC9FD8E8) : const Color(0x669FD8E8),
              width: 1.4,
            ),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x66000000), blurRadius: 14, offset: Offset(0, 4)),
            ],
          ),
          alignment: Alignment.center,
          child: busy
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: _aiColor),
                )
              : Icon(icon, size: 22, color: _aiColor),
        ),
      ),
    );
  }

  Widget _aiMenu() {
    final real = AiConfig.load()?.isUsable ?? false;
    return Container(
      width: 208,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: const Color(0xF5232D27),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x339FD8E8)),
        boxShadow: const [
          BoxShadow(
              color: Color(0x73000000), blurRadius: 18, offset: Offset(0, 6)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
            child: Row(
              children: [
                const Text('AI 助理',
                    style: TextStyle(
                        color: _aiColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w600)),
                const Spacer(),
                Text(real ? '已连接模型' : '离线演示',
                    style: const TextStyle(
                        color: Colors.white38, fontSize: 10)),
              ],
            ),
          ),
          _aiMenuItem(
            icon: CupertinoIcons.square_grid_2x2,
            title: '粗稿整理',
            subtitle: '归拢分区 · 拉开间距',
            onTap: () => _runAiTask(AiTask.organize),
          ),
          _aiMenuItem(
            icon: CupertinoIcons.paintbrush,
            title: '粗稿美化',
            subtitle: '框出重点 · 强调结论',
            onTap: () => _runAiTask(AiTask.beautify),
          ),
          if (_ai.canUndoAi)
            _aiMenuItem(
              icon: CupertinoIcons.arrow_uturn_left,
              title: '撤销 AI 修改',
              subtitle: '恢复上一轮改动',
              onTap: _undoAiEdit,
            ),
        ],
      ),
    );
  }

  Widget _aiMenuItem({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        child: Row(
          children: [
            Icon(icon, size: 18, color: const Color(0xCC9FD8E8)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title,
                      style: const TextStyle(
                          color: Colors.white, fontSize: 13.5)),
                  Text(subtitle,
                      style: const TextStyle(
                          color: Colors.white38, fontSize: 10.5)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ================= build =================

  @override
  Widget build(BuildContext context) {
    final surface = _mode == StudioMode.paged
        ? Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onDown,
            onPointerMove: _onMove,
            onPointerUp: _onUp,
            onPointerCancel: _onUp,
            child: PageView.builder(
              controller: _pages,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _engines.length,
              itemBuilder: (_, i) => BoardPage(engine: _engines[i]),
            ),
          )
        : InfiniteView(
            engine: _infinite,
            style: _style,
            onTwoFingerTap: _onTwoFingerTapAction,
            assistPan: _assistPan,
            onAssistConsumed: () => _assistConsumed = true,
          );

    return Container(
      color: const Color(0xFF1B2620),
      child: Listener(
        // 外层监听：任何指针活动（书写 / 点工具按钮）都推迟工具淡出。
        // surface 手势机在它内部、工具浮层也在它内部——按钮点击不会进书写状态机
        //（surface 的 Listener 只包 surface 自身），poke 则全树生效。
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _overlay.poke(),
        onPointerMove: (_) => _overlay.poke(),
        onPointerUp: (_) => _overlay.poke(),
        onPointerCancel: (_) => _overlay.poke(),
        child: Stack(
          children: [
            surface,
            // 工具浮层：顶部菜单栏 + 粉笔盒（双指轻点呼出，5 秒无操作淡出）
            ListenableBuilder(
              listenable: _overlay,
              builder: (_, __) {
                final visible = _overlay.visible;
                return Stack(
                  children: [
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: SafeArea(
                        bottom: false,
                        minimum: const EdgeInsets.only(top: 8),
                        child: _fade(
                          key: const Key('ui-fade-top'),
                          visible: visible,
                          child: TopBar(
                            mode: _mode,
                            onModeChanged: _switchMode,
                            onProjects: _openProjects,
                            onUndo: _undo,
                            onClear: _confirmClear,
                            onShare: _shareAction,
                            // 基准仅 web/调试构建可见（发布版收起来让位分享）
                            onBench:
                                kIsWeb || kDebugMode ? _runBench : null,
                            onSettings: _openSettings,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: SafeArea(
                        top: false,
                        minimum: const EdgeInsets.only(bottom: 6),
                        child: _fade(
                          key: const Key('ui-fade-tray'),
                          visible: visible,
                          child: ListenableBuilder(
                            listenable: _ai,
                            builder: (_, __) => ListenableBuilder(
                              listenable: _infinite,
                              builder: (_, ___) => ChalkTray(
                                mode: _mode,
                                tool: _tool,
                                chalks: _chalkPresets,
                                activeChalk: _chalk,
                                boardCount: _engines.length,
                                currentPage: _page,
                                zoomPercent: _infinite.zoomPercent,
                                onZoomFit: _infinite.zoomToFit,
                                onPickChalk: (i) {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    _chalk = i;
                                    _tool = Tool.chalk;
                                  });
                                },
                                onToggleEraser: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _tool =
                                      _tool == Tool.eraser ? Tool.chalk : Tool.eraser);
                                },
                                onAddBoard: _addBoard,
                                onJumpBoard: _jumpBoard,
                                onImportImage: _importImage,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
            // AI 助理浮钮（左下角，常驻；菜单向上弹出；按住=手势助手）
            _aiAssistant(MediaQuery.paddingOf(context).bottom),
            // 状态浮层（不随工具淡出；工具可见时下移避让）
            ListenableBuilder(
              listenable: _overlay,
              builder: (_, __) {
                final top = _overlay.visible ? 64.0 : 14.0;
                return Stack(
                  children: [
                    Positioned(top: top, left: 0, right: 0, child: _hintChip()),
                    ListenableBuilder(
                      listenable: _ai,
                      builder: (_, __) {
                        final ph = _ai.phase;
                        final n = _ai.note;
                        if (ph == AiPhase.idle && n == null) {
                          return const SizedBox.shrink();
                        }
                        return Positioned(
                          top: top,
                          left: 0,
                          right: 0,
                          child: IgnorePointer(
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 340),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: Colors.black87,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                        color: const Color(0x559FD8E8)),
                                  ),
                                  child: Text(
                                    ph == AiPhase.thinking
                                        ? 'AI 思考中…'
                                        : ph == AiPhase.writing
                                            ? 'AI 书写中…'
                                            : (n ?? 'AI 完成'),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        color: Color(0xFF9FD8E8), fontSize: 12),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    if (_benchRunning || _bench != null)
                      Positioned(
                          top: top, left: 14, right: 90, child: _benchPanel()),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _fade({required Key key, required bool visible, required Widget child}) {
    return AnimatedOpacity(
      key: key,
      duration: visible
          ? const Duration(milliseconds: 150)
          : const Duration(milliseconds: 260),
      curve: Curves.easeOut,
      opacity: visible ? 1.0 : 0.0,
      child: IgnorePointer(ignoring: !visible, child: child),
    );
  }

  Widget _hintChip() {
    // 描摹状态：显眼大卡片（顶部居中，青边框，仿 AI note 样式）
    final ts = _traceStatus;
    if (ts != null) {
      return IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.black87,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF9FD8E8), width: 1.5),
              boxShadow: const [
                BoxShadow(color: Color(0x66000000), blurRadius: 14),
              ],
            ),
            child: Text(ts,
                style: const TextStyle(color: Colors.white, fontSize: 14.5)),
          ),
        ),
      );
    }
    return IgnorePointer(
      child: Center(
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 400),
          opacity: _hintVisible ? 1.0 : 0.0,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(_hintText,
                style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
          ),
        ),
      ),
    );
  }

  Widget _benchPanel() {
    final b = _bench;
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.black87,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0x30FFFFFF)),
        ),
        child: b == null
            ? const Text('⚡ 渲染基准测试运行中…',
                style: TextStyle(color: Colors.white70, fontSize: 13))
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('⚡ 手感渲染基准',
                      style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 14)),
                  const SizedBox(height: 4),
                  Text(
                    '帧耗时 avg ${b.avgMs.toStringAsFixed(1)}ms · p95 ${b.p95Ms.toStringAsFixed(1)}ms · max ${b.maxMs.toStringAsFixed(1)}ms（${b.frames} 帧）',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  Text(
                    b.chunkRendered > 0
                        ? '笔画 ${b.strokeCount} 条 · chunk 渲染 ${b.chunkRendered} 次 / ${b.chunkMs}ms'
                        : '笔画 ${b.strokeCount} 条 · ${b.pointCount} 点 · 全量重绘(undo) ${b.rebuildMs}ms',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const Text('CanvasKit/web 参考值，真机 Impeller 更快',
                      style: TextStyle(color: Colors.white38, fontSize: 10)),
                ],
              ),
      ),
    );
  }
}
