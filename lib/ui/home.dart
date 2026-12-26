import 'dart:async';

import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoIcons, CupertinoPageRoute, CupertinoTheme;
import 'package:flutter/services.dart'
    show HapticFeedback, SystemUiOverlayStyle;
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart'
    show
        kIsWeb,
        kDebugMode,
        defaultTargetPlatform,
        TargetPlatform,
        debugPrint,
        visibleForTesting,
        Listenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../ai/agent_roles.dart';
import '../ai/ai_board_mode.dart';
import '../ai/ai_config.dart';
import '../ai/ai_storage.dart' as kv;
import '../ai/ai_task.dart' show TransformPlan;
import '../ai/board_capture.dart';
import '../ai/board_annotations.dart';
import '../ai/board_observation.dart';
import '../ai/board_skill.dart';
import '../ai/readback_guard.dart';
import '../ai/readback_check.dart';
import '../ai/region_ocr.dart';
import '../perf/perf_trace.dart';
import '../ai/board_transform.dart';
import '../ai/chalk_palette.dart';
import '../ai/intent_executor.dart';
import '../ai/intent_history.dart';
import '../ai/intent_layout.dart';
import '../ai/intent_loop.dart' show IntentLoopResult, StepCommit, StepReport;
import '../ai/intent_plan.dart';
import '../ai/intent_transport.dart';
import '../ai/jev_router.dart';
import '../ai/lesson_strokes.dart';
import '../ai/lesson_tool_transport.dart';
import '../ai/project_observation.dart';
import '../ai/tool_agent.dart';
import '../ai/tool_transport.dart';
import '../ai/verifier.dart';
import '../ai/visual_lesson_transport.dart';
import '../document/board_document.dart';
import '../engine/board_engine.dart';
import '../engine/stroke.dart';
import '../infinite/infinite_engine.dart';
import '../trace/hanzi_strokes.dart';
import '../trace/japanese_strokes.dart';
import '../trace/image_source.dart';
import '../trace/local_ocr.dart';
import '../trace/ocr_language.dart';
import '../trace/text_strokes.dart';
import '../trace/transcribe_gate.dart';
import '../trace/local_skeleton.dart';
import '../trace/ocr_boxes.dart';
import '../trace/trace_mode.dart';
import '../trace/trace_guess.dart';
import '../trace/trace_route.dart';
import '../trace/sketch_edges.dart';
import '../trace/sketch_pipeline.dart';
import '../trace/downsample.dart';
import '../trace/remote_skeleton.dart';
import '../ai/stroke_library.dart' show AiStrokeSpec;
import '../draw/doodle_library.dart' show DoodleLibrary;
import '../draw/doodle_scene.dart' show DoodleScenePlanner;
import '../draw/doodle_player.dart' show DoodlePlayer;
import '../draw/doodle_router.dart' show DoodleRouter, DoodleSeed;
import '../trace/skeleton.dart' as skel;
import '../trace/svg_to_strokes.dart';
import '../trace/vtracer_bridge.dart';
import '../session/project_session.dart';
import '../storage/project_record.dart';
import '../storage/repo_factory.dart' show openDefaultRepo, ProjectRepo;
import 'controllers/export_controller.dart';
import 'brush_settings.dart';
import 'controllers/ai_intent_controller.dart';
import 'controllers/ai_notice.dart';
import 'controllers/session_controller.dart';
import 'controllers/visual_lesson_controller.dart';
import 'app_palette.dart';
import 'appearance.dart';
import 'board_tone.dart';
import 'board_thumb.dart';
import 'bench.dart';
import 'board_page.dart';
import 'chalk_presets.dart';
import 'chalk_theme.dart';
import 'chalk_tray.dart';
import 'chrome/chrome.dart';
import 'compact_dock.dart';
import 'gestures/pointer_arbiter.dart';
import 'lab_flags.dart';
import '../infinite/infinite_view.dart';
import 'pages/ai_notice_details_sheet.dart';
import 'pages/board_sheet.dart';
import 'pages/chalk_edit_sheet.dart';
import 'pages/doodle_sheet.dart';
import 'pages/intent_sheet.dart';
import 'pages/projects_page.dart';
import 'pages/guide_page.dart';
import 'pages/settings_page.dart';
import 'pressable.dart';
import 'pages/trace_sheet.dart';
import 'pages/visual_explanation_page.dart';
import 'sheets/sheet_app.dart';
import 'studio_mode.dart';

/// 首次进入空画板的上手提示是否已读（本机）。
const String kOnboardingHintSeenKey = 'onboarding.canvas_hint.v1';

/// 壳层：安静的顶栏 + 常驻粉笔槽 + 两种画布 surface。
///
/// 模式1（板组）与模式2（无限画布）各自的指针状态机在各自 surface 内，
/// 互不共享状态——解耦规则①：模式之间零感知。
/// 工具不再自动隐藏、也不再靠双指轻点呼出：粉笔槽永远在底部，
/// 位置可预期，创作节奏不交给计时器。
class ChalkboardHome extends StatefulWidget {
  const ChalkboardHome({super.key});

  /// 测试注入：替换默认项目仓库（用于"启动恢复前落笔"等回归）。
  @visibleForTesting
  static Future<ProjectRepo> Function()? debugRepoOpener;

  /// 测试注入：替换画图 / 图解的流式传输（不联网）。
  @visibleForTesting
  static VisualLessonTransport Function(AiConfig config)?
      debugLessonTransport;

  /// 测试注入：替换「当前板」意图通道（脚本化返回计划，不联网）。
  @visibleForTesting
  static IntentTransport Function(AiConfig config)? debugIntentTransport;

  /// 测试注入：替换工具调用通道（脚本化返回工具调用，不联网）。
  @visibleForTesting
  static ToolTransport Function(AiConfig config)? debugToolTransport;

  /// 测试注入：替换结果校验者（脚本化结论，不联网）。
  @visibleForTesting
  static BoardVerifier Function(AiConfig config)? debugVerifier;

  /// 测试注入：替换 JEV 路由（脚本化结论，不联网）。
  @visibleForTesting
  static JevRoute? Function(String text)? debugJevRoute;

  @override
  State<ChalkboardHome> createState() => _ChalkboardHomeState();
}

class _ChalkboardHomeState extends State<ChalkboardHome> {
  // ---- 模式1：板组 ----
  final List<BoardEngine> _engines = [];

  /// 板组 PageController。切到无限画布时 PageView 会被卸载；再切回板组时
  /// 必须用「当前 _page」作为 initialPage 重新挂载，否则 PageView 会从第 1 块
  /// 开始显示，而 _page 还停在原来的板，落笔会写到看不见的那块板上。
  PageController _pages = PageController();

  // ---- 模式2：无限画布（懒初始化，壳层只持引用） ----
  late final InfiniteEngine _infinite = InfiniteEngine();

  // ---- 顶部状态条（描摹/导出等非 AI 操作） ----
  String? _traceStatus;
  Timer? _traceTimer;

  // ---- AI 助理提示（A 工作态 / B 结果态 / C 异常态） ----
  AiNotice? _aiNotice;
  Timer? _aiNoticeTimer;
  Timer? _aiWorkShowTimer;
  Timer? _aiTerminalDelayTimer;
  AiWorkPhase? _aiWorkPhase;
  DateTime? _aiWorkVisibleAt;
  String _aiRunText = '';

  /// 异常提示里的「重试」：画图 / 图解失败时重跑同一句（意图流程直接重开面板）。
  void Function()? _aiRetry;

  /// 流式「画图 / 图解」：直接落在当前板，状态给字幕条与工具坞。
  final VisualLessonController _lesson = VisualLessonController();

  // ---- AI 助理 ----

  /// 首次进入空画板的上手提示（读完或第一次落笔后不再出现）。
  bool _showOnboarding = false;

  /// 按需粉笔盒是否展开。默认收起，选完自动关。
  bool _trayOpen = false;

  /// 显式专注：隐藏顶栏与工具坞，只留底部恢复把手。无计时器、不自动退出。
  bool _focusMode = false;

  /// 画布子树的全局 key。专注模式切换会换掉外层容器（ChromePage ↔ Container），
  /// 没有它画布整棵重建：PageView 回到 initialPage，板组跳回第一块黑板。
  final GlobalKey _canvasKey = GlobalKey(debugLabel: 'canvas');

  /// 当前板是否为空（「更多」里的「清空当前板」据此出现）。
  /// 导航栏菜单在构建期定型，文档从空变非空（或反过来）时要重建一次页面。
  BoardDocument? _watchedDoc;
  bool _watchedEmpty = true;

  /// 撤销 / 重做的可用态：跟着当前文档走（手绘一落笔就要亮起来）。
  final ValueNotifier<bool> _canUndo = ValueNotifier(false);
  final ValueNotifier<bool> _canRedo = ValueNotifier(false);
  late final Listenable _undoRedo = Listenable.merge([_canUndo, _canRedo]);

  // ---- 手势助手（v0.7）：按住专注把手 + 画布触点 = 单指平移/双指缩放/翻板 ----
  final ValueNotifier<bool> _assistPan = ValueNotifier<bool>(false);
  bool _assistConsumed = false;

  /// 画布上此刻按着的指针（书写 / 导航 / 手掌都算）。
  /// 把手只在画布空闲时生效：书写中碰到把手多半是手掌或另一根手指的误触。
  final Set<int> _canvasPointers = <int>{};
  bool _focusPressIgnored = false;

  /// 粉笔盒预设：用户可增删改，持久化在 `chalk.presets.v1`
  /// （原生 shared_preferences / web localStorage）。默认 7 支与旧版一致。
  late List<ChalkPreset> _presets = loadChalkPresets();

  StudioMode _mode = StudioMode.paged;

  /// 启动时的模式快照：用于判断启动窗口里用户是否手动切过模式
  /// （`_switchMode` 会同时写全局偏好，不能拿 loadStudioMode() 当基准）。
  StudioMode _bootMode = StudioMode.paged;
  Tool _tool = Tool.chalk;
  int _chalk = 1; // 默认白·中
  int _page = 0;
  BenchResult? _bench;
  bool _benchRunning = false;
  bool _infiniteSeeded = false;

  // ---- 会话持久化（M2）：自动保存 + 杀 App 重启恢复 ----
  final SessionController _sessionCtl = SessionController();
  ProjectSession? get _session => _sessionCtl.session;
  static const _export = ExportController();
  final BoardAnnotationCache _annotations = BoardAnnotationCache();
  final RegionOcrProducer _regionOcr = RegionOcrProducer();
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

  // ---- 模式1手势机：单指/笔=书写；双指拖动=切板 ----
  // 判定在 [PointerArbiter] 里（与无限画布共用一份），这里只提供板组的动作。
  double _flipBase = 0;
  double _flipCentroid0 = 0;

  // 导航（切板）在任一指位移 >12pt 后才武装，武装瞬间以当前位置为基线——画布零跳动。
  static const double _navArmThreshold = 12.0;

