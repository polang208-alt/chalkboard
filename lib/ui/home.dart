import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../ai/ai_collaborator.dart';
import '../ai/ai_config.dart';
import '../ai/http_ai_transport.dart';
import '../ai/mark_gesture.dart';
import '../document/board_document.dart';
import '../engine/board_engine.dart';
import '../engine/stroke.dart';
import '../infinite/infinite_engine.dart';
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
  String _hintText = '双指轻点呼出工具（web：右键）';

  // ---- 模式3：标记模式（v0.3） ----
  /// true = 待用户画指令标记（圈 / ? / → / ×）；下一笔提交时交给分类器。
  bool _aiArmed = false;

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
    _pages.addListener(() {
      if (!_pages.hasClients) return;
      final p = _pages.page;
      if (p != null) {
        final r = p.round();
        if (r != _page && mounted) setState(() => _page = r);
      }
    });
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
        // v0.3 自动化验收：arm 后自动注入一个圈标记，走完整 识别→AI 流程。
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (!mounted) return;
        setState(() => _aiArmed = true);
        await Future<void>.delayed(const Duration(milliseconds: 600));
        if (mounted) _injectCircleMark();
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
    _overlay.dispose();
    _pages.dispose();
    for (final e in _engines) {
      e.dispose();
    }
    _infinite.dispose();
    _ai.dispose();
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
    setState(() => _mode = m);
    if (m == StudioMode.infinite) _ensureInfiniteSeeded();
  }

  void _openProjects() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ProjectsPage(
        boardCount: _engines.length,
        pagedStrokes: _engines.fold<int>(0, (a, e) => a + e.doc.strokes.length),
        infiniteStrokes: _infinite.doc.strokes.length,
      ),
    ));
  }

  void _openSettings() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage()));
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
      final committed = _engines[_page].endStroke();
      _strokePtr = null;
      if (committed != null) _afterHumanStroke(committed);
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
    if (_mode == StudioMode.paged) {
      _engines[_page].removeLastStroke();
    } else {
      _infinite.undo();
    }
  }

  void _clear() {
    if (_mode == StudioMode.paged) {
      _engines[_page].clearBoard();
    } else {
      _infinite.clear();
    }
  }

  void _addBoard() =>
      setState(() => _engines.add(BoardEngine(id: _engines.length)));

  void _jumpBoard(int i) {
    if (!_pages.hasClients) return;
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

  Future<void> _assist({MarkGesture? mark}) {
    // 已配置真实 AI（设置 → AI 配置）则走真模型，否则离线演示。
    final cfg = AiConfig.load();
    final transport =
        cfg != null && cfg.isUsable ? HttpAiTransport(cfg) : null;
    return _ai.assist(
      _activeDoc,
      mark: mark,
      prompt: mark == null ? '帮我看看这块板子' : '标记指令：${mark.kind.name}',
      transport: transport,
    );
  }

  /// 无限模式笔画提交回调（InfiniteView 不携带 stroke，取文档末笔）。
  void _afterInfiniteStroke() {
    final doc = _infinite.doc;
    if (doc.strokes.isEmpty) return;
    _afterHumanStroke(doc.strokes.last);
  }

  // ================= 模式3：标记模式（v0.3） =================

  /// AI 按钮：点击 = 进入/退出标记待命态。
  void _toggleAiArm() {
    if (_ai.busy) return;
    if (_aiArmed) {
      setState(() => _aiArmed = false);
      _flashHint('已取消标记', hold: const Duration(seconds: 2));
    } else {
      setState(() => _aiArmed = true);
      final real = AiConfig.load()?.isUsable ?? false;
      _flashHint(
        real
            ? '画一个标记：圈住内容 / ? / → / ×（双指轻点取消）'
            : '画一个标记：圈 / ? / → / ×（未配置真实 AI，本轮离线演示——设置 → AI 配置）',
        hold: const Duration(seconds: 8),
      );
    }
  }

  /// 双指轻点：armed 态优先取消标记模式；否则呼出/隐藏工具。
  void _onTwoFingerTapAction() {
    if (_aiArmed) {
      setState(() => _aiArmed = false);
      _flashHint('已取消标记', hold: const Duration(seconds: 2));
    } else {
      _overlay.toggle();
    }
  }

  /// 人类笔画提交后（两模式共用）：armed 态下尝试解释为指令标记。
  void _afterHumanStroke(Stroke committed) {
    if (!_aiArmed) return;
    if (committed.author != StrokeAuthor.human) return;
    final mark = classifyMark(committed);
    if (mark == null) {
      _flashHint('未识别的标记 — 试试：圈 / ? / → / ×（双指轻点取消）',
          hold: const Duration(seconds: 3));
      return;
    }
    setState(() => _aiArmed = false);
    _flashHint('已识别：${_markName(mark.kind)} → AI 思考中…',
        hold: const Duration(seconds: 3));
    _assist(mark: mark);
  }

  String _markName(MarkKind k) => switch (k) {
        MarkKind.circle => '圈（问这个）',
        MarkKind.question => '？（校验）',
        MarkKind.arrow => '→（继续）',
        MarkKind.cross => '×（换方案）',
      };

  /// 自动化验收（?ai=1）：模拟人类在内容中部画一个圈，走完整识别→AI 流程。
  void _injectCircleMark() {
    final doc = _activeDoc;
    final b = doc.contentBounds ??
        Rect.fromCenter(center: const Offset(200, 400), width: 260, height: 260);
    final c = b.center;
    final r = math.max(b.width, b.height) * 0.62;
    const style = StrokeStyle(color: Color(0xFFF6F1E4), size: 6);
    doc.beginStroke(c + Offset(r, 0), .5, style, simulatedPressure: true);
    for (var i = 1; i <= 26; i++) {
      final a = i / 26 * 2 * math.pi;
      doc.extendStroke(c + Offset(r * math.cos(a), r * math.sin(a)), .5);
    }
    final committed = doc.endStroke();
    if (committed != null) _afterHumanStroke(committed);
  }

  void _flashHint(String text, {Duration hold = const Duration(seconds: 4)}) {
    if (!mounted) return;
    setState(() {
      _hintText = text;
      _hintVisible = true;
    });
    _hintTimer?.cancel();
    _hintTimer = Timer(hold, () {
      if (mounted) setState(() => _hintVisible = false);
    });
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
            onHumanStrokeEnded: _afterInfiniteStroke,
          );

    return Scaffold(
      backgroundColor: const Color(0xFF1B2620),
      body: Listener(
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
                            onClear: _clear,
                            onBench: _runBench,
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
                                aiPhase: _ai.phase,
                                aiArmed: _aiArmed,
                                onPickChalk: (i) => setState(() {
                                  _chalk = i;
                                  _tool = Tool.chalk;
                                }),
                                onToggleEraser: () => setState(
                                  () => _tool =
                                      _tool == Tool.eraser ? Tool.chalk : Tool.eraser,
                                ),
                                onAssist: _toggleAiArm,
                                onAddBoard: _addBoard,
                                onJumpBoard: _jumpBoard,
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
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 8),
                                decoration: BoxDecoration(
                                  color: Colors.black87,
                                  borderRadius: BorderRadius.circular(12),
                                  border:
                                      Border.all(color: const Color(0x559FD8E8)),
                                ),
                                child: Text(
                                  ph == AiPhase.thinking
                                      ? 'AI 思考中…'
                                      : ph == AiPhase.writing
                                          ? 'AI 书写中…'
                                          : (n ?? 'AI 完成'),
                                  style: const TextStyle(
                                      color: Color(0xFF9FD8E8), fontSize: 12),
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