  @override
  void initState() {
    super.initState();
    PerfTrace.mark('initState');
    _lesson.addListener(_onLessonChanged);
    canvasTopBarMode.addListener(_onCanvasTopBarModeChanged);
    boardTone.addListener(_onBoardToneChanged);
    for (var i = 0; i < 5; i++) {
      _engines.add(BoardEngine(id: i));
    }
    _mode = loadStudioMode();
    _bootMode = _mode;
    _showOnboarding = kv.read(kOnboardingHintSeenKey) != '1';
    _pages.addListener(_onPagesChanged);
    // 会话恢复必须排在首帧之后：磁盘读取/JSON 解码再快，也不该和首帧
    // 抢同一帧。恢复是异步的，启动窗口内用户落的笔迹会被合并而不是覆盖。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      PerfTrace.firstFrame();
      if (mounted && _session == null) unawaited(_sessionInit());
    });
    // web 预览自动化：?mode=infinite / ?bench=1|2 / ?ai=1
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (!mounted || !kIsWeb) return;
      final qp = Uri.base.queryParameters;
      if (qp['mode'] == 'infinite' || qp['bench'] == '2') {
        setState(() => _mode = StudioMode.infinite);
        await Future<void>.delayed(const Duration(milliseconds: 400));
        if (mounted && qp['mode'] == 'infinite') _ensureInfiniteSeeded();
      }
      if (qp['bench'] == '1' || qp['bench'] == '2') {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (mounted) _runBench();
      }
      if (qp['traceimg'] != null) {
        // v0.6 自动化验收：从同源路径拉图走描摹管线。
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (mounted) await _traceTestImage(qp['traceimg']!);
      }
      if (qp['tracesheet'] != null) {
        // 视觉验收：打开描摹任务 sheet，但不写入文档。
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (!mounted) return;
        try {
          final resp = await http.get(Uri.parse(qp['tracesheet']!));
          if (resp.statusCode == 200) {
            await _openTraceSheet(resp.bodyBytes, apply: false);
          }
        } catch (e) {
          debugPrint('[trace] sheet QA 失败: $e');
        }
      }
      if (qp['qa_text'] != null) {
        // 自动化验收：直接把文本走誊写字形管线落笔（不经 OCR）。
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (mounted) await _qaTextPreview(qp['qa_text']!);
      }
      if (qp['settings'] == '1') {
        // v0.4 自动化验收/直达：打开设置页（AI 配置表单）。
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (mounted) _openSettings();
      }
    });
  }

  void _onCanvasTopBarModeChanged() {
    if (mounted) setState(() {});
  }

  void _onBoardToneChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    canvasTopBarMode.removeListener(_onCanvasTopBarModeChanged);
    boardTone.removeListener(_onBoardToneChanged);
    _watchedDoc?.removeListener(_onWatchedDocChanged);
    _lifecycle.dispose();
    _traceTimer?.cancel();
    _aiNoticeTimer?.cancel();
    _aiWorkShowTimer?.cancel();
    _aiTerminalDelayTimer?.cancel();
    _lesson.dispose();
    _sessionCtl.dispose();
    _pages.dispose();
    for (final e in _engines) {
      e.dispose();
    }
    _infinite.dispose();
    _assistPan.dispose();
    _canUndo.dispose();
    _canRedo.dispose();
    super.dispose();
  }

  StrokeStyle get _style => _tool == Tool.eraser
      ? const StrokeStyle.eraser()
      : _presets[_chalk.clamp(0, _presets.length - 1)].style;

  BoardDocument get _activeDoc {
    if (_mode != StudioMode.paged) return _infinite.doc;
    final i = _page.clamp(0, _engines.length - 1);
    return _engines[i].doc;
  }

  /// 订阅当前板：「空 ↔ 非空」翻转时重建页面（菜单项要跟着变）；
  /// 撤销 / 重做的可用态同步给工具坞（手绘一落笔就要亮起来）。
  void _watchActiveDoc() {
    final doc = _activeDoc;
    if (identical(doc, _watchedDoc)) return;
    _watchedDoc?.removeListener(_onWatchedDocChanged);
    _watchedDoc = doc;
    _watchedEmpty = doc.isEmpty;
    _canUndo.value = doc.canUndo;
    _canRedo.value = doc.canRedo;
    doc.addListener(_onWatchedDocChanged);
  }

  void _onWatchedDocChanged() {
    final doc = _watchedDoc;
    if (doc == null) return;
    // 书写过程中文档通知很密：只在可用态真的变了才通知工具坞。
    if (doc.canUndo != _canUndo.value) _canUndo.value = doc.canUndo;
    if (doc.canRedo != _canRedo.value) _canRedo.value = doc.canRedo;
    final empty = doc.isEmpty;
    if (empty == _watchedEmpty) return;
    _watchedEmpty = empty;
    if (mounted) setState(() {});
  }

  void _ensureInfiniteSeeded() {
    if (_infiniteSeeded) return;
    _infiniteSeeded = true;
    if (_infinite.doc.isEmpty) seedSpreadScribbles(_infinite.doc);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _infinite.zoomToFit();
    });
  }

  void _onPagesChanged() {
    if (!_pages.hasClients) return;
    final p = _pages.page;
    if (p != null) {
      final r = p.round();
      if (r != _page && mounted) {
        setState(() => _page = r);
        _session?.onPageChanged(r);
      }
    }
  }

  /// 从无限画布切回板组时，PageView 是重新挂载的：换一个以 [_page]
  /// 为 initialPage 的 controller，保证可见板与落笔目标一致、不闪回第 1 块。
  void _remountPageControllerAtCurrent() {
    final target = _page.clamp(0, _engines.isEmpty ? 0 : _engines.length - 1);
    final old = _pages;
    old.removeListener(_onPagesChanged);
    _pages = PageController(initialPage: target);
    _pages.addListener(_onPagesChanged);
    // 旧 PageView 在下一帧重建后才会摘掉 old 的 client；等帧结束再释放。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      old.dispose();
    });
  }

  void _switchMode(StudioMode m) {
    if (m == _mode) return;
    final from = _mode;
    saveStudioMode(m); // 无持久化仓库时的兜底；有项目时同时写入项目
    HapticFeedback.selectionClick();
    _closeFloating();
    if (from == StudioMode.infinite && m == StudioMode.paged) {
      _remountPageControllerAtCurrent();
    }
    setState(() => _mode = m);
    _session?.onModeChanged(m == StudioMode.infinite);
    // 持久化时代不再种子演示涂鸦（原行为：空无限画布切换即播种）；
    // 演示内容仅保留给 ?mode=infinite 自动化入口。
  }

  // ---- 紧凑工具坞 / 按需粉笔盒 ----

  void _dismissFloating() {
    if (!_trayOpen) return;
    setState(_closeFloating);
  }

  void _closeFloating() {
    _trayOpen = false;
  }

  void _toggleTray() {
    HapticFeedback.selectionClick();
    setState(() => _trayOpen = !_trayOpen);
  }

  void _pickChalk(int i) {
    HapticFeedback.selectionClick();
    setState(() {
      _chalk = i;
      _tool = Tool.chalk;
      _trayOpen = false;
    });
  }

  void _persistPresets() => saveChalkPresets(_presets);

  /// 打开粉笔编辑器：[index] 为 null = 新增（复制当前粉笔）。
  void _openChalkEditor({int? index}) {
    HapticFeedback.selectionClick();
    setState(() => _trayOpen = false);
    final isNew = index == null;
    final initial = isNew
        ? _presets[_chalk.clamp(0, _presets.length - 1)]
        : _presets[index];
    final canDelete = !isNew && _presets.length > kChalkPresetMin;
    // 自动保存会多次回调：新增时第一次落成“新下标”，后续更新同一支，
    // 不能每次都当成新增再 append 一份。
    int? savedIndex = index;
    void savePreset(ChalkPreset p) {
      if (savedIndex == null) {
        if (_presets.length >= kChalkPresetMax) return;
        _applyPreset(p, null);
        savedIndex = _presets.length - 1;
      } else {
        _applyPreset(p, savedIndex);
      }
    }

    showChromeNativeSheet<void>(
      context,
      entrypoint: chromeSheetEntrypoint,
      payload: chromeSheetPayloadFor('chalkEdit', {
        'preset': initial.toJson(),
        'isNew': isNew,
        'canDelete': canDelete,
        'canReset': true,
      }),
      onRequest: (name, args) async {
        switch (name) {
          case 'chalkEdit.save':
            final p = ChalkPreset.fromJson((args as Map)['preset']);
            if (p != null) savePreset(p);
          case 'chalkEdit.delete':
            if (index != null) _deletePreset(index);
          case 'chalkEdit.reset':
            _resetPresets();
        }
        return null;
      },
      detents: const [0.6, 1.0],
      // 原生面板停在内容高度（浮在板面上的玻璃卡）；上拉到全高时 iOS 26 会把玻璃变不透明。
      sizeToContent: true,
      builder: (ctx) => ChalkEditSheet(
        initial: initial,
        isNew: isNew,
        canDelete: canDelete,
        onSave: savePreset,
        onDelete: isNew ? null : () => _deletePreset(index),
        onResetDefaults: _resetPresets,
        onClose: () => Navigator.of(ctx).pop(),
      ),
    );
  }

  void _applyPreset(ChalkPreset p, int? index) {
    setState(() {
      final next = List<ChalkPreset>.of(_presets);
      if (index == null) {
        if (next.length >= kChalkPresetMax) return; // 满了就不加
        next.add(p);
        _chalk = next.length - 1;
      } else {
        next[index] = p;
        _chalk = index;
      }
      _presets = next;
      _tool = Tool.chalk;
    });
    _persistPresets();
  }

  void _deletePreset(int index) {
    setState(() {
      final next = List<ChalkPreset>.of(_presets)..removeAt(index);
      _presets = next;
      _chalk = _chalk.clamp(0, next.length - 1);
    });
    _persistPresets();
  }

  void _resetPresets() {
    setState(() {
      _presets = List<ChalkPreset>.of(kDefaultChalkPresets);
      _chalk = 1;
      _tool = Tool.chalk;
    });
    _persistPresets();
  }

  void _toggleEraser() {
    HapticFeedback.selectionClick();
    setState(() {
      _tool = _tool == Tool.eraser ? Tool.chalk : Tool.eraser;
      _trayOpen = false;
    });
  }

  /// 显式专注：收起所有浮层，隐藏顶栏与工具坞；退出前不自动恢复。
  void _enterFocus() {
    HapticFeedback.mediumImpact();
    setState(() {
      _focusMode = true;
      _trayOpen = false;
    });
  }

  void _exitFocus() {
    HapticFeedback.lightImpact();
    setState(() => _focusMode = false);
  }

  void _openProjects() {
    _dismissFloating();
    final s = _session;
    Navigator.of(context).push(CupertinoPageRoute(
      builder: (_) => ProjectsPage(
        multiProject: true,
        currentId: s?.currentId,
        loadList: () async => s?.repo.listAll() ?? const <ProjectMeta>[],
        loadTrash: () async =>
            s?.repo.listTrashed() ?? const <TrashedProject>[],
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
    _dismissFloating();
    Navigator.of(context)
        .push(CupertinoPageRoute(builder: (_) => const SettingsPage()));
  }

  void _openGuide() {
    _dismissFloating();
    Navigator.of(context).push(
      CupertinoPageRoute(builder: (_) => const GuidePage(backLabel: '画布')),
    );
  }

  /// 顶栏标题：项目名。叫法约定：项目 = 一块「黑板」（我的黑板），
  /// 项目里的页 = 「板」——界面文案里不要把页也叫成「黑板」。
  String get _projectTitle => _session?.meta?.name ?? '我的黑板';

  /// 标题 / 板信息：模式与板的唯一入口。
  Future<void> _openBoardSheet() async {
    _dismissFloating();
    await showChromeNativeSheet<void>(
      context,
      entrypoint: chromeSheetEntrypoint,
      payload: chromeSheetPayloadFor('board', {
        'mode': _mode.name,
        'page': _page,
        'boardCount': _engines.length,
        'zoomPercent': _infinite.zoomPercent,
        'boards': [for (final e in _engines) encodeBoardForSheet(e.doc)],
      }),
      onRequest: (name, args) async {
        final a = args is Map ? args : const <String, Object?>{};
        switch (name) {
          case 'board.mode':
            _switchMode(StudioMode.values
                .firstWhere((m) => m.name == a['mode'], orElse: () => _mode));
          case 'board.jump':
            _jumpBoard(a['index'] as int? ?? _page);
          case 'board.add':
            _addBoard();
          case 'board.zoomFit':
            _infinite.zoomToFit();
        }
        return null;
      },
      detents: const [0.5, 1.0],
      // 原生面板停在内容高度（浮在板面上的玻璃卡）；上拉到全高时 iOS 26 会把玻璃变不透明。
      sizeToContent: true,
      builder: (ctx) => BoardSheet(
        mode: _mode,
        page: _page,
        boardCount: _engines.length,
        docs: [for (final e in _engines) e.doc],
        zoomPercent: _infinite.zoomPercent,
        onClose: () => Navigator.of(ctx).pop(),
        onMode: (m) {
          Navigator.of(ctx).pop();
          _switchMode(m);
        },
        onJumpBoard: (i) {
          Navigator.of(ctx).pop();
          _jumpBoard(i);
        },
        onAddBoard: () {
          Navigator.of(ctx).pop();
          _addBoard();
        },
        onZoomFit: () {
          Navigator.of(ctx).pop();
          _infinite.zoomToFit();
        },
      ),
    );
  }

  /// 「更多」菜单：文档操作、描摹与验证入口。
  List<ChromeMenuItem> _moreMenuItems() => [
        ChromeMenuItem(
          title: '照片描摹',
          icon: CupertinoIcons.photo,
          onSelected: () {
            _dismissFloating();
            _importImage();
          },
        ),
        ChromeMenuItem(
          title: '画一张涂鸦',
          icon: CupertinoIcons.paintbrush,
          onSelected: () => _afterMenu(_openDoodleSheet),
        ),
        if (kLabFeatures)
          ChromeMenuItem(
            title: '板书讲解实验',
            icon: CupertinoIcons.play_circle,
            onSelected: () => _afterMenu(_openOfflineLesson),
          ),
        ChromeMenuItem(
          title: '使用说明',
          icon: CupertinoIcons.question_circle,
          onSelected: () => _afterMenu(() async => _openGuide()),
        ),
        if (kIsWeb || kDebugMode)
          ChromeMenuItem(
            title: '渲染基准',
            icon: CupertinoIcons.bolt_fill,
            onSelected: () {
              _dismissFloating();
              _runBench();
            },
          ),
        if (!_activeDoc.isEmpty)
          ChromeMenuItem(
            title: '清空当前板',
            icon: CupertinoIcons.trash,
            destructive: true,
            onSelected: () => _afterMenu(_confirmClear),
          ),
      ];

  /// 菜单项回调：收起粉笔盒，等动作表退场后再执行——两层 modal 路由叠在一起时，
  /// 后弹出的那层会可见但不可点（web 上还会抛框架异常）。
  Future<void> _afterMenu(Future<void> Function() action) async {
    _dismissFloating();
    await Future<void>.delayed(const Duration(milliseconds: 320));
    if (mounted) await action();
  }

  /// 清板是破坏性操作（撤销栈随 clear 一起清空）：HIG 要求确认。
  Future<void> _confirmClear() async {
    final paged = _mode == StudioMode.paged;
    final i = await showChromeAlert(
      context,
      title: paged ? '清空第 ${_page + 1} 块板？' : '清空无限画布？',
      message: paged
          ? '第 ${_page + 1} 块板上的所有笔迹都会被移除，其他板不受影响。此操作不可撤销。'
          : '无限画布上的所有笔迹都会被移除。此操作不可撤销。',
      actions: const [
        ChromeAlertAction(title: '取消', style: ChromeAlertActionStyle.cancel),
        ChromeAlertAction(
            title: '清空当前板', style: ChromeAlertActionStyle.destructive),
      ],
    );
    if (i != 1) return;
    HapticFeedback.mediumImpact();
    _clear();
  }

  // ---- Quick Draw 涂鸦（纯离线，逐笔写进当前文档） ----

  /// 最近一次涂鸦可被「换一张」替换；用户一落笔就失效，避免误撤用户笔迹。
  bool _doodleReplaceable = false;

  /// 最近一次涂鸦的查询词（「让 AI 排场景」预填用）。
  String _doodleLastQuery = '';

  /// 每个类别最近画过的样本序号：连续画同一类时避开，别让用户总看到同一张。
  final Map<String, Set<int>> _doodleRecent = {};

  /// 「让 AI 排场景」每次执行的种子序号：同一句连发几次也不会拿到同一张。
  int _intentSceneRoll = math.Random().nextInt(1 << 20);

  /// 最近几轮 AI 操作（内存态，最多 3 轮；切换项目清空）。
  final IntentHistory _intentHistory = IntentHistory();

  /// 「画一张」输入 sheet。关闭/换一张由 sheet 自己管理，这里只负责落笔。
  Future<void> _openDoodleSheet() async {
    _dismissFloating();
    _doodleReplaceable = false;
    final aiReady = AiConfig.load()?.isUsable ?? false;
    var askAi = false;
    await showChromeNativeSheet<void>(
      context,
      entrypoint: chromeSheetEntrypoint,
      payload: chromeSheetPayloadFor('doodle', {'aiAvailable': aiReady}),
      onRequest: (name, args) async {
        final a = args is Map ? args : const <String, Object?>{};
        switch (name) {
          case 'doodle.draw':
            unawaited(_drawDoodle(a['text'] as String, a['roll'] as int,
                replace: a['replace'] == true));
          case 'doodle.askAi':
            askAi = true;
        }
        return null;
      },
      detents: const [1.0],
      // 原生面板停在内容高度（浮在板面上的玻璃卡）；上拉到全高时 iOS 26 会把玻璃变不透明。
      sizeToContent: true,
      builder: (ctx) => DoodleSheet(
        onDraw: _drawDoodle,
        onClose: () => Navigator.of(ctx).pop(),
        onAskAi: aiReady
            ? () {
                // 回落路径也统一由下面等面板退场后再开下一个 sheet——
                // 不能在 pop 后立刻 push（两层 modal 叠在一起）。
                askAi = true;
                Navigator.of(ctx).pop();
              }
            : null,
      ),
    );
    // 「让 AI 排场景」：等这张面板退场再开下一张（UIKit 不在退场动画里叠新面板；
    // 回落路径的 Flutter sheet 同样需要等退场动画走完）。
    if (askAi && mounted) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (mounted) await _openIntentSheet(
        initialText: _doodleLastQuery,
        initialMode: AiBoardMode.draw,
      );
    }
  }

  /// 语义路由 → 抽样 → 生成笔画 → 复用描摹写入管线。
  /// 不清空用户笔迹；多次「换一张」按 seed 换样本、姿态与落点。
  Future<void> _drawDoodle(String query, int roll,
      {bool replace = false}) async {
    _doodleLastQuery = query;
    if (replace && _doodleReplaceable) {
      if (_mode == StudioMode.paged) {
        _engines[_page].removeLastStroke();
      } else {
        _infinite.undo();
      }
    }
    final router = await DoodleRouter.load();
    final match = router.resolve(query);
    if (match == null) {
      _setTrace('没找到「$query」的画法，换个词试试', holdSeconds: 5);
      return;
    }
    final lib = await DoodleLibrary.load();
    if (!lib.has(match.name)) {
      _setTrace('「${match.zh}」暂时没有可用的手绘样本', holdSeconds: 5);
      return;
    }
    final seed = DoodleSeed(DoodleSeed.hash(query, roll: roll));
    final count = lib.sampleCount(match.name);
    final recent = _doodleRecent.putIfAbsent(match.name, () => <int>{});
    final index = seed.pickSample(count, avoid: recent);
    recent.add(index);
    if (recent.length > 24) recent.remove(recent.first);
    final sample = lib.sample(match.name, index);
    if (sample == null || sample.strokes.isEmpty) {
      _setTrace('这张样本是空的，换一张试试', holdSeconds: 5);
      return;
    }

    final box = _traceContentBox();
    final side = math.min(box.width, box.height) * 0.62;
    final anchor = _traceAnchor();
    final center = ui.Offset(
      anchor.dx + seed.offsetX * box.width,
      anchor.dy + seed.offsetY * box.height,
    );
    final wanted =
        ui.Rect.fromCenter(center: center, width: side, height: side);
    // 避开已有笔迹（含上一次涂鸦），放不下才告警。
    final placed = IntentLayout.placeAll(
      desired: [wanted],
      area: _placementArea(),
      occupied: _occupiedRects(),
    );
    final target = placed.rects.first;
    final strokeSize = (target.shortestSide * 0.007).clamp(1.6, 4.5);

    final result = DoodlePlayer.build(
      sample: sample,
      target: target,
      seed: seed,
      strokeSize: strokeSize,
      label: '粉笔涂鸦 · ${match.zh}',
    );
    HapticFeedback.selectionClick();
    await _applyTraceResult(result, groupUndo: true);
    _doodleReplaceable = true;
    if (placed.hasOverlap) {
      _setTrace('空位不足：这张可能压到已有笔迹', holdSeconds: 5);
    }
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

  Future<ProjectMeta?> _createProject(String name, bool infiniteMode) async {
    final s = _session;
    if (s == null) return null;
    final rec = await s.createProject(name, infiniteMode: infiniteMode);
    if (rec == null) return null;
    s.adopt(rec);
    _restoreProject(rec);
    if (mounted) setState(() {});
    return rec.meta;
  }

  Future<ProjectMeta?> _renameProject(String id, String name) async {
    final s = _session;
    if (s == null) return null;
    try {
      final m = await s.repo.rename(id, name);
      if (s.currentId == id) {
        // 当前项目的标题随重命名立即更新，别等下一次恢复。
        s.meta = m;
        if (mounted) setState(() {});
      }
      return m;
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
    final singleLabel = _mode == StudioMode.paged ? '分享这块板' : '分享画布内容';
    final hasMoreBoards = _mode == StudioMode.paged && _engines.length > 1;
    final filledBoards = _engines.where((e) => e.doc.strokes.isNotEmpty).length;
    await showChromeMenu(
      context,
      items: [
        ChromeMenuItem(title: singleLabel, onSelected: _exportSingle),
        ChromeMenuItem(
          title:
              _mode == StudioMode.paged ? '分享透明背景 PNG（当前板）' : '分享透明背景 PNG（画布）',
          onSelected: _exportTransparent,
        ),
        if (hasMoreBoards)
          ChromeMenuItem(
            title: '分享全部板（${_engines.length} 张）',
            onSelected: _exportAllBoards,
          ),
        if (_mode == StudioMode.paged && filledBoards > 0)
          ChromeMenuItem(
            title: '导出 PDF（全部板 · $filledBoards 页）',
            onSelected: _exportPdf,
          ),
        if (_canSavePhotos)
          ChromeMenuItem(
            title: _mode == StudioMode.paged ? '存入「照片」（当前板）' : '存入「照片」',
            onSelected: _exportSavePhotos,
          ),
      ],
    );
  }

  Future<void> _exportSingle() async {
    _setTrace('正在导出…', holdSeconds: 8);
    final name =
        _mode == StudioMode.paged ? '粉笔黑板-板${_page + 1}.png' : '粉笔黑板-画布.png';
    final r = await _export.single(_activeDoc, name: name);
    if (!mounted) return;
    _setTrace(null);
    if (r.error == 'empty') _toast('这块板还没有内容');
    if (r.error == 'share') _toast('分享未能完成（检查系统分享是否可用）', error: true);
  }

  Future<void> _exportTransparent() async {
    _setTrace('正在导出…', holdSeconds: 8);
    final name = _mode == StudioMode.paged
        ? '粉笔黑板-板${_page + 1}-透明.png'
        : '粉笔黑板-画布-透明.png';
    final r = await _export.single(_activeDoc, name: name, transparent: true);
    if (!mounted) return;
    _setTrace(null);
    if (r.error == 'empty') _toast('这块板还没有内容');
    if (r.error == 'share') _toast('分享未能完成（检查系统分享是否可用）', error: true);
  }

  /// 全部非空板合成一份 PDF：一板一页，页尺寸随内容比例。
  Future<void> _exportPdf() async {
    final docs = <BoardDocument>[
      for (final e in _engines)
        if (e.doc.strokes.isNotEmpty) e.doc
    ];
    if (docs.isEmpty) {
      _toast('所有板都是空的');
      return;
    }
    _setTrace('正在合成 PDF（${docs.length} 页）…', holdSeconds: 20);
    final r = await _export.pdf(docs);
    if (!mounted) return;
    _setTrace(null);
    if (r.error == 'empty') _toast('所有板都是空的');
    if (r.error == 'render') _toast('导出失败：没有可用的页面', error: true);
    if (r.error == 'share') _toast('分享未能完成（检查系统分享是否可用）', error: true);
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
    final r = await _export.all(
      [for (final i in nonEmpty) _engines[i].doc],
      [for (final i in nonEmpty) '粉笔黑板-板${i + 1}.png'],
    );
    if (!mounted) return;
    _setTrace(null);
    if (r.error == 'share') _toast('分享未能完成（检查系统分享是否可用）', error: true);
  }

  Future<void> _exportSavePhotos() async {
    _setTrace('正在导出…', holdSeconds: 8);
    final r = await _export.savePhotos(_activeDoc);
    if (!mounted) return;
    _setTrace(null);
    if (r.error == 'empty') {
      _toast('这块板还没有内容');
    } else if (r.error == 'photos') {
      _toast('存入照片失败（可能没有相册权限）', error: true);
    } else if (r.ok) {
      HapticFeedback.selectionClick();
      _toast('已存入「照片」');
    }
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    showChromeToast(context, msg, error: error);
  }

  // ================= 模式1手势机 =================

  late final PointerArbiter _arbiter = PointerArbiter(
    navArmThreshold: _navArmThreshold,
    onStrokeBegin: (e) {
      _doodleReplaceable = false; // 用户一落笔，涂鸦就不再是「最后一步」
      _engines[_page].beginStroke(
        e.position,
        _pressureOf(e),
        _style,
        simulatedPressure: e.kind != PointerDeviceKind.stylus,
      );
    },
    onStrokeExtend: (e) =>
        _engines[_page].extendStroke(e.position, _pressureOf(e)),
    onStrokeEnd: () => _engines[_page].endStroke(),
    onStrokeCancel: () => _engines[_page].cancelActive(),
    onNavStart: (pairCentroid, _) => _startFlip(pairCentroid),
    onNavUpdate: (c, span) {
      if (_arbiter.touchCount >= 2 && _pages.hasClients) {
        final dx = _flipCentroid0 - c.dx;
        final pos = _pages.position;
        final target = (_flipBase + dx)
            .clamp(pos.minScrollExtent, pos.maxScrollExtent)
            .toDouble();
        pos.jumpTo(target);
      }
    },
    onNavEnd: _settleFlip,
    assistArmed: () => _assistPan.value,
    onAssistDown: (e) {
      // 板组手势助手（v0.7.3）：按住专注把手 + 单指左右拖 = 切换板组。
      _assistDragPage = _page;
      _assistDragX = e.position.dx.round();
      _assistConsumed = true; // 这次把手按压算手势助手，不算点击（不退出专注）
      return true;
    },
    onAssistMove: (e) {
      final dx = e.position.dx - _assistDragX!;
      if (dx.abs() >= 96) {
        final dir = dx < 0 ? 1 : -1; // 左拖=下一块，右拖=上一块
        final target = (_assistDragPage + dir).clamp(0, _engines.length - 1);
        if (target != _assistDragPage) _jumpBoard(target);
        _assistDragPage = target;
        _assistDragX = e.position.dx.round();
      }
    },
    onAssistUp: () {
      _assistDragX = null;
    },
    // 粉笔延迟落笔（双指歧义只出现在它身上）；板擦要「落点即擦」不能延迟。
    canDeferStroke: () => !_style.eraser,
  );

  double _pressureOf(PointerEvent e) {
    if (e.kind == PointerDeviceKind.stylus) {
      return e.pressure <= 0 ? 0.5 : e.pressure.clamp(0.08, 1.0).toDouble();
    }
    return 0.5;
  }

  /// 武装切板：以第二指落下时的质心为基线，第一根手指的位移不会在武装瞬间丢掉。
  void _startFlip(Offset? pairCentroid) {
    _flipBase = _pages.hasClients ? _pages.position.pixels : 0.0;
    _flipCentroid0 = pairCentroid?.dx ?? _arbiter.touchCentroid.dx;
  }

  /// 松手落位：拖过 20% 页宽就翻一页，否则回弹。
  void _settleFlip() {
    if (!_pages.hasClients) return;
    final pos = _pages.position;
    final pageW = pos.viewportDimension;
    final cur = _pages.page ?? _page.toDouble();
    final moved = pos.pixels - _flipBase;
    var target = cur.round();
    if (moved.abs() > pageW * 0.2) {
      target = (cur + (moved > 0 ? 1 : -1)).round();
    }
    final clamped = target.clamp(0, _engines.length - 1).toInt();
    _pages.animateToPage(
      clamped,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  // ================= 跨模式动作 =================

  void _undo() {
    if (_mode == StudioMode.paged) {
      if (!_engines[_page].canUndo) return;
    } else {
      if (!_infinite.canUndo) return;
    }
    HapticFeedback.lightImpact();
    if (_mode == StudioMode.paged) {
      _engines[_page].removeLastStroke();
    } else {
      _infinite.undo();
    }
    if (mounted) setState(() {}); // 刷新工具坞撤销/重做可用态
  }

  void _redo() {
    if (_mode == StudioMode.paged) {
      if (!_engines[_page].canRedo) return;
      _engines[_page].redoLastStroke();
    } else {
      if (!_infinite.canRedo) return;
      _infinite.redo();
    }
    HapticFeedback.lightImpact();
    if (mounted) setState(() {});
  }

  /// 清板是破坏性操作（撤销栈随 clear 一起清空）：HIG 要求确认。
  void _clear() {
    if (!mounted) return;
    _doodleReplaceable = false;
    if (_mode == StudioMode.paged) {
      if (_engines.isEmpty) return;
      final i = _page.clamp(0, _engines.length - 1);
      _engines[i].clearBoard();
    } else {
      _infinite.clear();
    }
    if (mounted) setState(() {}); // 清空后撤销/重做一并失效
  }

  void _addBoard() {
    HapticFeedback.lightImpact();
    setState(() => _engines.add(BoardEngine(id: _engines.length)));
    _rewatchSession();
    // 板数变了：watch() 会清待落盘索引并置 _needsFullSnapshot，这里显式标脏
    // 让新板数尽快落盘（否则要等下一次落笔才保存）。
    _session?.markDirty();
  }

  // ---- 会话持久化（M2）----

  /// 启动恢复：打开仓库 → 选定项目 → 重建引擎/相机。仓库不可用则静默
  /// 降级（本次会话不持久化，功能照常）。
  Future<void> _sessionInit() async {
    PerfTrace.mark('session.start');
    await _sessionCtl.start(
      openRepo: ChalkboardHome.debugRepoOpener ?? openDefaultRepo,
      onSaved: (rec) => unawaited(_onSessionSaved(rec)),
      snapshotInk: _snapshotStartupInk,
      onRestore: (rec, ink) {
        if (!mounted) return;
        _restoreProject(rec, pending: ink);
        PerfTrace.mark('session.restored');
        PerfTrace.report('session');
        if (mounted) setState(() {}); // 触发 PageView 重建
      },
      onError: (msg) => _setTrace(msg, holdSeconds: 8),
    );
  }

  StartupInk _snapshotStartupInk() => StartupInk(
        boards: [for (final e in _engines) List<Stroke>.of(e.doc.strokes)],
        boardRevisions: [for (final e in _engines) e.doc.revision],
        infinite: List<Stroke>.of(_infinite.doc.strokes),
        infiniteRevision: _infinite.doc.revision,
        page: _page,
        mode: _mode,
        stateChanged: _mode != _bootMode || _page != 0,
      );

  /// 把磁盘记录应用到引擎集：重建板组（数量以记录为准，≥1 块），
  /// 恢复无限画布笔画与相机、回到上次停的板，并恢复这块黑板的模式。
  void _restoreProject(ProjectRecord rec, {StartupInk? pending}) {
    // 先摘掉旧文档监听：下面会 dispose 旧引擎，旧的 _watchedDoc 不能再挂着
    // 监听（下一次 build 的 _watchActiveDoc 会重新绑定新文档）。
    _watchedDoc?.removeListener(_onWatchedDocChanged);
    _watchedDoc = null;
    // 换项目后旧区域标注一律作废：新文档的 revision 可能恰好相同，
    // 只靠 revision 判断会跨项目串内容。
    _annotations.clear();
    _regionOcr.reset();
    _intentHistory.clear();
    final keep = (pending != null && pending.hasInk) ? pending : null;
    // 现场状态（模式/页码）：启动窗口里用户切的模式、翻的板也算数，即便还没落笔。
    final live = (pending != null && pending.hasLiveState) ? pending : null;
    for (final e in _engines) {
      e.dispose();
    }
    _engines.clear();
    final n =
        math.max(1, math.max(rec.boards.length, keep?.boards.length ?? 0));
    for (var i = 0; i < n; i++) {
      final base =
          i < rec.boards.length ? rec.boards[i].strokes : const <Stroke>[];
      final extra = keep != null && i < keep.boards.length
          ? keep.boards[i]
          : const <Stroke>[];
      final rev = math.max(
        i < rec.boards.length ? rec.boards[i].revision : 0,
        keep != null && i < keep.boardRevisions.length
            ? keep.boardRevisions[i]
            : 0,
      );
      final doc = BoardDocument()
        ..restoreStrokes([...base, ...extra], revision: rev);
      _engines.add(BoardEngine(id: i, document: doc));
    }
    final inf = rec.infinite;
    _infinite.doc.restoreStrokes([
      ...(inf?.strokes ?? const <Stroke>[]),
      ...(keep?.infinite ?? const <Stroke>[]),
    ], revision: math.max(inf?.revision ?? 0, keep?.infiniteRevision ?? 0));
    if (inf != null) {
      _infinite.camera.restore(inf.pan, inf.scale);
    }
    // 旧记录没有 mode：沿用全局偏好；新记录以项目自己的模式为准。
    // 启动窗口里用户切过模式/翻过板（即便没落笔）：以用户的现场状态为准。
    _mode = live?.mode ??
        ((rec.infiniteMode ?? (loadStudioMode() == StudioMode.infinite))
            ? StudioMode.infinite
            : StudioMode.paged);
    saveStudioMode(_mode);
    _page = (live?.page ?? rec.page).clamp(0, n - 1);
    if (_pages.hasClients) {
      _pages.jumpToPage(_page);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pages.hasClients) _pages.jumpToPage(_page);
      });
    }
    _rewatchSession();
  }

  /// 结构变化（加板/恢复/模式切换）后重新订阅文档集。
  void _rewatchSession() {
    _session?.watch(
      boards: [for (final e in _engines) e.doc],
      infinite: _infinite.doc,
      camera: _infinite.camera,
      page: _page,
      infiniteMode: _mode == StudioMode.infinite,
    );
  }

  /// 保存成功回调：节流 5s 重生成缩略图（首块非空板，否则无限画布）。
  /// 渲染走真实 StrokeRenderer 管线，与画布所见一致（含 AI 笔画）。
  Future<void> _onSessionSaved(ProjectRecord rec) async {
    final now = DateTime.now();
    if (now.difference(_lastThumbAt).inMilliseconds < 5000) return;
    _lastThumbAt = now;
    final projectId = rec.meta.id;
    try {
      // 缩略图是后台产物：等一小段静默时间；用户已经在落笔就跳过，
      // 不在书写中途抢 GPU/主线程。
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (!mounted) return;
      // 延时期间切了项目：这次回调存的是旧项目，当前画面已不是它的内容，
      // 不能把新项目的画面写进旧项目的缩略图（两边的缩略图都会错）。
      if (_session?.currentId != projectId) return;
      final doc = _firstNonEmptyDoc();
      if (doc == null || doc.active != null) return;
      final png = await BoardThumb.render(doc);
      if (png == null) return;
      // 渲染期间也可能切走：再核一次项目归属。
      if (!mounted || _session?.currentId != projectId) return;
      await _session?.repo.writeThumb(projectId, png);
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
    // 顶部只有一格状态位：用户已经开始了别的操作，AI 的提示卡让位。
    if (s != null && s.isNotEmpty && _aiNotice != null) _dismissAiNotice();
    setState(() => _traceStatus = s);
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

  /// 把已生成的描摹结果写入当前文档。UI 只在用户确认后调用；
  /// 自动化验收走 fast=true（同步批量写入，不做逐笔动画）。
  /// [groupUndo] = true 时整组笔画算一次撤销（涂鸦用，避免一只猫要撤 8 次）。
  Future<void> _applyTraceResult(SvgTraceResult result,
      {bool fast = false, bool groupUndo = false}) async {
    if (result.strokes.isEmpty) return;
    final doc = _activeDoc;
    // 导入收尾必须打在同一个引擎上：await 期间用户可能翻板/切模式/切项目，
    // 若 finally 再读 _mode/_page 会打到别的引擎（原引擎 _importing 卡死，
    // 之后每笔都走节流烘焙，位图停在中间状态）。
    final importEngine = _mode == StudioMode.paged && _engines.isNotEmpty
        ? _engines[_page.clamp(0, _engines.length - 1)]
        : null;
    final total = result.strokes.length;
    final strokeScale = loadStrokeScale();
    final machineBrush = loadMachineBrush(); // 设置页：描摹/涂鸦用的笔刷
    var points = 0;
    var written = 0;
    final sw = Stopwatch()..start();
    if (!fast) {
      _setTrace('${result.modeLabel}：写入中 0/$total 笔…', holdSeconds: 30);
    }
    importEngine?.beginImport();
    if (groupUndo) doc.beginBatch();
    try {
      for (final spec in result.strokes) {
        final style = StrokeStyle(
            color: spec.color,
            size: spec.size * strokeScale,
            streamline: 0.25,
            brush: machineBrush);
        final pres = spec.pressures;
        doc.beginStroke(
            spec.points.first, pres != null ? pres.first : 0.5, style,
            simulatedPressure: false, author: StrokeAuthor.ai);
        for (var j = 1; j < spec.points.length; j++) {
          doc.extendStroke(spec.points[j], pres != null ? pres[j] : 0.5);
          if (!fast && ++points % 40 == 0) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
        }
        doc.endStroke();
        written++;
        if (!fast && written % 25 == 0) {
          // 阶段面包屑：闪退时用户能看到卡在哪一步
          _setTrace('${result.modeLabel}：写入中 $written/$total 笔…',
              holdSeconds: 30);
        }
        if (!fast) {
          await Future<void>.delayed(const Duration(milliseconds: 8));
        }
      }
    } finally {
      if (groupUndo) doc.endBatch();
      importEngine?.endImport();
    }
    sw.stop();
    debugPrint('[trace] 写入烘焙 ${sw.elapsedMilliseconds}ms');
    _setTrace('${result.modeLabel}：已写入 $total 笔');
  }

  /// 自动化验收：fetch 同源图片直接走描摹管线（绕过文件选择器）。
  /// URL 参数 tracemode=lineart|transcribe 可强制档位。
  Future<void> _traceTestImage(String url) async {
    if (_tracing) return;
    final urlMode = Uri.base.queryParameters['tracemode'];
    if (urlMode == 'transcribe') _urlTraceMode = TraceMode.transcribe;
    if (urlMode == 'lineart') _urlTraceMode = TraceMode.lineArt;
    if (urlMode == 'sketch') _urlTraceMode = TraceMode.sketch;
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
      await _applyTraceResult(result, fast: true);
    } catch (e) {
      _setTrace('描摹失败: $e', holdSeconds: 30);
    } finally {
      _tracing = false;
      _urlTraceMode = null; // URL 强制档位只作用于本次，避免粘住后续手动导入
    }
  }

  /// 手动导入：选图 → 解码 → 任务 sheet（临摹/誊写 + 预览）→ 放置。
  /// 生成过程不写文档；只有用户点「放到当前板」才落笔。
  Future<void> _importImage() async {
    if (_tracing) return;
    // 三平台统一（image_picker）：iOS/Android 走原生相册，web 走文件选择
    _setTrace('等待选择图片…', holdSeconds: 60);
    final Uint8List? picked;
    try {
      picked = await pickImageBytes();
    } catch (e) {
      _setTrace('图片入口异常：$e', holdSeconds: 8);
      return;
    }
    debugPrint('[trace] 已选文件: ${picked == null ? "取消" : "${picked.length}B"}');
    if (picked == null) {
      _setTrace(null);
      return;
    }
    final bytes = picked;
    await _openTraceSheet(bytes);
  }

  /// 打开描摹任务 sheet。apply=false 仅用于视觉验收（不写入文档）。
  Future<void> _openTraceSheet(Uint8List bytes, {bool apply = true}) async {
    if (_tracing) return;
    _tracing = true;
    _setTrace(null);
    var placed = false;
    try {
      final img = await _decodeScaled(bytes, 1600);
      debugPrint('[trace] 解码 ${img.$2}x${img.$3}');
      if (!mounted) return;
      // 原生面板只拿到预览数据；放置时凭 token 换回原结果（压感等字段一个不丢）。
      final results = <int, SvgTraceResult>{};
      var seq = 0;
      // 自动档：按图片判定一次档位；判成誊写时把 OCR 行留给紧接着的生成复用
      //（不重复 OCR）。面板原生 / 回落两条路径共用这一份。
      Future<TraceMode>? guess;
      List<OcrLine>? guessedOcr;
      Future<TraceMode> guessMode() => guess ??= _guessTraceMode(img.$1, img.$2, img.$3)
          .then((g) {
            guessedOcr = g.ocr;
            return g.mode;
          })
          .catchError((Object e) {
            debugPrint('[trace] 自动判定失败: $e');
            return TraceMode.lineArt;
          });
      await showChromeNativeSheet<void>(
        context,
        entrypoint: chromeSheetEntrypoint,
        payload: chromeSheetPayloadFor('trace', {
          'image': bytes,
          'mode': loadTraceMode().name,
          'auto': isAutoTraceMode(),
          'ocrLanguage': loadOcrLanguage().name,
          'sketchStyle': loadSketchStyle().name,
        }),
        onRequest: (name, args) async {
          final a = args is Map ? args : const <String, Object?>{};
          switch (name) {
            case 'trace.guess':
              return {'ok': true, 'mode': (await guessMode()).name};
            case 'trace.process':
              final mode = TraceMode.values.firstWhere(
                  (m) => m.name == a['mode'],
                  orElse: loadTraceMode);
              final style = SketchStyle.values.firstWhere(
                  (s) => s.name == a['style'],
                  orElse: loadSketchStyle);
              try {
                final r = await _traceForSheet(
                    img.$1, img.$2, img.$3, bytes, mode, style,
                    ocrOverride: guessedOcr);
                final token = ++seq;
                results[token] = r;
                return {
                  'ok': true,
                  'token': token,
                  'strokes': encodeTraceStrokes(r.strokes),
                  'modeLabel': r.modeLabel,
                  'emptyHint': r.emptyHint,
                };
              } catch (e) {
                return {'ok': false, 'error': '$e'};
              }
            case 'trace.place':
              final r = results[a['token'] as int? ?? -1];
              if (r == null) return null;
              placed = true;
              if (!apply) return null;
              unawaited(_applyTraceResult(r)
                  .catchError(
                      (Object e) => _setTrace('写入失败：$e', holdSeconds: 8))
                  .whenComplete(() {
                _tracing = false;
              }));
          }
          return null;
        },
        detents: const [0.7, 1.0],
        // 原生面板停在内容高度（浮在板面上的玻璃卡）；上拉到全高时 iOS 26 会把玻璃变不透明。
        sizeToContent: true,
        builder: (ctx) => TraceSheet(
          imageBytes: bytes,
          initialMode: loadTraceMode(),
          autoFirst: isAutoTraceMode(),
          guess: guessMode,
          ocrLanguage: loadOcrLanguage(),
          sketchStyle: loadSketchStyle(),
          process: (mode, style) =>
              _traceForSheet(img.$1, img.$2, img.$3, bytes, mode, style,
                  ocrOverride: guessedOcr),
          onPlace: (result) {
            placed = true;
            Navigator.of(ctx).pop();
            if (!apply) return;
            unawaited(_applyTraceResult(result)
                .catchError((Object e) => _setTrace('写入失败：$e', holdSeconds: 8))
                .whenComplete(() {
              _tracing = false;
            }));
          },
          onClose: () => Navigator.of(ctx).pop(),
        ),
      );
    } catch (e) {
      _setTrace('图片处理失败：$e', holdSeconds: 8);
    } finally {
      // 放置后写入还没结束：让 _applyTraceResult 负责释放，避免并发导入。
      if (!placed || !apply) _tracing = false;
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
    final scaled = await rec.endRecording().toImage(w, h);
    final bd = await scaled.toByteData(format: ui.ImageByteFormat.rawRgba);
    return (bd!.buffer.asUint8List(), w, h);
  }

  /// 自动化验收：文本 → 誊写字形 → 落笔（不经 OCR），用于多语言视觉核查。
  Future<void> _qaTextPreview(String raw) async {
    const imageW = 1170, imageH = 620;
    final parts = raw.split('|');
    final lines = <(ui.Rect, String)>[
      for (var i = 0; i < parts.length; i++)
        (ui.Rect.fromLTWH(60, 50 + i * 210, 1050, 170), parts[i]),
    ];
    final hasKana = parts.any(JapaneseStrokes.hasKana);
    final rewritten = TextStrokes.layout(
      lines: lines,
      imageW: imageW,
      imageH: imageH,
      contentBox: _traceContentBox(),
      anchor: _traceAnchor(),
      hanziLoaded: await HanziStrokes.ensureLoaded(),
      japaneseLoaded: hasKana && await JapaneseStrokes.ensureKanjiLoaded(),
    );
    if (rewritten.strokes.isEmpty) {
      _setTrace('QA: no strokes');
      return;
    }
    await _applyTraceResult(SvgTraceResult(
        rewritten.strokes, ui.Rect.zero, rewritten.strokes.length,
        modeLabel: 'QA 文本'));
  }

  /// 誊写重写：识别文本 → 汉字按板书排版取标准笔画中线（Make Me a Hanzi），
  /// 标点/数字用自绘粉笔笔画（PunctStrokes），ASCII 字母用 Hershey 单线字形；
  /// 框外涂鸦保持原图临摹。不依赖任何字体（无位图渲染、无骨架化兜底）。
  Future<SvgTraceResult> _transcribe(
      List<OcrLine> lines, Uint8List rgba, int w, int h,
      {List<AiStrokeSpec>? remoteStrokes}) async {
    final box = _traceContentBox();
    final contentW = box.width, contentH = box.height;
    final anchor = _traceAnchor();
    final gScale = math.min(contentW / w, contentH / h);

    // 布局 + 字形：纯函数 TextStrokes（汉字 medians、标点自绘、ASCII Hershey）。
    final hanziOk = await HanziStrokes.ensureLoaded();
    // 只在检测到假名时才加载 KanjiVG（1.8MB asset），中文/英文不付这个代价。
    final needJapanese =
        lines.any((l) => l.text.runes.any(JapaneseStrokes.isKana));
    final japaneseLoaded =
        needJapanese && await JapaneseStrokes.ensureKanjiLoaded();
    var detectedStrokeW = 0.0;
    if (remoteStrokes != null && remoteStrokes.isNotEmpty) {
      final sizes = [for (final s in remoteStrokes) s.size]..sort();
      detectedStrokeW = sizes[sizes.length ~/ 2];
    }
    final rewritten = TextStrokes.layout(
      lines: [for (final l in lines) (l.rect, l.text)],
      imageW: w,
      imageH: h,
      contentBox: box,
      anchor: anchor,
      hanziLoaded: hanziOk,
      japaneseLoaded: japaneseLoaded,
      detectedStrokeWidth: detectedStrokeW,
    );
    final all = rewritten.strokes;
    final lineCount = rewritten.lineCount;
    final skipped = rewritten.skipped;
    debugPrint('[trace] 誊写: 笔画 ${all.length} 笔 · $lineCount 行'
        '${skipped.isEmpty ? "" : " · 未收录跳过: ${skipped.join()}"}');

    // 重排后的文字块包围盒（世界坐标）：涂鸦不叠进这块区域，否则重排的大字
    // 会压在原图纹理 / 线条上（例如报纸堆上的 NEW 被报纸线穿过）。
    ui.Rect? textBounds;
    for (final s in rewritten.strokes) {
      for (final p in s.points) {
        final r = ui.Rect.fromPoints(p, p);
        textBounds = textBounds == null ? r : textBounds.expandToInclude(r);
      }
    }
    final textZone = textBounds?.inflate(10);
    bool inTextZone(ui.Offset p) => textZone != null && textZone.contains(p);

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
        if (!inside && !inTextZone(mid)) all.add(s);
      }
    } else {
      // 涂鸦兜底骨架化：降分辨率跑（纯 Dart 形态学耗时随像素数平方增长，
      // 不得在主图≤1600 上跑）；行位置在原图坐标，textBoxes 直接用。
      final (fRgba, fw, fh) = downsampleRgba(rgba, w, h, 768);
      final doodle = skel.SkeletonTrace.trace(fRgba, fw, fh,
          anchor: anchor,
          maxW: contentW,
          maxH: contentH,
          textBoxes: [for (final l in lines) l.rect.inflate(6)]);
      all.addAll(doodle.where(
          (s) => !inTextZone(s.points[s.points.length ~/ 2])));
    }
    return SvgTraceResult(all, ui.Rect.zero, all.length,
        modeLabel: '誊写模式 · $lineCount 行');
  }

  /// 自动档：按图片判定描摹方式（规则见 [autoSketchFirst] / [guessTraceMode]）。
  ///
  /// - 不像线稿（照片 / 画作 / 彩色）→ 线稿，不跑 OCR；
  /// - 只是被 `looksLikeLineArt` 宽松阈值扫到的灰度照片（报纸堆、木块字这类，
  ///   既不是纸上墨线也不是深底板书）→ 也走线稿：线稿档会本地 OCR，认出文字
  ///   就图文混排；此前这类图走临摹 / 誊写，自动档永远出不了图文混排；
  /// - 真正的纸上墨线 / 深底板书照 → 本地 OCR：可誊写的文字够 → 誊写，
  ///   否则临摹；OCR 不可用 / 失败 → 临摹；
  /// - web 端没有本地 OCR（远程 OCR 不擅自发起）→ 临摹。
  ///
  /// 返回的 `ocr` 给紧接着的誊写生成复用，不重复 OCR。
  Future<({TraceMode mode, List<OcrLine>? ocr})> _guessTraceMode(
      Uint8List rgba, int w, int h) async {
    bool lineArt, inkLines, darkBoard;
    try {
      darkBoard = skel.SkeletonTrace.isDarkBoardPhoto(rgba, w, h);
      lineArt = skel.SkeletonTrace.looksLikeLineArt(rgba, w, h);
      inkLines = looksInkLines(rgba, w, h);
    } catch (e) {
      debugPrint('[trace] 自动判定失败: $e');
      return (mode: TraceMode.lineArt, ocr: null);
    }
    if (autoSketchFirst(
        looksLikeLineArt: lineArt,
        looksInkLines: inkLines,
        darkBoard: darkBoard)) {
      return (mode: TraceMode.sketch, ocr: null);
    }
    TraceMode fallback() => guessTraceMode(
        looksLineArt: true, ocrAvailable: false, transcribeAllowed: false);
    if (kIsWeb) return (mode: fallback(), ocr: null);
    // 深底浅字照片（黑板 / 暗色笔记）：与 _traceDispatch 一致，先反相再识别。
    var workRgba = rgba;
    if (skel.SkeletonTrace.isDarkBoardPhoto(rgba, w, h)) {
      workRgba = skel.SkeletonTrace.invertRgba(rgba);
    }
    final lines = await LocalOcr.instance
        .recognize(workRgba, w, h, lang: loadOcrLanguage());
    if (lines == null) return (mode: fallback(), ocr: null);
    final ocr = mergeOcrLines(
        lines.where((l) => l.text.trim().isNotEmpty).toList());
    debugPrint('[trace] 自动判定: OCR ${ocr.length} 行');
    // 誊写资格：≥4 个可誊写字，或醒目的短文字（NEW 这类大标题 / 招牌字）。
    final transcribeAllowed = TranscribeGate.allowsOcr(ocr, imageH: h);
    return (
      mode: guessTraceMode(
          looksLineArt: true,
          ocrAvailable: true,
          transcribeAllowed: transcribeAllowed),
      ocr: ocr,
    );
  }

  /// 描摹面板的生成入口：失败时把档位、尺寸与异常栈打进日志
  /// （面板上只显示一句话，定位问题靠日志）。
  Future<SvgTraceResult> _traceForSheet(Uint8List rgba, int w, int h,
      Uint8List originalBytes, TraceMode mode, SketchStyle style,
      {List<OcrLine>? ocrOverride}) async {
    try {
      return await _traceDispatch(rgba, w, h,
          originalBytes: originalBytes,
          modeOverride: mode,
          styleOverride: style,
          ocrOverride: ocrOverride);
    } catch (e, st) {
      debugPrint('[trace] 生成失败（$mode/$style, ${w}x$h）：$e\n$st');
      rethrow;
    }
  }

  /// 描摹分流（规则见 [routeTrace]）：线稿档一律走线稿管线（线条 / 素描）；
  /// 临摹 / 誊写在线稿图（手写、线稿照片、深底板书照）上走骨架化，
  /// 彩色图 web 端走 VTracer 色块描边、原生端明确不支持。
  Future<SvgTraceResult> _traceDispatch(Uint8List rgba, int w, int h,
      {Uint8List? originalBytes,
      TraceMode? modeOverride,
      SketchStyle? styleOverride,
      List<OcrLine>? ocrOverride}) async {
    final mode = modeOverride ?? _urlTraceMode ?? loadTraceMode();
    final style = styleOverride ?? loadSketchStyle();
    final isLineArt = skel.SkeletonTrace.looksLikeLineArt(rgba, w, h);
    final route =
        routeTrace(mode, looksLineArt: isLineArt, isWeb: kIsWeb);
    // 线稿：一律走线稿管线（线条 = Canny，素描 = XDoG + 网点）。
    // 图文照片：_traceSketch 里用 OCR 文字框把文字区从掩码和网点里剔掉。
    if (route == TraceRoute.sketch) {
      return _traceSketch(rgba, w, h, style, ocrOverride: ocrOverride);
    }
    if (route == TraceRoute.unsupportedColor) {
      // 彩色图（VTracer WASM 色块描边）是 web 专属能力。原生端没有实现，
      // 不让 stub 的 UnsupportedError 裸抛给用户——返回带人话提示的空结果，
      // 引导用手写/线稿照片（骨架化路径原生可用）。
      return SvgTraceResult(const [], ui.Rect.zero, 0,
          modeLabel: '彩色图片', emptyHint: '彩色图片描摹暂仅支持 web 版；手写、线稿照片可正常导入');
    }
    debugPrint('[trace] 分流: ${isLineArt ? "线稿骨架化" : "色块描边"}');
    if (route == TraceRoute.inkSkeleton) {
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
      final wantTranscribe = mode == TraceMode.transcribe;
      var ocr = <OcrLine>[];
      var ocrFailed = false;
      if (wantTranscribe) {
        _setTrace('识别文字行…', holdSeconds: 20);
        // 纯离线：原生端（iOS/Android）只跑随包 PP-OCRv3 det+rec，
        // 绝不调用远程 OCR 服务——功能承诺是本地运行。本地不可用或
        // 检不出文字行 → 明确提示并降级临摹，不静默上传照片。
        // web 无原生 ONNX 插件，才走远程（双尺度：原图优先、放大重试）。
        if (ocrOverride != null) {
          // 自动档判定时已经识别过一遍：直接用，不重复 OCR。
          ocr = ocrOverride;
        } else if (!kIsWeb) {
          final ocrLang = loadOcrLanguage();
          final localLines =
              await LocalOcr.instance.recognize(workRgba, w, h, lang: ocrLang);
          if (localLines == null) {
            ocrFailed = true;
            _setTrace('本地 OCR 不可用，已按临摹处理', holdSeconds: 6);
          } else {
            ocr = mergeOcrLines(
                localLines.where((l) => l.text.trim().isNotEmpty).toList());
            debugPrint('[trace] OCR 本地: ${ocr.length} 行');
          }
        } else if (loadOcrLanguage() == OcrLanguage.korean) {
          // web 端没有本地 OCR 插件、远程 OCR 也不支持韩文：明确提示并降级临摹。
          // （此前这个判断误写在 !kIsWeb 分支里，是永不执行的死分支。）
          _setTrace('web 端暂不支持韩文 OCR，请用 iOS/Android', holdSeconds: 6);
          ocrFailed = true;
        } else {
          var res = await fetchOcrBoxes(
                  (originalBytes != null && identical(workRgba, rgba))
                      ? originalBytes
                      : await _encodePng(workRgba, w, h),
                  w)
              .timeout(const Duration(seconds: 15), onTimeout: () => null);
          var prepW = w;
          var prepH = h;
          ocrFailed = res == null;
          int textCharsOf(List<OcrLine>? lines) => TranscribeGate.count(
              (lines ?? const <OcrLine>[]).map((e) => e.text)).textChars;
          if (textCharsOf(res) < 4) {
            final prep = await _ocrPrep(workRgba, w, h);
            final alt = await fetchOcrBoxes(prep.$1, w)
                .timeout(const Duration(seconds: 15), onTimeout: () => null);
            if (textCharsOf(alt) > textCharsOf(res)) {
              res = alt;
              prepW = prep.$2;
              prepH = prep.$3;
              debugPrint('[trace] OCR 放大重试更优: ${textCharsOf(alt)} 字');
            }
            ocrFailed = ocrFailed && alt == null;
          }
          if (res != null) {
            final sx = w / prepW, sy = h / prepH;
            ocr = mergeOcrLines(res
                .where((l) => l.text.trim().isNotEmpty)
                .map((l) => OcrLine(
                    ui.Rect.fromLTRB(l.rect.left * sx, l.rect.top * sy,
                        l.rect.right * sx, l.rect.bottom * sy),
                    l.text,
                    l.score))
                .toList());
          } else {
            ocrFailed = true;
          }
          if (ocrFailed && ocr.isEmpty) {
            _setTrace('OCR 服务不可达，已按临摹处理（检查网络/服务地址）', holdSeconds: 6);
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
      // 属于「完全不相干」；没有足够的可誊写文字就当无文字，改走临摹。
      // 可誊写 = 汉字 + ASCII 字母（标点/数字不单独触发）；另外放行「醒目的
      // 短文字」——行高占图高 ≥8%、置信度 ≥0.8 的大字（木块上的 NEW 这种）。
      final gate = TranscribeGate.count(ocr.map((l) => l.text));
      final transcribeOk = wantTranscribe &&
          (gate.allows || TranscribeGate.allowsOcr(ocr, imageH: h));
      debugPrint('[trace] OCR ${ocr.length} 行/可誊写 ${gate.textChars} 字'
          '/未支持 ${gate.unsupported} | '
          '${local != null ? "本地推理 ${local.length} 笔" : kIsWeb ? (remote == null ? "web 远程不可用" : "web 远程 ${remote.strokes.length} 笔") : "本地推理失败，落 Otsu 兜底"}');
      if (wantTranscribe && !transcribeOk && !ocrFailed) {
        _setTrace(ocr.isEmpty ? '未检测到文字行，已按临摹处理' : '未检测到足够文字，已按临摹处理',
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
        return SvgTraceResult(
            skeletonStrokes, ui.Rect.zero, skeletonStrokes.length,
            modeLabel: '临摹');
      }
      // 兜底：降分辨率 Otsu 骨架化（本地/远程都不可用时；不得在主图
      //（≤1600）上跑——纯 Dart 形态学耗时随像素数平方增长）。
      final (fRgba, fw, fh) = downsampleRgba(workRgba, w, h, 768);
      final strokes = skel.SkeletonTrace.trace(fRgba, fw, fh,
          anchor: _traceAnchor(), maxW: box.width, maxH: box.height);
      return SvgTraceResult(strokes, ui.Rect.zero, strokes.length,
          modeLabel: '临摹·本地');
    }
    // 剩下的是 web 端的彩色图色块描边（VTracer WASM）。
    final (srgba, sw, sh) = downsampleRgba(rgba, w, h, 512);
    final svg = await traceSvg(
            srgba,
            sw,
            sh,
            '{"preset":"poster","mode":"spline","simplify":1.2,'
            '"filter_speckle":6,"max_colors":6,"optimize":2}')
        .timeout(const Duration(seconds: 30), onTimeout: () => throw '描摹超时');
    debugPrint('[trace] svg ${svg.length}B');
    return SvgToStrokes.convert(svg, anchor: _traceAnchor(), modeLabel: '图片');
  }

  /// 线稿：照片 / 画作 → 线条笔画（管线见 [sketchStrokes]）。
  /// 纯 Dart，原生端与 web 都能用。
  ///
  /// 图文页（杂志页、海报、带图笔记）：先让本地 OCR 找文字行。真正的纸上墨线 /
  /// 深底板书照（`looksInkLines` / `isDarkBoardPhoto`）文字就是画面本身，不剔除、
  /// 也不跑 OCR；注意不能用宽松的 `looksLikeLineArt`——报纸堆、灰度照片也会被它
  /// 命中，那样这类图在自动档和线稿档都出不了图文混排。其余图片：
  /// - OCR 认出文字行 → **图文混排**：文字框原位重写成粉笔字（誊写字形），图片区
  ///   走线条 / 素描（文字区不描线、不铺网点）；
  /// - 没认出文字 / 每行都写不出字 → 只把文字框从掩码和网点里剔掉、留白。
  /// [ocrOverride] 是自动档判定时已经跑过的同一张图的 OCR 结果（复用，不重复识别）。
  Future<SvgTraceResult> _traceSketch(
      Uint8List rgba, int w, int h, SketchStyle style,
      {List<OcrLine>? ocrOverride}) async {
    final tone = style == SketchStyle.tone;
    final label = tone ? '素描' : '线稿';
    _setTrace(tone ? '生成素描…' : '生成线稿…', holdSeconds: 20);
    // 文字剔除 / 重写只针对照片 / 画作类图文页：原图本来就是纸上墨线或深底板书
    // 时"文字"就是画面本身，不剔除、也不为它跑 OCR。
    final inkArt = looksInkLines(rgba, w, h) ||
        skel.SkeletonTrace.isDarkBoardPhoto(rgba, w, h);
    var ocr = inkArt ? null : ocrOverride;
    if (!inkArt && ocr == null && !kIsWeb) {
      // 深底照片先反相再识别（与 _traceDispatch / _guessTraceMode 同口径）。
      final work = skel.SkeletonTrace.isDarkBoardPhoto(rgba, w, h)
          ? skel.SkeletonTrace.invertRgba(rgba)
          : rgba;
      final lines = await LocalOcr.instance
          .recognize(work, w, h, lang: loadOcrLanguage());
      if (lines != null) {
        ocr = mergeOcrLines(
            lines.where((l) => l.text.trim().isNotEmpty).toList());
        debugPrint('[trace] 线稿：OCR ${ocr.length} 行');
      }
    }
    final lines = ocr ?? const <OcrLine>[];
    final boxes = [for (final l in lines) l.rect];
    final box = _traceContentBox();
    final anchor = _traceAnchor();
    // 图片区：文字框从掩码和网点里剔掉，其余走线条 / 素描。
    final imgStrokes = sketchStrokes(rgba, w, h,
        style: style,
        anchor: anchor,
        maxW: box.width,
        maxH: box.height,
        textBoxes: boxes);
    // 图文混排：认出的文字行原位重写（不再要求凑够 4 个可誊写字——原位重写不重排，
    // 像 NEW 这样的短标题 / 单词也该写成粉笔字）。每行能不能写由 layoutInBoxes
    // 逐行判定：整行画不出、过半字符未收录或与已写行重叠的留白。
    TextLayoutResult? textLayout;
    if (lines.isNotEmpty) {
      final hanziOk = await HanziStrokes.ensureLoaded();
      final needJapanese =
          lines.any((l) => l.text.runes.any(JapaneseStrokes.isKana));
      final japaneseOk =
          needJapanese && await JapaneseStrokes.ensureKanjiLoaded();
      textLayout = sketchTextStrokes(w, h,
          [for (final l in lines) (l.rect, l.text)],
          anchor: anchor,
          maxW: box.width,
          maxH: box.height,
          hanziLoaded: hanziOk,
          japaneseLoaded: japaneseOk);
    }
    final mixed = textLayout != null && textLayout.lineCount > 0;
    final strokes = [
      ...imgStrokes,
      if (textLayout != null) ...textLayout.strokes,
    ];
    debugPrint('[trace] ${mixed ? "图文混排·" : ""}$label: ${w}x$h → ${strokes.length} 笔'
        '（文字框 ${boxes.length} 个，'
        '${mixed ? "原位重写 ${textLayout.lineCount} 行 / ${textLayout.strokes.length} 笔" : "剔除留白"}）');
    return SvgTraceResult(strokes, ui.Rect.zero, strokes.length,
        modeLabel: mixed ? '图文混排 · ${tone ? "素描" : "线条"}' : label);
  }

  /// 紧凑工具坞占用高度（56pt）+ 上下留白 + 安全区。
  /// 描摹内容只落在工具坞与顶栏之间的可见画布，不钻到工具坞后面。
  double get _safeTop => MediaQuery.paddingOf(context).top;
  double get _safeBottom => MediaQuery.paddingOf(context).bottom;

  /// chrome 导航栏的下沿：半透明导航栏把自身高度写进子树的 MediaQuery 顶部内边距，
  /// 构建期记下，供描摹 / AI 布局在构建之外读取。
  double _chromeTop = 0;

  /// 可见画布的上边界：非专注时就是导航栏下沿；专注模式没有导航栏，保留原来的留白。
  double get _topInset => _focusMode ? _safeTop + 62 : _chromeTop;
  double get _bottomInset =>
      _focusMode ? _safeBottom + 12 : _safeBottom + CompactDock.height + 16;

  ui.Rect _focusRectScreen(ui.Size size) {
    final top = _topInset + 12;
    final bottom = size.height - _bottomInset - 12;
    final h = math.max(120.0, bottom - top);
    final w = math.max(120.0, size.width - 48);
    return ui.Rect.fromLTWH(24, top, w, h);
  }

  /// 描摹内容可用框：工具坞与顶栏之间的实际可见画布。
  ui.Size _traceContentBox() {
    if (_mode == StudioMode.paged) {
      final s = _engines[_page].size;
      if (s.width <= 0 || s.height <= 0) return const ui.Size(342, 420);
      return _focusRectScreen(s).size;
    }
    final vp = _infinite.viewport;
    if (vp.width <= 0 || vp.height <= 0) return const ui.Size(342, 420);
    final r = _focusRectScreen(vp);
    final cam = _infinite.camera;
    final a = cam.toWorld(r.topLeft);
    final b = cam.toWorld(r.bottomRight);
    return ui.Size((b.dx - a.dx).abs(), (b.dy - a.dy).abs());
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
  Future<(Uint8List, int, int)> _ocrPrep(Uint8List rgba, int w, int h) async {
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

  /// 描摹内容放置中心：顶栏与工具坞之间可见画布的中心。
  ui.Offset _traceAnchor() {
    if (_mode == StudioMode.paged) {
      final sz = _engines[_page].size;
      return sz == ui.Size.zero
          ? const ui.Offset(171, 210)
          : _focusRectScreen(sz).center;
    }
    final vp = _infinite.viewport;
    if (vp == ui.Size.zero)
      return _infinite.camera.toWorld(const Offset(195, 400));
    return _infinite.camera.toWorld(_focusRectScreen(vp).center);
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

  // ================= 意图：让 AI 接过画笔（方案 1） =================

  final AiIntentController _aiIntent = AiIntentController();

  /// 工具调用通道（agent 运行时；取消时由 [_cancelIntent] 断开）。
  ToolTransport? _toolTransport;

  /// 「当前板」agent 这一轮里板书的锚点（多步共用；每轮重置）。
  ui.Rect? _toolLessonAnchor;

  /// 正在核对结果的校验者（取消时一起断开）。
  BoardVerifier? _boardVerifier;

  /// 一步式意图流程：规划 → 避让 → 落笔 → A/B/C 提示。
  /// 全程在弹窗关闭后进行，用户不用在弹窗里等。
  Future<void> _runIntent(String text, {bool sendImage = true}) async {
    if (_aiIntent.busy) return;
    final target = _activeDoc;
    var revision = target.revision;
    _beginAiNotice(text);
    // 「重试」原样再跑这一轮。
    _aiRetry = () => _runIntent(text, sendImage: sendImage);
    await _aiIntent.runLoop(
      text,
      plan: (step, feedback) {
        if (!identical(target, _activeDoc)) {
          throw const IntentRejected('画板已切换，请重新提交');
        }
        revision = target.revision;
        return _planIntent(text, stepFeedback: feedback, sendImage: sendImage);
      },
      commit: (outcome) => _commitToConfirmedBoard(outcome, target, revision),
      trace: (m, s) {},
      onPhase: _onAiWorkPhase,
      onTerminal: _onAiTerminal,
    );
  }

  /// 用户确认后智能完善当前黑板（统一提示词，空板随机发挥）。
  Future<void> _runEnhance() async {
    if (_aiIntent.busy) return;
    final target = _activeDoc;
    final revision = target.revision;
    _beginAiNotice('');
    // 「重试」原样再跑这一轮。
    _aiRetry = _runEnhance;
    await _aiIntent.run(
      '',
      plan: (text) => _planIntent(text, enhance: true),
      commit: (outcome) => _commitToConfirmedBoard(outcome, target, revision),
      trace: (m, s) {},
      onPhase: _onAiWorkPhase,
      onTerminal: _onAiTerminal,
    );
  }

  Future<StepCommit> _commitToConfirmedBoard(
      IntentOutcome outcome, BoardDocument target, int revision) {
    if (!identical(target, _activeDoc) ||
        revision != target.revision ||
        _canvasBusy) {
      throw const IntentRejected('当前板在 AI 规划期间发生变化，未落笔，请重新提交');
    }
    if (outcome.execution.navigation.any((action) =>
        action.kind == IntentKind.switchBoard || action.kind == IntentKind.addBoard)) {
      throw const IntentRejected('此请求只获准操作当前板，不会切板或新增板');
    }
    return _commitIntent(outcome);
  }

  void _beginAiNotice(String text) {
    _aiRunText = text;
    _aiRetry = null;
    _traceTimer?.cancel();
    _traceTimer = null;
    _traceStatus = null;
    _aiNoticeTimer?.cancel();
    _aiNoticeTimer = null;
    _aiWorkShowTimer?.cancel();
    _aiTerminalDelayTimer?.cancel();
    _aiNotice = null;
    _aiWorkPhase = AiWorkPhase.preparing;
    _aiWorkVisibleAt = null;
    if (mounted) setState(() {});
    // A 延迟 350ms 出现，避免快请求闪一下；期间阶段变化只更新待显示文案。
    _aiWorkShowTimer = Timer(const Duration(milliseconds: 350), () {
      if (!mounted || _aiWorkPhase == null || _aiNotice != null) return;
      setState(() => _aiWorkVisibleAt = DateTime.now());
    });
  }

  void _onAiWorkPhase(AiWorkPhase phase) {
    if (!mounted || _aiNotice != null || _aiWorkPhase == null) return;
    if (_aiWorkPhase == phase) return;
    setState(() => _aiWorkPhase = phase);
  }

  void _onAiTerminal(AiRunTerminal terminal) {
    if (!mounted) return;
    _aiWorkShowTimer?.cancel();
    _aiWorkShowTimer = null;

    void show() {
      if (!mounted) return;
      _aiTerminalDelayTimer?.cancel();
      _aiTerminalDelayTimer = null;
      final notice = noticeFromTerminal(terminal);
      _aiWorkPhase = null;
      _aiWorkVisibleAt = null;
      _aiNotice = notice;
      _scheduleAiNoticeDismiss(notice);
      setState(() {});
    }

    final shownAt = _aiWorkVisibleAt;
    if (shownAt != null) {
      final elapsed = DateTime.now().difference(shownAt).inMilliseconds;
      if (elapsed < 400) {
        _aiTerminalDelayTimer =
            Timer(Duration(milliseconds: 400 - elapsed), show);
        return;
      }
    }
    show();
  }

  void _scheduleAiNoticeDismiss(AiNotice notice) {
    _aiNoticeTimer?.cancel();
    _aiNoticeTimer = null;
    if (!notice.isResult) return;
    final ms = switch (notice.terminal) {
      AiTerminalKind.success => 2500,
      AiTerminalKind.fallback => 3000,
      AiTerminalKind.cancelled => 1500,
      AiTerminalKind.stopped => 2500,
      _ => 0,
    };
    if (ms <= 0) return;
    _aiNoticeTimer = Timer(Duration(milliseconds: ms), () {
      if (!mounted || !identical(_aiNotice, notice)) return;
      setState(() => _aiNotice = null);
    });
  }

  void _dismissAiNotice() {
    _aiNoticeTimer?.cancel();
    _aiNoticeTimer = null;
    _aiTerminalDelayTimer?.cancel();
    _aiTerminalDelayTimer = null;
    _aiRetry = null;
    if (mounted) setState(() => _aiNotice = null);
  }

  Future<void> _openAiDetails(AiNotice notice) async {
    _aiNoticeTimer?.cancel();
    _aiNoticeTimer = null;
    await showChromeSheet<void>(
      context,
      detents: const [0.6, 1.0],
      builder: (_) => AiNoticeDetailsSheet(notice: notice),
    );
    if (!mounted || !identical(_aiNotice, notice)) return;
    // 详情已经看完：结果卡直接收掉，不再闪一下。
    if (notice.isResult) _dismissAiNotice();
  }

  void _onAiNoticeAction(AiNotice notice, AiNoticeAction action) {
    final retry = _aiRetry;
    if (action == AiNoticeAction.retry && retry != null) {
      // 「重试」= 原样再跑这一轮，不重新弹面板。
      _aiRetry = null;
      _dismissAiNotice();
      if (_canvasBusy) {
        _toast('正在书写，写完再试');
        return;
      }
      retry();
      return;
    }
    switch (action) {
      case AiNoticeAction.details:
        unawaited(_openAiDetails(notice));
      case AiNoticeAction.close:
        _dismissAiNotice();
      case AiNoticeAction.retry:
      case AiNoticeAction.rephrase:
        _dismissAiNotice();
        unawaited(_openIntentSheet(
            initialText: _aiRunText, initialMode: AiBoardMode.edit));
      case AiNoticeAction.settings:
        _dismissAiNotice();
        _openSettings();
    }
  }

  Future<void> _openOfflineLesson() => Navigator.of(context).push<void>(
      CupertinoPageRoute(builder: (_) => const VisualExplanationPage()));

  Future<void> _openIntentSheet({
    String initialText = '',
    AiBoardMode initialMode = AiBoardMode.auto,
  }) async {
    if (_trayOpen) setState(() => _trayOpen = false);
    final cfg = AiConfig.load();
    final ready = cfg != null && cfg.isUsable;
    final originalDoc = _activeDoc;
    final host = ready ? Uri.tryParse(cfg.endpoint)?.host : null;
    ({String text, AiBoardMode mode, bool explicit, bool needsBoard})? submission;
    var openSettings = false;
    Future<void> submit(String text, AiBoardMode mode,
        {required bool explicit, required bool needsBoard}) async {
      if (!ready || mode == AiBoardMode.auto) return;
      final request = text.trim();
      if (request.runes.length > 240 ||
          (request.isEmpty && mode != AiBoardMode.edit)) return;
      submission = (
        text: request,
        mode: mode,
        explicit: explicit,
        needsBoard: needsBoard,
      );
    }

    /// 面板的预判：问一次路由端点；没配 / 失败 / 拿不准 → null（面板按本地规则显示）。
    Future<Map<String, Object?>?> preflight(String text) async {
      final route = await _jevRoute(text);
      if (route == null) return null;
      return {'mode': route.mode?.name, 'needsBoard': route.needsBoard};
    }
    await showChromeNativeSheet<void>(
      context,
      entrypoint: chromeSheetEntrypoint,
      payload: chromeSheetPayloadFor('intent', {
        'modelReady': ready,
        'modelHost': host,
        'initialText': initialText,
        'initialMode': initialMode.name,
      }),
      onRequest: (name, args) async {
        switch (name) {
          case 'intent.submit':
            if (args is Map && args['text'] is String) {
              await submit(
                args['text'] as String,
                AiBoardMode.fromName(args['mode']),
                explicit: args['explicit'] == true,
                needsBoard: args['needsBoard'] != false,
              );
            }
          case 'intent.preflight':
            if (args is Map && args['text'] is String) {
              return await preflight(args['text'] as String);
            }
            return null;
          case 'intent.openSettings':
            openSettings = true;
        }
        return null;
      },
      detents: const [0.5, 1.0],
      // 原生面板停在内容高度（浮在板面上的玻璃卡）；上拉到全高时 iOS 26 会把玻璃变不透明。
      sizeToContent: true,
      builder: (ctx) => IntentSheet(
        modelReady: ready,
        modelHost: host,
        initialText: initialText,
        initialMode: initialMode,
        onSubmit: submit,
        onPreflight: preflight,
        onClose: () => Navigator.of(ctx).pop(),
        onOpenSettings: () {
          openSettings = true;
          Navigator.of(ctx).pop();
        },
      ),
    );
    if (!mounted) return;
    final task = submission;
    if (task != null) {
      // 角色路由：预判命中缓存时不再发请求；没配 / 失败回本地规则。
      final route = task.text.isEmpty ? null : await _jevRoute(task.text);
      if (!mounted) return;
      if (task.mode == AiBoardMode.edit) {
        // 「当前板」：发送截图前再确认板面没换、用户没在写。
        if (!identical(_activeDoc, originalDoc) || _canvasBusy) {
          _toast('当前板已变更或正在书写，请重新提交');
          return;
        }
        // 发送范围以面板上显示的为准：手动选「当前板」一定带板面；
        // 「自动」+ 预判说不涉及板上内容 → 只发这句话。
        final sendImage = task.explicit || task.needsBoard;
        if (sendImage) {
          unawaited(LocalOcr.instance.warmUp(lang: loadOcrLanguage()));
        }
        if (task.text.isEmpty) {
          unawaited(_runEnhanceEntry());
        } else if (cfg != null && _toolAgentUsable(cfg)) {
          // 工具调用 agent（阶段二）；端点不支持时自动退回 JSON 计划。
          unawaited(_runAgent(
            text: task.text,
            enhance: false,
            // JEV 有结论就用它（拿不准 → 全能）；null = 交给本地规则。
            routedRole: route == null ? null : (route.role ?? AgentRole.general),
            sendImage: sendImage,
          ));
        } else {
          unawaited(_runIntent(task.text, sendImage: sendImage));
        }
      } else {
        // 画图 / 图解：只发文字，流式落在当前板。
        unawaited(_runVisualLesson(task.text, task.mode));
      }
      return;
    }
    // 「打开设置」：等面板退场动画走完再 push。
    if (openSettings) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (mounted) _openSettings();
    }
  }

  // ================= 流式画图 / 图解：直接落在当前板 =================

  void _onLessonChanged() {
    if (mounted) setState(() {});
  }

  ui.Color _lessonColor(String name) => switch (name) {
        'yellow' => ChalkColors.yellow,
        'blue' => ChalkColors.blue,
        _ => ChalkColors.cream,
      };

  /// 板书区域：按 360×260 的比例放进可见画布，再交给空位规划找位置。
  ui.Rect _lessonRect(ui.Rect area) {
    final side = math.min(area.width * 0.84,
        area.height * 0.84 * LessonStrokes.boardWidth / LessonStrokes.boardHeight);
    return ui.Rect.fromCenter(
      center: area.center,
      width: side,
      height: side * LessonStrokes.boardHeight / LessonStrokes.boardWidth,
    );
  }

  /// 板书锚点：可见画布里的一块空位（同一轮板书的所有步骤共用）。
  ui.Rect _lessonAnchor() {
    final area = _placementArea();
    return IntentLayout.placeAll(
      desired: [_lessonRect(area)],
      area: area,
      occupied: _occupiedRects(),
    ).rects.first;
  }

  /// 画图 / 图解：只发文字；板书流经适配器变成 `lesson_step` 工具调用，
  /// 与「当前板」共用同一个 agent 循环（预算、暂停、停止、撤销单元）。
  ///
  /// 每步一个撤销单元；失败或停止时已经落下的步骤保留。锚点在第一步前定一次，
  /// 后续步骤沿用同一映射（板书的后一步要接在前一步的图形上）。
  Future<void> _runVisualLesson(String text, AiBoardMode mode) async {
    if (_aiIntent.busy || _lesson.busy) return;
    final cfg = AiConfig.load();
    if (cfg == null || !cfg.isUsable) {
      _aiRetry = null;
      _showAiNotice(noticeFromTerminal(
          const AiRunTerminal(kind: AiTerminalKind.needsModel)));
      return;
    }
    final doc = _activeDoc;
    final area = _placementArea();
    final placed = IntentLayout.placeAll(
      desired: [_lessonRect(area)],
      area: area,
      occupied: _occupiedRects(),
    );
    final target = placed.rects.first;
    final warnings = <String>[];
    if (placed.hasOverlap) {
      warnings.add('空位不足：有内容会压到已有笔迹');
    }
    final transport = LessonStepsToolTransport(
      ChalkboardHome.debugLessonTransport?.call(cfg) ??
          AdaptiveVisualLessonTransport(cfg),
      question: text,
      mode: mode,
    );
    _dismissAiNotice();
    _aiRetry = null;
    _aiWorkShowTimer?.cancel();
    _aiWorkPhase = null;
    _lesson.begin(transport.cancel, mode);
    final result = await runToolAgent(
      messages: [
        {'role': 'system', 'content': lessonToolSystemPrompt(mode)},
        {'role': 'user', 'content': text},
      ],
      transport: transport,
      execute: (a) => _executeLessonStep(a.payload! as LessonStep, target,
          doc: doc, trackLesson: true),
      parse: (skill, args, parseWarnings) {
        if (skill.kind != IntentKind.lessonStep) {
          parseWarnings.add('这个模式只能用 $lessonStepToolType');
          return null;
        }
        return _parseToolArgs(skill, args, null, ChalkPalette.builtin,
            parseWarnings);
      },
      boardSnapshot: () {
        final d = _activeDoc;
        final n = d.strokes.where((s) => !s.style.eraser).length;
        return '板面：rev ${d.revision}，共 $n 笔';
      },
      // 画板被切走、页面已销毁都当停止：不再往旧板上写。
      isCancelled: () =>
          _lesson.stopRequested || !mounted || !identical(doc, _activeDoc),
      shouldHold: () => _lesson.paused,
      config: const ToolAgentConfig(stepHold: _stepHold),
    );
    if (!mounted) return;
    final written = _lesson.written;
    final stopped = _lesson.stopRequested;
    _lesson.end();
    warnings.addAll([for (final s in result.steps) ...s.warnings]);
    Object? failure = result.stopReason == 'error' ? result.error : null;
    if (failure == null && !stopped) {
      failure = switch (result.stopReason) {
        'done' when result.steps.isEmpty => const LessonFailure(
            LessonFailureKind.unsupported, '这个请求没有生成可画的步骤，请试试较简单的图或题目'),
        'timeout' => const FormatException('等待模型超时'),
        'maxSteps' => const FormatException('步骤太多，已停在上限'),
        'noProgress' => const FormatException('连续几步没有新内容'),
        _ => null,
      };
    }
    _finishVisualLesson(text, mode, written, stopped, failure, warnings);
  }

  /// 工具参数 → 动作：板书步骤走板书解析（坐标在 360×260 的板上），
  /// 其余走 JSON 计划的字段解析（共用上限与截图坐标映射）。
  IntentAction? _parseToolArgs(
    BoardSkill skill,
    Map args,
    CapturedBoard? image,
    ChalkPalette palette,
    List<String> warnings,
  ) {
    if (skill.kind == IntentKind.lessonStep) {
      try {
        return IntentAction(
          kind: IntentKind.lessonStep,
          payload: parseLessonStepData(Map<String, dynamic>.from(args)),
        );
      } on FormatException catch (e) {
        warnings.add(e.message);
        return null;
      }
    }
    return parseToolAction(skill, args, image, palette, warnings);
  }

  /// 执行一步板书：图元 → 笔画规格 → 按人类节奏落笔（一步一个撤销单元）。
  ///
  /// [trackLesson] 为真时把这一步的标题 / 说明交给字幕条（画图 / 图解模式）。
  Future<ToolExecution> _executeLessonStep(
    LessonStep step,
    ui.Rect target, {
    BoardDocument? doc,
    bool trackLesson = false,
  }) async {
    final d = doc ?? _activeDoc;
    if (!identical(d, _activeDoc)) {
      return const ToolExecution(rejected: '画板已切换，已停止');
    }
    if (trackLesson) _lesson.stepStarted(step);
    final built = await LessonStrokes.toSpecs(step,
        target: target, colorOf: _lessonColor);
    d.beginBatch();
    try {
      final added = built.strokes.isEmpty
          ? const <Stroke>[]
          : await _writeIntentStrokes(built.strokes,
              doc: d,
              cancelled: () =>
                  _lesson.stopRequested || _aiIntent.cancelRequested);
      if (trackLesson && mounted) _lesson.stepFinished();
      return ToolExecution(
        strokes: added.length,
        changed: added.isNotEmpty,
        summary: ['板书：${step.title}'],
        warnings: built.warnings,
      );
    } finally {
      d.endBatch();
    }
  }

  // ---- AI 落笔节奏：人类写字绘画，稍快一点（三条路径共用） ----

  /// 笔在板上的移动速度（世界单位/秒）：比人认真写画快约一倍。
  static const double _penSpeed = 700;

  /// 抬笔换笔：两笔之间的停顿。
  static const Duration _penLift = Duration(milliseconds: 60);

  /// 单笔封顶：很长的线也不拖成慢动作。
  static const Duration _maxStroke = Duration(milliseconds: 900);

  /// 一个批次封顶：超出就整体加速（一批最多拖 6 秒）。
  /// 批次 = 板书的一步 / 一次工具调用 / 一份 JSON 计划。
  static const Duration _batchBudget = Duration(seconds: 6);

  /// 板书步骤之间的停顿（读字幕）。
  static const Duration _stepHold = Duration(milliseconds: 500);

  /// 这一批的笔速：按「正常手速」和「6 秒内画完」取快者。
  double _aiPenSpeed(List<AiStrokeSpec> specs) {
    final total = specs.fold<double>(0, (sum, s) => sum + _pathLength(s.points));
    return math.max(_penSpeed, total * 1000 / _batchBudget.inMilliseconds);
  }

  /// 一笔要画多久：按笔画长度计时（笔头沿路径推进），短笔画也有下限。
  Duration _aiStrokeDuration(AiStrokeSpec spec, double speed) {
    final ms = (_pathLength(spec.points) / speed * 1000)
        .round()
        .clamp(24, _maxStroke.inMilliseconds);
    return Duration(milliseconds: ms);
  }

  /// 两点一线补中间点（最多 48 段）：让直线也能看到笔头推进。
  static List<ui.Offset> _densify(List<ui.Offset> pts) {
    final a = pts.first;
    final b = pts.last;
    final n = ((b - a).distance / 8).ceil().clamp(1, 48);
    return [for (var i = 0; i <= n; i++) ui.Offset.lerp(a, b, i / n)!];
  }

  static double _pathLength(List<ui.Offset> points) {
    var len = 0.0;
    for (var i = 1; i < points.length; i++) {
      len += (points[i] - points[i - 1]).distance;
    }
    return len;
  }

  void _finishVisualLesson(
    String text,
    AiBoardMode mode,
    int written,
    bool stopped,
    Object? failure,
    List<String> warnings,
  ) {
    final head = mode == AiBoardMode.draw ? 'AI 已画好' : 'AI 已讲完';
    if (failure == null && !stopped) {
      _showAiNotice(AiNotice(
        layer: AiNoticeLayer.result,
        terminal: AiTerminalKind.success,
        title: '$head（$written 步）',
        body: warnings.isEmpty ? null : warnings.take(2).join('；'),
      ));
      return;
    }
    if (stopped && failure == null) {
      _showAiNotice(AiNotice(
        layer: AiNoticeLayer.result,
        terminal: AiTerminalKind.stopped,
        title: written > 0
            ? '已停止，保留已画的 $written 步（可撤销）'
            : '已停止，画布没有改动',
      ));
      return;
    }
    final reason = failure is FormatException
        ? failure.message
        : '连接中断，请检查网络与模型端点后重试';
    _aiRetry = () => _runVisualLesson(text, mode);
    _showAiNotice(AiNotice(
      layer: AiNoticeLayer.error,
      terminal: AiTerminalKind.error,
      title: written > 0 ? 'AI 没有画完，已保留 $written 步' : 'AI 这次没有完成',
      body: reason,
      error: failure,
      actions: const [AiNoticeAction.retry],
    ));
  }

  /// 直接展示一条提示（B 结果态 / C 异常态），沿用 A/B/C 的样式与自动消失规则。
  void _showAiNotice(AiNotice notice) {
    if (!mounted) return;
    _aiWorkShowTimer?.cancel();
    _aiTerminalDelayTimer?.cancel();
    _aiWorkPhase = null;
    _aiWorkVisibleAt = null;
    _aiNotice = notice;
    _scheduleAiNoticeDismiss(notice);
    setState(() {});
  }

  /// 画图 / 图解的工作态字幕条：当前步骤的标题与说明 + 暂停 / 停止。
  Widget _lessonCard() {
    final maxWidth = math.min(MediaQuery.sizeOf(context).width - 32, 380.0);
    final head = _lesson.paused
        ? '已暂停'
        : (_lesson.mode == AiBoardMode.draw ? 'AI 正在画图' : 'AI 正在图解');
    final current = _lesson.written + (_lesson.writing ? 1 : 0);
    final waited = _lesson.elapsed.inSeconds;
    final progress = current == 0
        ? (waited > 0 ? '正在等第一步…已等 $waited 秒' : '正在等第一步…')
        : '第 $current 步';
    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: 200, maxWidth: maxWidth),
      child: Container(
        key: const Key('lesson-working'),
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 4),
        decoration: BoxDecoration(
          color: const Color(0xCC000000),
          // 与「当前板」工作态同一种胶囊外观（圆角 22）。
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: const Color(0x1FFFFFFF)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (_lesson.paused)
                  const Icon(CupertinoIcons.pause,
                      size: 14, color: Color(0xFF9FD8E8))
                else
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Color(0xFF9FD8E8)),
                  ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    '$head · $progress',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            if (_lesson.title.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 22, right: 6, top: 4),
                child: Text(
                  _lesson.caption.isEmpty
                      ? _lesson.title
                      : '${_lesson.title}：${_lesson.caption}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Color(0xB8FFFFFF), fontSize: 13, height: 1.35),
                ),
              )
            else if (current == 0 && waited >= 8)
              const Padding(
                padding: EdgeInsets.only(left: 22, right: 6, top: 4),
                child: Text(
                  '模型还在思考；在设置里关掉「思考」通常更快',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: Color(0xB8FFFFFF), fontSize: 13, height: 1.35),
                ),
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _lessonAction(
                  _lesson.paused ? '继续' : '暂停',
                  'lesson-toggle',
                  _lesson.togglePause,
                ),
                _lessonAction('停止', 'lesson-stop', _lesson.requestStop),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _lessonAction(String label, String key, VoidCallback onTap) =>
      Semantics(
        button: true,
        label: label,
        child: Pressable(
          key: Key(key),
          onTap: onTap,
          child: SizedBox(
            width: 56,
            height: 44,
            child: Center(
              child: Text(label,
                  style: const TextStyle(
                      color: Color(0xFF9FD8E8),
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
            ),
          ),
        ),
      );

  /// 取消：规划中放弃请求；落笔中立刻停笔（已写的那部分仍算一次可撤销的 AI 编辑）。
  void _cancelIntent() {
    _toolTransport?.cancel();
    _boardVerifier?.cancel();
    if (!_aiIntent.busy) return;
    _aiIntent.requestCancel();
    _onAiWorkPhase(AiWorkPhase.stopping);
  }

  // ================= 工具调用 agent（阶段二） =================

  bool _toolAgentUsable(AiConfig cfg) =>
      ChalkboardHome.debugToolTransport != null ||
      (kToolAgentEnabled &&
          !ToolSupportCache.knownUnsupported(cfg.endpoint, cfg.model));

  /// JEV 路由：没配端点 / 失败 / 超时 → null（调用方回本地规则）。
  Future<JevRoute?> _jevRoute(String text) async {
    if (text.trim().isEmpty) return null;
    final hook = ChalkboardHome.debugJevRoute;
    if (hook != null) return hook(text);
    final cfg = JevConfig.load();
    if (cfg == null || !cfg.isUsable) return null;
    return JevRouter(cfg).route(text);
  }

  /// 智能完善入口（长按 / 面板动作）：优先走 agent（工具调用 + 作品策略 + 校验者），
  /// 端点不支持工具调用时退回 JSON 计划。
  Future<void> _runEnhanceEntry() async {
    final cfg = AiConfig.load();
    if (cfg != null && cfg.isUsable && _toolAgentUsable(cfg)) {
      await _runAgent(text: '', enhance: true);
    } else {
      await _runEnhance();
    }
  }

  /// 工具调用循环：模型按工具逐个调用，本地校验并执行，结果回传后再决定下一步。
  ///
  /// - 端点不支持工具调用、或一笔没动就传输失败时，退回 JSON 计划（带本地兜底）；
  ///   已经动过板之后失败则如实报告。
  /// - 有进展后交给校验者看一张新截图（最多 1 次）；不达标就把问题追加给模型修正。
  /// - 完善模式下，板面还有明显空白却一笔没落，就追加一次要求（最多 1 次）。
  /// - [routedRole]：调用方给的 JEV 角色结论（拿不准已折成全能）；null = 按本地规则。
  /// - [sendImage]：false = 这次请求不涉及板上内容，不截图、不带板面摘要、不校验。
  Future<void> _runAgent({
    required String text,
    required bool enhance,
    AgentRole? routedRole,
    bool sendImage = true,
  }) async {
    if (_aiIntent.busy) return;
    final cfg = AiConfig.load();
    if (cfg == null || !cfg.isUsable) {
      await (enhance ? _runEnhance() : _runIntent(text, sendImage: sendImage));
      return;
    }
    final doc = _activeDoc;
    final area = _placementArea();
    final boardEmpty = !doc.strokes.any((s) => !s.style.eraser);
    final free = _freeRatio(area);
    final freePct = (free * 100).round();
    // 提示与忙碌位先立起来：截图期间用户就能看到「AI 正在看画布」并可取消。
    _beginAiNotice(text);
    // 「重试」原样再跑这一轮（参数都在这里），不重新弹面板。
    _aiRetry = () => _runAgent(
        text: text,
        enhance: enhance,
        routedRole: routedRole,
        sendImage: sendImage);
    _aiIntent.beginPlanning();
    _onAiWorkPhase(AiWorkPhase.preparing);
    CapturedBoard? image;
    if (sendImage) {
      try {
        image = await BoardCapture.captureRegion(doc, area)
            .timeout(const Duration(seconds: 3));
      } catch (_) {
        image = null;
      }
    }
    if (_aiIntent.cancelRequested) {
      _aiIntent.endPlanning();
      _onAiTerminal(const AiRunTerminal(kind: AiTerminalKind.cancelled));
      return;
    }
    final obs = BoardObservation.build(
        doc: doc, area: area, image: image, annotations: _annotations);
    final palette = ChalkPalette.fromChalks([
      for (final p in _presets) (chalkColorWord(p.color), p.color),
    ]);
    // 角色：JEV 有结论就用它；没配 / 失败时按本地规则（单一意图交给专职角色，
    // 多意图或拿不准走全能）。
    final role = enhance
        ? AgentRole.general
        : (routedRole ?? routeAgentRole(text) ?? AgentRole.general);
    final spec = kAgentRoles[role]!;
    final skills = spec.skills;
    // 空板完善：本地掷硬币二选一（与 JSON 路径一致）。
    String? emptyDirective;
    if (enhance && boardEmpty) {
      emptyDirective = math.Random().nextBool()
          ? '请直接画一个有意思的场景（多个物体 + 排版），给用户一个惊喜。'
          : '请写一小段文字，并配一张图。';
    }
    final userText = StringBuffer()
      ..writeln(enhance
          ? '用户长按了 AI 按钮（没有说话）：请按「智能完善」处理当前黑板。'
              '${emptyDirective != null ? '\n$emptyDirective' : ''}'
          : '用户的话：$text');
    if (sendImage) {
      userText
        ..writeln(image != null ? '当前黑板截图见附图（已有内容请避开）。' : '本次没有截图。')
        ..writeln(obs.summary)
        ..writeln('板面快照：rev ${obs.snapshot.revision}，'
            '${obs.snapshot.regions.length} 个区域')
        ..writeln('板面空白约 $freePct%（估算；空白处可以落笔）。');
    } else {
      userText.writeln('本次不带板面信息（用户的话不涉及板上内容）：'
          '请只按这句话在可落笔区域内完成。');
    }
    final messages = <Map<String, dynamic>>[
      {
        'role': 'system',
        'content': toolSystemPrompt(
          img: image,
          bounds: area,
          palette: palette,
          enhance: enhance,
          skills: skills,
          roleNote: spec.promptNote,
        ),
      },
      {
        'role': 'user',
        'content': image != null
            ? <Map<String, dynamic>>[
                {'type': 'text', 'text': userText.toString()},
                {
                  'type': 'image_url',
                  'image_url': {'url': 'data:image/png;base64,${image.base64Png}'},
                },
              ]
            : userText.toString(),
      },
    ];
    final transport = _toolTransport =
        ChalkboardHome.debugToolTransport?.call(cfg) ??
            HttpToolTransport(cfg, skills: skills);
    _toolLessonAnchor = null;
    final request = enhance ? '让黑板上的想法变得更完整、更清晰、更容易理解' : text;
    ToolAgentResult result;
    try {
      result = await runToolAgent(
        messages: messages,
        transport: transport,
        execute: _executeToolAction,
        parse: (skill, args, warnings) {
          if (skills != null && !skills.any((s) => s.type == skill.type)) {
            // 角色边界在本地强制：模型越权调用别的角色的工具，一律不执行。
            warnings.add('「${skill.type}」不在${spec.label}的职责范围内');
            return null;
          }
          return _parseToolArgs(skill, args, image, palette, warnings);
        },
        boardSnapshot: () {
          final d = _activeDoc;
          final n = d.strokes.where((s) => !s.style.eraser).length;
          return '板面：rev ${d.revision}，共 $n 笔';
        },
        isCancelled: () => _aiIntent.cancelRequested,
        onStep: (step) => _onAiWorkPhase(
            step == 1 ? AiWorkPhase.preparing : AiWorkPhase.continuing),
        verify: (steps) => _verifyAgentRun(cfg, request, steps),
        // 这次不带板面（用户的话不涉及板上内容）就不校验：校验要截板面。
        maxVerifies: kVerifyEnabled && sendImage ? 1 : 0,
        // 作品策略：完善模式下，板面还有明显空白却一笔没落 → 再要一次（上限 1 次）。
        policy: enhance && !boardEmpty && free >= 0.25
            ? (_) async => '你还没有给出任何可落笔的动作。板面还有约 $freePct% 空白，'
                '请先说明作品类型（预设）与整体构图，再按该类型把作品补足到完整'
                '（write / draw_svg / move / 装饰都可以），不要只堆元素；'
                '确实没有可补充的再直接说明原因。'
            : null,
        maxPolicies: 1,
      );
    } finally {
      _toolTransport = null;
      _toolLessonAnchor = null;
    }
    if (!mounted) return;
    _aiIntent.endPlanning();
    if (result.steps.isEmpty &&
        (result.stopReason == 'error' || result.stopReason == 'done')) {
      // 一笔没动：传输失败，或模型压根没调工具。退回 JSON 计划（带本地兜底）。
      debugPrint('[agent] 工具通道没有产出（${result.stopReason}），改走 JSON 计划');
      _dismissAiNotice();
      await (enhance ? _runEnhance() : _runIntent(text, sendImage: sendImage));
      // 退回的路径会改写「重试」：仍按原样（工具调用优先）重跑。
      _aiRetry = () => _runAgent(
          text: text,
          enhance: enhance,
          routedRole: routedRole,
          sendImage: sendImage);
      return;
    }
    _finishToolAgent(text, result, enhance: enhance);
  }

  /// 校验者：截一张执行后的板面，让模型核对结果是否达到要求。
  ///
  /// 截图失败、端点失败、看不清都返回 null（跳过）——校验只锦上添花，
  /// 绝不因此拦住已经画好的结果。
  Future<String?> _verifyAgentRun(
    AiConfig cfg,
    String request,
    List<ToolAgentStep> steps,
  ) async {
    if (!kVerifyEnabled || _aiIntent.cancelRequested) return null;
    CapturedBoard? shot;
    try {
      shot = await BoardCapture.captureRegion(_activeDoc, _placementArea())
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      shot = null;
    }
    if (_aiIntent.cancelRequested || !mounted) return null;
    if (shot == null) {
      // 测试里离屏截图不一定能完成：注入了校验者就跳过截图这一步。
      if (ChalkboardHome.debugVerifier == null) return null;
      shot = CapturedBoard(
        base64Png: '',
        worldRect: _placementArea(),
        pxW: 1,
        pxH: 1,
      );
    }
    _onAiWorkPhase(AiWorkPhase.verifying);
    final verifier = _boardVerifier =
        ChalkboardHome.debugVerifier?.call(cfg) ?? HttpBoardVerifier(cfg);
    try {
      final done = [for (final s in steps) ...s.summary].join('；');
      final r =
          await verifier.verify(request: request, done: done, image: shot);
      return r.ok ? null : r.issues;
    } catch (_) {
      return null;
    } finally {
      _boardVerifier = null;
    }
  }

  /// 执行一个工具调用：范围校验 → 空位规划 → 本地执行（一次调用一个撤销单元）。
  Future<ToolExecution> _executeToolAction(IntentAction a) async {
    if (a.kind == IntentKind.switchBoard || a.kind == IntentKind.addBoard) {
      return const ToolExecution(rejected: '此请求只获准操作当前板，不会切板或新增板');
    }
    if (a.kind == IntentKind.lessonStep) {
      final step = a.payload;
      if (step is! LessonStep) {
        return const ToolExecution(rejected: '板书步骤数据无效');
      }
      // 同一次运行里的多步板书共用一个锚点（后一步要接在前一步的图形上）。
      final anchor = _toolLessonAnchor ??= _lessonAnchor();
      return _executeLessonStep(step, anchor);
    }
    final doc = _activeDoc;
    _onAiWorkPhase(AiWorkPhase.writing);
    var plan = IntentPlan(
      goal: IntentGoal.enhance,
      understanding: '',
      note: '',
      actions: [a],
    );
    if (boardSkillFor(a.kind)?.scope == SkillScope.content) {
      plan = _avoidExisting(plan);
    }
    final exec = await IntentExecutor.resolve(
      plan: plan,
      seed: DoodleSeed.hash('tool', roll: _intentSceneRoll++),
      recentSamples: _doodleRecent,
    );
    final nav = _applyNavigation(exec.navigation);
    final boardBefore = doc.contentBounds;
    doc.beginBatch();
    try {
      final moved = BoardTransform.applyMoves(doc, exec.transform);
      final decorations = BoardTransform.decorationsFor(doc, exec.transform,
          boardBounds: boardBefore);
      final specs = [...exec.strokes, ...decorations];
      final added = specs.isEmpty
          ? const <Stroke>[]
          : await _writeIntentStrokes(specs,
              doc: doc, cancelled: () => _aiIntent.cancelRequested);
      return ToolExecution(
        strokes: added.length,
        changed: added.isNotEmpty || moved || nav.changed,
        viewChanged: nav.viewChanged,
        summary: exec.summary,
        warnings: [...exec.warnings, ...nav.warnings],
      );
    } finally {
      doc.endBatch();
    }
  }

  void _finishToolAgent(String text, ToolAgentResult result,
      {bool enhance = false}) {
    final goal = enhance ? IntentGoal.enhance : IntentGoal.done;
    final understanding =
        result.finalText.isEmpty ? '（模型未说明）' : result.finalText;
    final steps = [
      for (final s in result.steps)
        StepReport(
          step: s.step,
          goal: goal,
          understanding: understanding,
          summary: s.summary,
          warnings: s.warnings,
          strokesWritten: s.strokes,
          viewChanged: s.viewChanged,
        ),
    ];
    if (enhance && result.stopReason == 'done') {
      // 完善的收尾要说清「补了什么」还是「认为已经完善」，不套用通用标题。
      _showAiNotice(AiNotice(
        layer: AiNoticeLayer.result,
        terminal: AiTerminalKind.success,
        title: result.strokes > 0 ? '已完善' : 'AI 认为当前板面已经很完善',
        steps: steps,
        actions: steps.isEmpty
            ? const []
            : const [AiNoticeAction.details],
        strokes: result.strokes,
      ));
      return;
    }
    final outcome = IntentOutcome(
      goal: goal,
      understanding: understanding,
      note: '',
      summary: const [],
      warnings: [for (final s in result.steps) ...s.warnings].take(6).toList(),
      execution: const IntentExecution(
        strokes: [],
        transform: TransformPlan(understanding: '', actions: [], note: ''),
        warnings: [],
        summary: [],
      ),
      userText: text,
    );
    _onAiTerminal(terminalFromLoop(IntentLoopResult(
      steps,
      result.stopReason,
      outcome: outcome,
      error: result.error,
    )));
  }

  /// 规划：AI 看整板截图给语义动作；失败**只**落本地规则，不换服务再试。
  ///
  /// [sendImage] = false：这次请求不涉及板上内容，不截图、不带板面摘要 / 快照 /
  /// 项目摘要，也不做局部放大重读——请求里只有用户这句话。
  Future<IntentOutcome> _planIntent(String text,
      {bool enhance = false,
      String? stepFeedback,
      bool sendImage = true}) async {
    // 规划开始前先看取消位：截图/OCR 阶段取消同样生效（不是只在 HTTP 阶段）。
    if (_aiIntent.cancelRequested) throw const IntentCancelled();
    // 同一句话每次执行都换一批涂鸦样本与姿态（不再固定成一张）；
    // 单次请求内 planner 与 executor 共用这个种子，场景本身仍然自洽。
    final sceneSeed =
        DoodleSeed.hash(enhance ? 'enhance' : text, roll: _intentSceneRoll++);
    final cfg = AiConfig.load();
    if (cfg == null || !cfg.isUsable) {
      throw const IntentNeedsModel('AI');
    }
    final doc = _activeDoc;

    // 空白板 = 没有任何可见笔迹。AI 上一轮自己画的也算内容：
    // 再次长按时它要在自己的基础上继续画，而不是当空板重新随机发挥。
    final boardEmpty = !doc.strokes.any((s) => !s.style.eraser);
    // 空板随机发挥：本地掷硬币二选一（每次都换），给用户一个惊喜。
    String? emptyDirective;
    if (enhance && boardEmpty) {
      emptyDirective = math.Random().nextBool()
          ? '请直接画一个有意思的场景（多个物体 + 排版），给用户一个惊喜。'
          : '请写一小段文字，并配一张图。';
    }

    // 截图范围 = 允许落笔的区域（同一个矩形）：以前截图按内容包围盒、落笔却夹到
    // 可见视口，两个坐标系不一致，模型可能画到看不见的地方再被静默挪回来。
    final area = _placementArea();
    final free = _freeRatio(area);
    final freePct = (free * 100).round();
    CapturedBoard? image;
    if (sendImage) {
      try {
        // 截图必须有时限：离屏渲染偶发不返回时不能让 AI 一直转圈，
        // 超时就退化为纯文本请求（不带图），语义动作照常可解析。
        image = await BoardCapture.captureRegion(doc, area)
            .timeout(const Duration(seconds: 3));
      } catch (_) {
        image = null;
      }
    }
    var obs = BoardObservation.build(
        doc: doc, area: area, image: image, annotations: _annotations);
    // 截图尺寸、簇数只进调试日志，不再进入用户提示。
    final shot = image == null ? '没有截图' : '截图 ${image.pxW}×${image.pxH}';
    final aiClusters = obs.snapshot.regions.where((r) => r.hasAi).length;
    debugPrint('[intent] $shot regions=${obs.snapshot.regions.length} '
        'aiClusters=$aiClusters boardEmpty=$boardEmpty '
        'strokes=${doc.strokes.length}');
    // 本地 OCR 只补「区域标注」提示，不改变主流程：未加载/超时/没文字都继续。
    if (image != null && LocalOcr.instance.isLoadedFor(loadOcrLanguage())) {
      if (_aiIntent.cancelRequested) throw const IntentCancelled();
      final added = await _regionOcr.enrich(
        image: image,
        snapshot: obs.snapshot,
        cache: _annotations,
      );
      if (_aiIntent.cancelRequested) throw const IntentCancelled();
      if (added > 0) {
        // 标注已写入：重建观察，让请求带上区域标注（同一修订号，区域 id 不变）。
        obs = BoardObservation.build(
            doc: doc, area: area, image: image, annotations: _annotations);
      }
    }

    if (_aiIntent.cancelRequested) throw const IntentCancelled();
    final transport = _aiIntent.transport =
        ChalkboardHome.debugIntentTransport?.call(cfg) ??
            HttpIntentTransport(cfg);
    // AI 只能从用户粉笔盒里挑颜色（与黑板底色对比度不够的粉笔已被剔除）。
    final palette = ChalkPalette.fromChalks([
      for (final p in _presets) (chalkColorWord(p.color), p.color),
    ]);
    final projectObs = ProjectObservation(
      mode: _mode == StudioMode.infinite ? 'infinite' : 'paged',
      boardCount: _engines.length,
      currentBoard: _page.clamp(0, _engines.length - 1),
      boards: [
        for (var i = 0; i < _engines.length; i++)
          BoardBrief(
            index: i,
            strokes:
                _engines[i].doc.strokes.where((s) => !s.style.eraser).length,
            hasAi:
                _engines[i].doc.strokes.any((s) => s.author == StrokeAuthor.ai),
            preview: i == _page ? _ocrPreview(obs.snapshot) : null,
          ),
      ],
      board: obs,
      zoom: _mode == StudioMode.infinite ? _infinite.scale : 1.0,
      visibleWorld:
          _mode == StudioMode.infinite && _infinite.viewport != ui.Size.zero
              ? _infinite.camera.visibleWorld(_infinite.viewport)
              : null,
      contentBounds: doc.contentBounds,
    );
    IntentRequest req(
            {bool repair = false,
            ThinkingMode? thinking,
            int? maxTokens,
            bool compact = false,
            String? feedback}) =>
        IntentRequest(
          userText: text,
          // AI 主路径 draw_svg 自由作画，不再需要 345 类目录。
          categories: const [],
          image: sendImage ? obs.image : null,
          bounds: area,
          structure: sendImage
              ? '${obs.summary}\n本次只获准操作当前板，不允许切板或新增板。'
                  '\n板面空白约 $freePct%（估算；空白处可以落笔）。'
              : '本次不带板面信息（用户的话不涉及板上内容）。',
          board: sendImage ? obs.snapshot : null,
          repair: repair,
          thinkingOverride: thinking,
          enhance: enhance,
          emptyDirective: emptyDirective,
          palette: palette,
          history: sendImage ? _intentHistory.turns : const [],
          projectSummary: sendImage ? projectObs.summary : null,
          stepFeedback: feedback ?? stepFeedback,
          maxTokensOverride: maxTokens,
          compact: compact,
        );
    try {
      IntentPlan plan;
      try {
        plan = await transport.planFor(req());
      } on IntentCancelled {
        rethrow;
      } on FormatException catch (first) {
        debugPrint('[intent] 首次输出不合格式：$first');
        final kind = first is IntentOutputError ? first.kind : null;
        final reasoningOnly = kind == IntentOutputKind.reasoningOnly;
        final truncated = kind == IntentOutputKind.truncated;
        final budgetMissing = first is IntentOutputError && first.budgetMissing;
        if (budgetMissing) {
          // 端点没接受任何预算字段：再重试也不会“加大预算”，直接给出可操作提示。
          throw const IntentRejected(
              '端点没有接受输出预算字段（max_tokens / max_completion_tokens）；'
              '请在设置里换一个支持输出预算的端点或模型');
        }
        if (reasoningOnly && cfg.thinking != ThinkingMode.off) {
          // 推理型模型把 token 花在推理上：关思考 + 精简重试一次（预算不再递增）。
          _onAiWorkPhase(AiWorkPhase.retrying);
          try {
            plan = await transport.planFor(
                req(thinking: ThinkingMode.off, repair: true, compact: true));
          } on FormatException catch (second) {
            debugPrint('[intent] 关闭思考后仍不合格式：$second');
            throw IntentRejected(_formatFailureText(second, thinkingOff: true));
          }
        } else {
          // 截断不再“加大预算”，而是精简输出；其它格式问题只 repair。
          final compactRetry = truncated || reasoningOnly;
          _onAiWorkPhase(AiWorkPhase.retrying);
          try {
            plan = await transport
                .planFor(req(repair: true, compact: compactRetry));
          } on FormatException catch (second) {
            debugPrint('[intent] 重述仍不合格式：$second');
            // 两次都不行 → 拒绝，**不落本地**：本地规则只会画物体，
            // 用它顶替「续写」等于画了用户没要求的东西。
            throw IntentRejected(
                _formatFailureText(second, thinkingOff: reasoningOnly));
          }
        }
      } catch (e) {
        // 重试/重述阶段被用户取消：继续往上抛，绝不能落本地兜底。
        if (e is IntentCancelled) rethrow;
        // 传输层失败 = AI 不可用 → 按目标决定有没有本地兜底。
        debugPrint('[intent] AI 不可用：$e');
        if (enhance) {
          // 空板 + 场景绘画可以本地兜底；其余（读板 / 文字+配图）一律明说需要模型。
          if (boardEmpty &&
              emptyDirective != null &&
              emptyDirective.startsWith('请直接画')) {
            final router = await DoodleRouter.load();
            final lib = await DoodleLibrary.load();
            return await _localOutcome(_randomTheme(), router, lib,
                reason: '$e', seed: sceneSeed);
          }
          throw const IntentNeedsModel('智能完善');
        }
        final router = await DoodleRouter.load();
        final lib = await DoodleLibrary.load();
        return await _localOutcome(text, router, lib,
            reason: '$e', seed: sceneSeed);
      }

      // 局部放大重读：只对需要读板的目标、且模型指出了区域；硬上限 1 次。
      if (sendImage) {
        plan = await _refineByZoom(plan, text, transport, obs.snapshot,
            enhance: enhance,
            emptyDirective: emptyDirective,
            boardEmpty: boardEmpty,
            palette: palette);
      }

      final reason = validateIntentPlan(plan, boardEmpty: boardEmpty);
      if (reason != null) throw IntentRejected('AI 给的计划不自洽：$reason');

      // readback 与本地 OCR 交叉验证：不一致只提示、不阻断（OCR 也可能错）。
      plan = _checkReadback(plan, obs.snapshot);

      if (plan.goal == IntentGoal.done) {
        // 多步循环收工：不落笔。
        return IntentOutcome(
          goal: plan.goal,
          understanding: plan.understanding,
          note: plan.note,
          summary: const [],
          warnings: plan.warnings,
          execution: IntentExecution(
            strokes: const [],
            transform: TransformPlan(
                understanding: plan.understanding,
                actions: const [],
                note: plan.note),
            warnings: const [],
            summary: const [],
          ),
          readback: plan.readback,
          userText: text,
        );
      }

      if (plan.goal == IntentGoal.unclear) {
        return IntentOutcome(
          goal: plan.goal,
          understanding: plan.understanding,
          note: plan.note,
          summary: const [],
          warnings: plan.warnings,
          execution: await IntentExecutor.resolve(
            plan: plan,
            seed: sceneSeed,
            recentSamples: _doodleRecent,
          ),
          readback: plan.readback,
          question: plan.question ?? '没太看懂，能说得具体一点吗？',
          userText: text,
        );
      }

      // 模型给的位置只是「想画在哪」；真正落笔前必须在本地避开已有笔迹。
      plan = _avoidExisting(plan);
      var exec = await IntentExecutor.resolve(
        plan: plan,
        seed: sceneSeed,
        recentSamples: _doodleRecent,
      );
      if (enhance &&
          exec.isEmpty &&
          !boardEmpty &&
          free >= 0.25 &&
          !_aiIntent.cancelRequested) {
        // 板面还有明显空白却什么都不做：再要一次，必须新增内容（硬上限 1 次）。
        _onAiWorkPhase(AiWorkPhase.retrying);
        try {
          final again = await transport.planFor(req(feedback:
              '上一轮你没有给出任何可落笔的动作。板面还有约 $freePct% 空白，'
              '请先在 note 里选定作品类型（预设）与整体构图，再按该类型把作品补足到完整'
              '（write / draw_svg / move / 装饰都可以），不要只堆元素；'
              '确实没有可补充的再给空 actions。'));
          final why = validateIntentPlan(again, boardEmpty: boardEmpty);
          if (why == null &&
              again.goal != IntentGoal.done &&
              again.goal != IntentGoal.unclear) {
            plan = _avoidExisting(again);
            exec = await IntentExecutor.resolve(
              plan: plan,
              seed: sceneSeed,
              recentSamples: _doodleRecent,
            );
          }
        } catch (e) {
          // 取消必须穿透；其它失败保留首轮结果（照常提示，不因此报错）。
          if (e is IntentCancelled) rethrow;
          debugPrint('[intent] 智能完善追问失败：$e');
        }
      }
      return IntentOutcome(
        goal: plan.goal,
        understanding: plan.understanding,
        note: plan.note,
        summary: exec.summary,
        warnings: exec.warnings,
        execution: exec,
        readback: plan.readback,
        question: plan.question,
        userText: text,
      );
    } finally {
      _aiIntent.transport = null;
    }
  }

  /// readback 与本地 OCR 交叉验证：只提示，不阻断（OCR 本身也可能错）。
  IntentPlan _checkReadback(IntentPlan plan, BoardSnapshot snapshot) {
    final targets = [
      for (final t in plan.targets)
        if (t.rect != null) t.rect!,
    ];
    final check = checkReadback(
      readback: plan.readback,
      snapshot: snapshot,
      targets: targets,
    );
    final warning = check.warning;
    if (warning == null) return plan;
    debugPrint('[intent] readback 与 OCR 不一致'
        '（覆盖 ${(check.coverage * 100).round()}%）：$warning');
    return plan.copyWith(
      warnings: [...plan.warnings, warning].take(6).toList(),
    );
  }

  /// 把格式失败翻译成一句可操作的话（区分「只有推理」「被截断」「没 JSON」「JSON 坏」）。
  String _formatFailureText(Object e, {bool thinkingOff = false}) {
    if (e is IntentOutputError) {
      return switch (e.kind) {
        IntentOutputKind.reasoningOnly => thinkingOff
            ? '模型只返回了推理过程、没有正文（已请求关闭思考但端点可能不支持）——请换一个非推理模型'
            : '模型只返回了推理过程、没有正文——在设置里把「思考」设为「关闭」，'
                '或换个非推理模型（有的端点会忽略该开关）',
        IntentOutputKind.truncated => '模型输出被截断（32K 上限仍不够或端点忽略预算）——'
            '请减少场景元素/拆分步骤，或换支持更大输出的模型',
        IntentOutputKind.noJson => '模型没有输出 JSON',
        IntentOutputKind.badJson => '模型输出的 JSON 不合法',
        IntentOutputKind.badGoal => '模型没给出可识别的 goal',
      };
    }
    return '模型输出格式不对';
  }

  /// 局部放大重读（受限循环的唯一一步）。
  ///
  /// 只在「需要读板的目标 + 模型给出了目标区域」时触发，**硬上限 1 次额外往返**；
  /// 修订结果不合法或失败时保留首版——重读是锦上添花，不能让首版变差。
  Future<IntentPlan> _refineByZoom(
    IntentPlan plan,
    String text,
    IntentTransport transport,
    BoardSnapshot board, {
    bool enhance = false,
    String? emptyDirective,
    bool boardEmpty = false,
    ChalkPalette palette = ChalkPalette.builtin,
  }) async {
    final strictMath = needsStrictMathReadback(plan: plan, userText: text);
    if (!shouldZoomReadback(plan) && !strictMath) return plan;
    final t = plan.targets.isNotEmpty
        ? plan.targets.first.rect
        : _activeDoc.contentBounds;
    if (t == null) return plan;
    // 优先按真实笔画区域裁剪，而不是模型给的矩形：区域来自笔画簇，更贴内容。
    final region = board.regionAt(t);
    final zoomArea = (region?.rect ?? t).inflate(24);
    // 局部放大重读是内部校验步骤，不单独报状态；A 工作态保持当前阶段。
    CapturedBoard? zoomImg;
    try {
      zoomImg = await BoardCapture.captureRegion(_activeDoc, zoomArea)
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      return plan;
    }
    if (zoomImg == null) return plan;
    try {
      final zoomObs = BoardObservation.build(
          doc: _activeDoc,
          area: zoomArea,
          image: zoomImg,
          annotations: _annotations);
      final refined = await transport.planFor(IntentRequest(
        userText: strictMath ? '$text${strictReadbackSuffix()}' : text,
        categories: const [],
        image: zoomImg,
        bounds: zoomArea,
        zoom: true,
        structure: zoomObs.summary,
        board: zoomObs.snapshot,
        enhance: enhance,
        emptyDirective: emptyDirective,
        palette: palette,
        history: _intentHistory.turns,
      ));
      if (validateIntentPlan(refined, boardEmpty: boardEmpty) != null) {
        return plan;
      }
      // 把这次读到的原文挂到区域上：下一轮 prompt 会带上，避免重复读错。
      final readback = refined.readback?.trim();
      // 不要把「仍然只有数字」的读法写进缓存，否则下一轮会被错误标注带偏。
      final trustworthy = readback != null &&
          readback.isNotEmpty &&
          (!strictMath || RegExp(r'[+\-×÷=xXyY?]').hasMatch(readback));
      if (trustworthy) {
        final zr = zoomObs.snapshot.regionAt(t) ?? region;
        if (zr != null) {
          _annotations.put(
              zr, RegionAnnotation(text: readback, source: 'vlm_readback'));
        }
      }
      return refined;
    } on IntentCancelled {
      rethrow;
    } catch (e) {
      debugPrint('[intent] 放大重读失败，保留首版：$e');
      return plan;
    }
  }

  /// 空板「随机发挥」的本地兜底主题（模型不可用、且抽到场景绘画时用）。
  static const List<String> _surpriseThemes = <String>[
    '房子 小猫',
    '太阳 大树',
    '汽车',
    '小鸟 花',
    '鱼 水草',
  ];

  String _randomTheme() =>
      _surpriseThemes[math.Random().nextInt(_surpriseThemes.length)];

  /// AI 不可用时的本地兜底：**只有「画物体」有**。
  ///
  /// 猜到别的目标（续写/解答/纠错/强调/整理/写字）就明说需要模型——
  /// 不许拿物体库去顶替，否则就是那句答非所问的「换个词试试」。
  Future<IntentOutcome> _localOutcome(
    String text,
    DoodleRouter router,
    DoodleLibrary lib, {
    required String reason,
    required int seed,
  }) async {
    final guess = localGoalGuess(text);
    if (guess != null && !guess.hasLocalFallback) {
      throw IntentNeedsModel(guess.label);
    }
    final raw = _localIntentPlan(text, router, seed: seed);
    if (raw.actions.isEmpty) {
      throw IntentNeedsModel(guess?.label ?? '这个需求');
    }
    // 本地兜底同样要避开已有笔迹（含上一轮 AI 的笔迹）。
    final plan = _avoidExisting(raw);
    final exec = await IntentExecutor.resolve(
      plan: plan,
      router: router,
      library: lib,
      seed: seed,
      recentSamples: _doodleRecent,
      allowQuickDraw: true,
    );
    return IntentOutcome(
      goal: IntentGoal.drawObject,
      understanding: plan.understanding,
      note: plan.note,
      summary: exec.summary,
      warnings: [...exec.warnings, 'AI 不可用：$reason'],
      execution: exec,
      fromLocal: true,
      userText: text,
    );
  }

  /// 本地兜底：把一句话按本地别名拆成多个物体，落在当前可见画布。
  IntentPlan _localIntentPlan(String text, DoodleRouter router,
      {required int seed}) {
    final size = _traceContentBox();
    final items = DoodleScenePlanner.plan(
      query: text,
      router: router,
      box: ui.Rect.fromCenter(
        center: _traceAnchor(),
        width: size.width,
        height: size.height,
      ),
      seed: seed,
    );
    if (items.isEmpty) {
      return IntentPlan(
        goal: IntentGoal.drawObject,
        understanding: '没认出「$text」里可以画的物体',
        note: '本地规则只认得 345 类手绘物体',
        actions: const [],
        warnings: const ['本地规则没命中；换个词（如「小猫和房子」）再试'],
      );
    }
    return IntentPlan(
      goal: IntentGoal.drawObject,
      understanding: '按本地规则画：${items.map((e) => e.zh).join('、')}',
      note: '本地规则排版（未经模型）',
      actions: [
        for (final it in items)
          IntentAction(
            kind: IntentKind.draw,
            rect: it.rect,
            category: it.name,
          ),
      ],
    );
  }

  /// 已有笔迹的包围盒（**含 AI 自己上一轮的笔迹**），用于空位规划。
  List<ui.Rect> _occupiedRects() {
    final out = <ui.Rect>[];
    for (final s in _activeDoc.strokes) {
      if (s.style.eraser) continue;
      out.add(BoardDocument.strokeBounds(s));
    }
    return out;
  }

  /// 可落笔的区域：当前可见画布（顶栏与工具坞之间）。
  ui.Rect _placementArea() {
    final size = _traceContentBox();
    return ui.Rect.fromCenter(
      center: _traceAnchor(),
      width: size.width,
      height: size.height,
    );
  }

  /// 可见画布里大概还有多少空白（0–1）。已有笔迹按包围盒面积粗算，重叠会高估占用。
  double _freeRatio(ui.Rect area) {
    if (area.isEmpty) return 0;
    var used = 0.0;
    for (final r in _occupiedRects()) {
      final hit = r.intersect(area);
      if (hit.width > 0 && hit.height > 0) used += hit.width * hit.height;
    }
    return (1 - used / (area.width * area.height)).clamp(0.0, 1.0);
  }

  /// 把「新内容」动作（写字/画物体）推到不压已有笔迹的空位。
  ///
  /// 装饰（框/下划线）与移动指向的是**用户已有内容**，绝不能挪；
  /// 只有新画的东西才重排。放不下时告警，不静默叠。
  IntentPlan _avoidExisting(IntentPlan plan) {
    final idx = <int>[];
    final desired = <ui.Rect>[];
    for (var i = 0; i < plan.actions.length; i++) {
      final a = plan.actions[i];
      // 哪些动作算「新内容」由技能注册表决定（content 范围）。
      if (boardSkillFor(a.kind)?.scope == SkillScope.content && a.rect != null) {
        idx.add(i);
        desired.add(a.rect!);
      }
    }
    if (desired.isEmpty) return plan;
    final res = IntentLayout.placeAll(
      desired: desired,
      area: _placementArea(),
      occupied: _occupiedRects(),
    );
    final actions = [...plan.actions];
    for (var k = 0; k < idx.length; k++) {
      final a = actions[idx[k]];
      actions[idx[k]] = IntentAction(
        kind: a.kind,
        rect: res.rects[k],
        text: a.text,
        category: a.category,
        svg: a.svg,
        label: a.label,
        color: a.color, // 避让只挪位置，模型挑的颜色要保留
        colorName: a.colorName,
      );
    }
    final warnings = [...plan.warnings];
    if (res.hasOverlap) {
      warnings.add('空位不足：有 ${res.overlapCount} 处会压到已有笔迹');
    }
    return plan.copyWith(actions: actions, warnings: warnings.take(6).toList());
  }

  /// 落笔：移动 → 装饰 → 内容笔画；整轮（移动 + 落笔）合并成一次普通撤销。
  /// 返回结构化进展（落笔数 / 是否真的改变了什么 / 视图是否变化），
  /// 供有界循环判断「这一步算不算进展」。
  Future<StepCommit> _commitIntent(IntentOutcome outcome) async {
    if (_aiIntent.writing) return StepCommit.none;
    _aiIntent.writing = true;
    final exec = outcome.execution;
    // 视图/板组动作先执行（切板/聚焦），再在最终板上落笔。
    final nav = _applyNavigation(exec.navigation);
    final navWarnings = nav.warnings;
    final doc = _activeDoc;
    final boardBefore = doc.contentBounds;
    doc.beginBatch(); // 移动与落笔并入同一个撤销单元（工具坞撤销一次撤掉整轮）
    try {
      final moved = BoardTransform.applyMoves(doc, exec.transform);
      final decorations = BoardTransform.decorationsFor(doc, exec.transform,
          boardBounds: boardBefore);
      final specs = [...exec.strokes, ...decorations];
      if (specs.isEmpty && !moved && exec.navigation.isEmpty) {
        return StepCommit.none;
      }
      // 记下这一轮（用户话 + 目标 + 做了什么），供下一轮请求当上下文。
      _intentHistory.add(IntentTurn(
        userText: outcome.userText,
        goal: outcome.goal,
        understanding: outcome.understanding,
        summary: outcome.summary,
        warnings: [...outcome.warnings, ...navWarnings],
        fromLocal: outcome.fromLocal,
      ));
      final added =
          specs.isEmpty ? const <Stroke>[] : await _writeIntentStrokes(specs);
      // 终态提示由 AiIntentController.onTerminal 统一发出，这里只做落笔收尾。
      HapticFeedback.selectionClick();
      return StepCommit(
        strokes: added.length,
        changed: added.isNotEmpty || moved || nav.changed,
        viewChanged: nav.viewChanged,
      );
    } finally {
      doc.endBatch();
      _aiIntent.writing = false;
      if (mounted) setState(() {});
    }
  }

  /// 执行视图/板组动作（按声明顺序）：切板、加板、聚焦、适配画面。
  /// 板组模式没有相机能力：focus_region / fit_board 忽略并告警。
  /// 返回 warnings + 实际生效的 changed/viewChanged（被忽略的不算进展）。
  ({List<String> warnings, bool changed, bool viewChanged}) _applyNavigation(
      List<IntentAction> nav) {
    final warnings = <String>[];
    var changed = false;
    var viewChanged = false;
    for (final a in nav) {
      switch (a.kind) {
        case IntentKind.switchBoard:
          final idx = a.board ?? 0;
          if (idx < 0 || idx >= _engines.length) {
            warnings.add('没有第 ${idx + 1} 块板，已忽略切换');
          } else {
            final before = _page;
            _setBoardNow(idx);
            if (_page != before) {
              changed = true;
              viewChanged = true;
            }
          }
        case IntentKind.addBoard:
          _addBoard();
          _setBoardNow(_engines.length - 1);
          changed = true;
          viewChanged = true;
        case IntentKind.focusRegion:
          if (_mode != StudioMode.infinite) {
            warnings.add('板组模式没有缩放视图，已忽略聚焦');
          } else if (a.rect != null) {
            _focusInfinite(a.rect!);
            changed = true;
            viewChanged = true;
          }
        case IntentKind.fitBoard:
          if (_mode != StudioMode.infinite) {
            warnings.add('板组模式没有缩放视图，已忽略适配画面');
          } else {
            final b = _infinite.doc.contentBounds;
            if (b != null && !b.isEmpty) {
              _focusInfinite(b);
              changed = true;
              viewChanged = true;
            } else {
              warnings.add('当前画布没有内容，无需适配画面');
            }
          }
        default:
          break;
      }
    }
    return (warnings: warnings, changed: changed, viewChanged: viewChanged);
  }

  /// AI 切板：立即跳页（不等 240ms 动画），后续落笔马上落在新板上。
  void _setBoardNow(int index) {
    final t = index.clamp(0, _engines.length - 1).toInt();
    if (_pages.hasClients) _pages.jumpToPage(t);
    if (_page != t) {
      _page = t;
      _session?.onPageChanged(t);
      if (mounted) setState(() {});
    }
  }

  /// 无限画布：把世界矩形聚焦到视野（留 40pt 边距）。
  void _focusInfinite(ui.Rect r) {
    final vp = _infinite.viewport;
    if (vp == ui.Size.zero || r.isEmpty) return;
    _infinite.camera.fit(r, vp, padding: 40);
  }

  /// 当前板第一条 OCR/标注文本（给项目摘要当预览）。
  String? _ocrPreview(BoardSnapshot s) {
    for (final a in s.annotations.values) {
      final t = a.text ?? a.latex;
      if (t != null && t.trim().isNotEmpty) return t.trim();
    }
    return null;
  }

  /// 逐笔写入（可取消、不抢笔、带进度），返回实际提交的笔画。
  ///
  /// 节奏与人类写字绘画一致（稍快）：笔头沿路径分段推进、按笔画长度计时、
  /// 抬笔停顿；一个批次最多拖 [_batchBudget]，超出就整体加速。
  /// 三条 AI 路径（画图 / 图解、当前板、长按完善）共用这一套。
  ///
  /// [doc] / [cancelled] 给流式画图 / 图解用：钉住开始时的那块板，并用自己的取消位。
  Future<List<Stroke>> _writeIntentStrokes(
    List<AiStrokeSpec> specs, {
    BoardDocument? doc,
    bool Function()? cancelled,
  }) async {
    final target = doc ?? _activeDoc;
    final stop = cancelled ?? () => _aiIntent.cancelRequested;
    final out = <Stroke>[];
    if (specs.isEmpty) return out;
    final speed = _aiPenSpeed(specs);
    final strokeScale = loadStrokeScale();
    final machineBrush = loadMachineBrush(); // 设置页：AI 落笔用的笔刷
    // 同 _applyTraceResult：收尾固定回同一个引擎，不随翻板/切模式漂移。
    final importEngine = _mode == StudioMode.paged && _engines.isNotEmpty
        ? _engines[_page.clamp(0, _engines.length - 1)]
        : null;
    importEngine?.beginImport();
    try {
      for (final spec in specs) {
        if (stop()) break; // 用户喊停：立刻收笔
        // 用户正执笔 → 让笔，最多等 ~8 秒。
        var waited = 0;
        while (target.hasActive && waited < 200) {
          await Future<void>.delayed(const Duration(milliseconds: 40));
          waited++;
        }
        final style = StrokeStyle(
            color: spec.color,
            size: spec.size * strokeScale,
            streamline: 0.25,
            brush: machineBrush);
        final pres = spec.pressures;
        final points =
            spec.points.length == 2 ? _densify(spec.points) : spec.points;
        double pressureAt(int j) => pres == null
            ? 0.5
            : (j < pres.length ? pres[j] : (pres.first + pres.last) / 2);
        target.beginStroke(points.first, pressureAt(0), style,
            simulatedPressure: false, author: StrokeAuthor.ai);
        final last = points.length - 1;
        final total = _aiStrokeDuration(spec, speed);
        if (last >= 2) {
          // 分段推进：约每 24ms 一段，最多 40 段；中途喊停就把这一笔收在当前位置。
          final slices =
              math.min(40, math.max(1, (total.inMilliseconds / 24).ceil()));
          final slice =
              Duration(milliseconds: math.max(1, total.inMilliseconds ~/ slices));
          var next = 1;
          for (var s = 1; s <= slices && next <= last; s++) {
            final end = (last * s / slices).round();
            for (var j = next; j <= end; j++) {
              target.extendStroke(points[j], pressureAt(j));
            }
            next = end + 1;
            if (s < slices && next <= last) {
              await Future<void>.delayed(slice);
              if (stop()) break;
            }
          }
        } else {
          for (var j = 1; j <= last; j++) {
            target.extendStroke(points[j], pressureAt(j));
          }
        }
        final committed = target.endStroke();
        if (committed != null) out.add(committed);
        await Future<void>.delayed(_penLift);
      }
    } finally {
      importEngine?.endImport();
    }
    return out;
  }

  // ================= AI 助理（工具坞的 AI 钮） =================

  /// 单击 AI 钮：直接弹输入框（自定义指令）。
  void _onFabTap() => _openIntentSheet();

  /// 画布上有没有进行中的笔画 / 板擦手势（长按守卫用）。
  bool get _canvasBusy {
    final doc = _activeDoc;
    return doc.hasActive || doc.erasing;
  }

  /// 长按 AI 钮：智能完善当前板的快捷方式（直接执行，不弹窗）。
  ///
  /// 守卫只有三条：非专注模式（专注模式里工具坞整体隐藏，AI 钮不存在；
  /// 手势助手改由专注把手触发，见 [_onFocusPressStart]）、AI 不忙、
  /// 画布没有进行中的笔画（另一指正在写时，截图本来也不含那一笔）。
  void _onAiLongPress() {
    if (_focusMode) return;
    if (_aiIntent.busy || _lesson.busy) return;
    if (_canvasBusy) return;
    HapticFeedback.mediumImpact();
    unawaited(_runEnhanceEntry());
  }

  // ================= 手势助手（专注模式：按住专注把手 + 画布触点） =================

  /// 专注把手按下：武装手势助手。
  /// 无限画布 = 单指平移 / 第二指捏合缩放；板组 = 单指左右拖切换板组。
  ///
  /// 画布上还有别的触点时（正在书写 / 导航 / 手掌压着）这次按压不算数：
  /// 不武装助手、抬起时也不退出——多半是手掌或另一根手指的误触。
  void _onFocusPressStart() {
    _focusPressIgnored = _canvasPointers.isNotEmpty;
    if (_focusPressIgnored) return;
    _assistConsumed = false;
    _assistPan.value = true;
  }

  /// 把手抬起：解除助手，并清掉板组拖动的残留基线。
  void _onFocusPressEnd() {
    if (_focusPressIgnored) return;
    _assistPan.value = false;
    _arbiter.endAssist();
  }

  /// 点把手退出专注；这次按压已经被画布拖动消费过（手势助手）就不算点击。
  void _onFocusHandleTap() {
    if (_focusPressIgnored) {
      _focusPressIgnored = false;
      return;
    }
    if (_assistConsumed) {
      _assistConsumed = false;
      return;
    }
    _exitFocus();
  }

  // ================= build =================

  @override
  Widget build(BuildContext context) {
    _watchActiveDoc();
    // 画布顶栏独立配色：默认「适配黑板」（深色条 + 浅色字/图标），
    // 也可以跟随 app 的浅色 / 深色外观。
    final appBrightness = AppPaletteScope.of(context).brightness;
    final barBrightness =
        canvasTopBarMode.value == CanvasTopBarMode.appearance
            ? appBrightness
            : Brightness.dark;
    final barPalette = AppPalette.of(barBrightness, accentChoice.value);
    final tone = boardTone.value;
    final barBg = barBrightness == Brightness.dark
        ? tone.base
        : barPalette.page;
    final statusStyle = barBrightness == Brightness.dark
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark;
    final surface = _mode == StudioMode.paged
        ? Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _arbiter.down,
            onPointerMove: _arbiter.move,
            onPointerUp: _arbiter.up,
            onPointerCancel: _arbiter.up,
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
            assistPan: _assistPan,
            onAssistConsumed: () => _assistConsumed = true,
          );

    // 状态条要落在导航栏下方：导航栏下沿只有子树的 MediaQuery 知道
    // （半透明导航栏把自身高度写进顶部内边距）。
    // 画布页始终是黑板：子树用黑板主题，不随 app 的深浅 / 强调色变。
    // KeyedSubtree：专注模式换外层容器时画布整棵搬过去，状态不丢。
    final canvas = KeyedSubtree(
      key: _canvasKey,
      child: CupertinoTheme(
        data: chalkTheme(Brightness.dark),
        child: Builder(builder: (ctx) {
          final top = MediaQuery.paddingOf(ctx).top;
          _chromeTop = top;
          final statusTop = _focusMode ? top + 8 : top + 6;
          return Stack(
            children: [
              // 原生玻璃导航栏是透明的：在顶栏下方垫一块与顶栏同色的底板，
              // 让标题与图标在画板上始终有稳定、可读的底。
              // 始终保留这个 Stack 子节点：专注模式切换时若整段移除，
              // 后面的画布子树下标会前移，PageView 会被重建而跳回第一块。
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: top > 0 ? top + 18 : 0,
                child: IgnorePointer(
                  child: !_focusMode && top > 0
                      ? DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                barBg,
                                barBg,
                                barBg.withValues(alpha: 0),
                              ],
                              stops: [
                                0,
                                math.min(0.85, top / (top + 18)),
                                1,
                              ],
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
              // 只记数、不拦截：专注把手要知道画布此刻有没有别的触点
              // （书写 / 导航 / 手掌），见 [_onFocusPressStart]。
              Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (e) {
                  _canvasPointers.add(e.pointer);
                  // 第一次在画布上落笔即收起上手提示并记住（不打断书写）。
                  if (_showOnboarding) _dismissOnboarding();
                },
                onPointerUp: (e) => _canvasPointers.remove(e.pointer),
                onPointerCancel: (e) => _canvasPointers.remove(e.pointer),
                child: surface,
              ),
              // 粉笔盒打开时，点画布任意处收起。
              // 放在导航栏与工具坞之下，所以它们仍然可点。
              if (!_focusMode && _trayOpen)
                Positioned.fill(
                  child: GestureDetector(
                    key: const Key('floating-scrim'),
                    behavior: HitTestBehavior.opaque,
                    onTap: _dismissFloating,
                  ),
                ),
              if (!_focusMode) _studioDock(),
              if (!_focusMode) _chalkTrayPopup(),
              if (_focusMode) _focusHandle(),
              Positioned(top: statusTop, left: 0, right: 0, child: _hintChip()),
              if (_benchRunning || _bench != null)
                Positioned(
                    top: statusTop, left: 14, right: 90, child: _benchPanel()),
            ],
          );
        }),
      ),
    );

    // 专注模式没有导航栏：只留画布、恢复把手与状态提示。
    if (_focusMode) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Container(color: tone.base, child: canvas),
      );
    }

    // 相机缩放百分比在副标题里：只重建 chrome，画布子树沿用同一份 widget。
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: statusStyle,
      child: ListenableBuilder(
        listenable: _infinite,
        builder: (_, __) => ChromePage(
          title: _projectTitle,
          subtitle: _mode == StudioMode.paged
              ? '第 ${_page + 1} 块 · 共 ${_engines.length} 块'
              : '无限画布 · ${_infinite.zoomPercent}%',
          backLabel: null,
          onTitleTap: _openBoardSheet,
          titleKey: const Key('top-title'),
          backgroundColor: tone.base,
          barPalette: barPalette,
          barBackgroundColor: barBg,
          resizeToAvoidBottomInset: false,
          // 左侧放「我的黑板」入口（项目列表）；右侧并排放设置、分享与「更多」。
          leading: ChromeBarAction(
            key: const Key('top-cabinet'),
            icon: CupertinoIcons.square_grid_2x2,
            label: '打开我的黑板',
            onPressed: _openProjects,
          ),
          actions: [
            ChromeBarAction(
              key: const Key('top-settings'),
              icon: CupertinoIcons.gear,
              label: '设置',
              onPressed: _openSettings,
            ),
            ChromeBarAction(
              key: const Key('top-share'),
              icon: CupertinoIcons.share,
              label: _mode == StudioMode.paged ? '分享当前板' : '分享画布内容',
              onPressed: () {
                _dismissFloating();
                unawaited(_shareAction());
              },
            ),
            ChromeBarAction(
              key: const Key('top-more'),
              icon: CupertinoIcons.ellipsis,
              label: '更多黑板操作',
              menu: _moreMenuItems(),
              menuTitle: '更多',
            ),
          ],
          child: canvas,
        ),
      ),
    );
  }

  /// 紧凑工具坞：56pt，只留当前粉笔 / 板擦 / 撤销 / AI。
  /// 板号、缩放、模式全部收进顶栏标题 sheet，七支粉笔按需展开。
  Widget _studioDock() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: _safeBottom + 8,
      // 横屏不再拉成整条：工具坞按内容宽度收缩并居中，最多 520pt。
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ChromeGlass(
              borderRadius: 28,
              color: boardTone.value.panel,
              surfaceTone: Brightness.dark,
              child: ListenableBuilder(
                // 撤销 / 重做的可用态跟着文档走：手绘一落笔就要亮起来，
                // 不必等下一次整页重建（AI 流程才会顺手刷新）。
                listenable: _undoRedo,
                builder: (context, _) => CompactDock(
                  tool: _tool,
                  presets: _presets,
                  activeChalk: _chalk,
                  trayOpen: _trayOpen,
                  aiBusy: _aiIntent.busy || _lesson.busy,
                  canUndo: _canUndo.value,
                  canRedo: _canRedo.value,
                  onOpenTray: _toggleTray,
                  onToggleEraser: _toggleEraser,
                  onUndo: _undo,
                  onRedo: _redo,
                  onAi: _onFabTap,
                  onAiLongPress: _onAiLongPress,
                  onFocus: _enterFocus,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 按需粉笔盒：紧贴工具坞上方浮出，选完自动收起。
  Widget _chalkTrayPopup() {
    return Positioned(
      // 边距收窄到 8：390pt 下 7 支 + 「＋」能完整放下（可用 358px ≥ 8×44）。
      left: 8,
      right: 8,
      bottom: _safeBottom + 8 + CompactDock.height + 8,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.18),
              end: Offset.zero,
            ).animate(anim),
            child: child,
          ),
        ),
        child: _trayOpen
            ? ChromeGlass(
                borderRadius: 48,
                color: boardTone.value.panel,
                surfaceTone: Brightness.dark,
                child: ChalkTray(
                  key: const ValueKey('chalk-tray'),
                  tool: _tool,
                  presets: _presets,
                  activeChalk: _chalk.clamp(0, _presets.length - 1),
                  onPickChalk: _pickChalk,
                  onEditChalk: (i) => _openChalkEditor(index: i),
                  onAddChalk: _presets.length < kChalkPresetMax
                      ? () => _openChalkEditor()
                      : null,
                ),
              )
            : const SizedBox.shrink(key: ValueKey('chalk-tray-closed')),
      ),
    );
  }

  /// 专注模式的唯一常驻件：一个 30pt 的小把手，点它恢复顶栏与工具坞。
  /// 放在左下角：底部正中是落笔区，把手不能挡在那里起笔。
  /// 不自动隐藏、不用计时器——退出必须由用户显式触发。
  /// 按住它，再用另一根手指拖画布 = 手势助手（无限画布平移/缩放，板组翻板），
  /// 这次按压不算点击。画布上还有别的触点时，按压整个不算数（见 [_onFocusPressStart]）。
  Widget _focusHandle() {
    final tone = boardTone.value;
    final panel = tone.panel;
    final top = Color.lerp(panel, const Color(0xFFFFFFFF), 0.06)!;
    final shade = Color.lerp(panel, const Color(0xFF000000), 0.16)!;
    return Positioned(
      left: 12,
      bottom: _safeBottom + 10,
      child: Listener(
        // 按住把手 = 武装手势助手；画布上的触点直接进导航。
        onPointerDown: (_) => _onFocusPressStart(),
        onPointerUp: (_) => _onFocusPressEnd(),
        onPointerCancel: (_) => _onFocusPressEnd(),
        child: Semantics(
          button: true,
          label: '退出专注模式，显示顶栏和工具坞；按住它，再用另一根手指拖动画布可平移或翻板',
          child: GestureDetector(
            key: const Key('focus-exit'),
            behavior: HitTestBehavior.opaque,
            onTap: _onFocusHandleTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              child: Center(
                child: Container(
                  key: const Key('focus-exit-pill'),
                  constraints: const BoxConstraints(minHeight: 30),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(15),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [top, panel, shade],
                      stops: const [0.0, 0.46, 1.0],
                    ),
                    border: Border.all(color: tone.panelEdge, width: 0.8),
                    boxShadow: const [
                      BoxShadow(
                          color: Color(0x52000000),
                          blurRadius: 14,
                          offset: Offset(0, 4)),
                      BoxShadow(
                          color: Color(0x29000000),
                          blurRadius: 3,
                          offset: Offset(0, 1)),
                    ],
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(CupertinoIcons.chevron_up,
                          size: 12, color: Color(0xCCF6F1E4)),
                      SizedBox(width: 5),
                      Text('退出专注',
                          style: TextStyle(
                              color: Color(0xE6F6F1E4),
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              letterSpacing: 0.3)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _hintChip() {
    // AI 提示优先：A 工作态 / B 结果态 / C 异常态，同一时刻只显示一个。
    final notice = _aiNotice;
    if (notice != null) return Center(child: _aiNoticeCard(notice));
    if (_lesson.busy) return Center(child: _lessonCard());
    final phase = _aiWorkPhase;
    if (phase != null && _aiWorkVisibleAt != null) {
      return Center(child: _aiWorkingCard(phase));
    }
    // 描摹/导出等非 AI 状态：保留原有顶部状态条。
    final ts = _traceStatus;
    if (ts == null) {
      if (!_focusMode && _showOnboarding && _activeDoc.isEmpty) {
        return Center(child: _onboardingCard());
      }
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: Center(
        child: _chipBody(ts),
      ),
    );
  }

  void _dismissOnboarding() {
    if (!_showOnboarding) return;
    kv.write(kOnboardingHintSeenKey, '1');
    if (!mounted) return;
    setState(() => _showOnboarding = false);
  }

  /// 空板首次进入横幅：三件事一句说清；只占顶部，不挡底部落笔区；
  /// 点「知道了」或第一次在画布上落笔即收起，本机记住不再出现。
  Widget _onboardingCard() {
    final maxWidth = math.min(MediaQuery.sizeOf(context).width - 32, 380.0);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Container(
        key: const Key('onboarding-hint'),
        padding: const EdgeInsets.fromLTRB(14, 12, 4, 10),
        decoration: BoxDecoration(
          color: const Color(0xE6161F1A),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0x33F6F1E4)),
          boxShadow: const [
            BoxShadow(color: Color(0x40000000), blurRadius: 14),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '直接写画，也可以让 AI 来',
              style: TextStyle(
                  color: ChalkColors.cream,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  height: 1.35),
            ),
            const SizedBox(height: 2),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                const Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      '点 AI 说出想画的内容；「更多」里可导入照片描摹。',
                      style: TextStyle(
                          color: ChalkColors.secondary,
                          fontSize: 12.5,
                          height: 1.45),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Semantics(
                  button: true,
                  label: '知道了，关闭上手提示',
                  child: Pressable(
                    key: const Key('onboarding-dismiss'),
                    onTap: _dismissOnboarding,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                          minWidth: 44, minHeight: 44),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text('知道了',
                              style: TextStyle(
                                  color: ChalkColors.cyan,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600)),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _aiWorkingCard(AiWorkPhase phase) {
    final action = _aiIntent.busy ? workingActionLabel(phase) : null;
    final maxWidth = math.min(MediaQuery.sizeOf(context).width - 32, 360.0);
    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: 180, maxWidth: maxWidth),
      child: Container(
        key: const Key('ai-working-notice'),
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.only(left: 14, right: 4),
        decoration: BoxDecoration(
          color: const Color(0xCC000000),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: const Color(0x1FFFFFFF)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Color(0xFF9FD8E8),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                workingTitle(phase),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500),
              ),
            ),
            if (action != null)
              Semantics(
                button: true,
                label: action,
                child: Pressable(
                  key: const Key('intent-cancel'),
                  onTap: _cancelIntent,
                  child: ConstrainedBox(
                    constraints:
                        const BoxConstraints(minWidth: 44, minHeight: 44),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          action,
                          style: const TextStyle(
                              color: Color(0xFF9FD8E8),
                              fontSize: 13,
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else
              const SizedBox(width: 10),
          ],
        ),
      ),
    );
  }

  Widget _aiNoticeCard(AiNotice notice) {
    if (notice.isResult) return _aiResultCard(notice);
    return _aiErrorCard(notice);
  }

  Widget _aiResultCard(AiNotice notice) {
    final maxWidth = math.min(MediaQuery.sizeOf(context).width - 32, 360.0);
    final isFallback = notice.terminal == AiTerminalKind.fallback;
    final hasDetails = notice.actions.contains(AiNoticeAction.details);
    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: 180, maxWidth: maxWidth),
      child: Container(
        key: const Key('ai-result-notice'),
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.only(left: 12, right: 4),
        decoration: BoxDecoration(
          color: const Color(0xC7000000),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0x1FFFFFFF)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isFallback
                  ? CupertinoIcons.info_circle
                  : CupertinoIcons.check_mark_circled_solid,
              size: 18,
              color: isFallback
                  ? const Color(0xFFFFD60A)
                  : const Color(0xFF30D158),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                notice.title,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600),
              ),
            ),
            if (hasDetails)
              Semantics(
                button: true,
                label: '查看详情',
                child: Pressable(
                  key: const Key('ai-notice-details'),
                  onTap: () =>
                      _onAiNoticeAction(notice, AiNoticeAction.details),
                  child: ConstrainedBox(
                    constraints:
                        const BoxConstraints(minWidth: 44, minHeight: 44),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          actionLabel(AiNoticeAction.details),
                          style: const TextStyle(
                              color: Color(0xFF9FD8E8),
                              fontSize: 13,
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else
              const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }

  Widget _aiErrorCard(AiNotice notice) {
    final maxWidth = math.min(MediaQuery.sizeOf(context).width - 32, 380.0);
    final warning = notice.terminal == AiTerminalKind.unclear ||
        notice.terminal == AiTerminalKind.empty ||
        notice.terminal == AiTerminalKind.partial;
    final tone = warning ? const Color(0xFFFFD60A) : const Color(0xFFFF453A);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Container(
        key: const Key('ai-error-notice'),
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
        decoration: BoxDecoration(
          color: const Color(0xDB000000),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: tone.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Icon(
                    warning
                        ? CupertinoIcons.exclamationmark_triangle
                        : CupertinoIcons.exclamationmark_circle,
                    size: 18,
                    color: tone,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      notice.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          height: 1.3),
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  label: '关闭提示',
                  child: Pressable(
                    key: const Key('ai-notice-close'),
                    onTap: _dismissAiNotice,
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: Icon(CupertinoIcons.xmark,
                            size: 15, color: Color(0x99FFFFFF)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (notice.body != null && notice.body!.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 26, right: 10, top: 2),
                child: Text(
                  notice.body!,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Color(0xB8FFFFFF), fontSize: 13, height: 1.35),
                ),
              ),
            if (notice.actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 18, top: 2),
                child: Wrap(
                  spacing: 4,
                  runSpacing: 0,
                  children: [
                    for (final action in notice.actions)
                      Semantics(
                        button: true,
                        label: actionLabel(action),
                        child: Pressable(
                          key: ValueKey('ai-notice-action-${action.name}'),
                          onTap: () => _onAiNoticeAction(notice, action),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                                minWidth: 44, minHeight: 44),
                            child: Center(
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                                child: Text(
                                  actionLabel(action),
                                  style: TextStyle(
                                      color: action == AiNoticeAction.details
                                          ? const Color(0xFF9FD8E8)
                                          : Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _chipBody(String ts, {String? action}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF9FD8E8), width: 1.5),
        boxShadow: const [
          BoxShadow(color: Color(0x66000000), blurRadius: 14),
        ],
      ),
      child: action == null
          ? Text(ts,
              style: const TextStyle(color: Colors.white, fontSize: 14.5))
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                    child: Text(ts,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 14.5))),
                const SizedBox(width: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0x1F9FD8E8),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(action,
                      style: const TextStyle(
                          color: Color(0xFF9FD8E8),
                          fontSize: 13,
                          fontWeight: FontWeight.w600)),
                ),
              ],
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
                      style: TextStyle(color: Colors.white54, fontSize: 12)),
                ],
              ),
      ),
    );
  }
}
