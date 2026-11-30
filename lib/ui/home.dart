import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../ai/ai_collaborator.dart';
import '../document/board_document.dart';
import '../engine/board_engine.dart';
import '../engine/stroke.dart';
import '../infinite/infinite_engine.dart';
import 'bench.dart';
import 'board_page.dart';
import 'chalk_tray.dart';
import '../infinite/infinite_view.dart';

/// 壳层：只做路由（模式切换 / 工具状态 / AI 状态 / 基准面板）。
/// 模式1（板组翻页）与模式2（无限画布）各自的指针状态机在各自 surface 内，
/// 互不共享状态——解耦规则①：模式之间零感知。
class ChalkboardHome extends StatefulWidget {
  const ChalkboardHome({super.key});

  @override
  State<ChalkboardHome> createState() => _ChalkboardHomeState();
}

class _PtrTrack {
  final PointerDeviceKind kind;
  Offset pos;
  _PtrTrack(this.kind, this.pos);
}

class _ChalkboardHomeState extends State<ChalkboardHome> {
  // ---- 模式1：板组（状态与手势机与上版一致） ----
  final List<BoardEngine> _engines = [];
  final PageController _pages = PageController();

  // ---- 模式2：无限画布（懒初始化，壳层只持引用） ----
  late final InfiniteEngine _infinite = InfiniteEngine();

  // ---- 模式3：AI 协作者（transport 可换） ----
  final AiCollaborator _ai = AiCollaborator();

  StudioMode _mode = StudioMode.paged;
  Tool _tool = Tool.chalk;
  Color _chalkColor = const Color(0xFFF6F1E4);
  double _chalkSize = 7.0;
  int _page = 0;
  BenchResult? _bench;
  bool _benchRunning = false;
  bool _infiniteSeeded = false;

  // 模式1指针状态机：单指/笔=书写；双指横滑=切板
  final Map<int, _PtrTrack> _pointers = {};
  bool _flipping = false;
  double _flipBase = 0;
  double _flipCentroid0 = 0;
  int? _strokePtr;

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
      if (qp['ai'] == '1') {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        if (mounted) _assist();
      }
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    for (final e in _engines) {
      e.dispose();
    }
    _infinite.dispose();
    _ai.dispose();
    super.dispose();
  }

  StrokeStyle get _style => _tool == Tool.eraser
      ? const StrokeStyle.eraser()
      : StrokeStyle(color: _chalkColor, size: _chalkSize);

  /// 当前模式的文档（AI 快照 / assist 的目标）。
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

  // ================= 模式1手势机（与上版一致） =================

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
    _pointers[e.pointer] = _PtrTrack(e.kind, e.position);

    if (e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.mouse) {
      if (!_flipping && _strokePtr == null) _beginStroke(e);
      return;
    }
    if (e.kind != PointerDeviceKind.touch) return;
    if (_flipping || _stylusBusy) return;

    if (_touchCount == 1) {
      if (_strokePtr == null) _beginStroke(e);
    } else if (_touchCount >= 2) {
      final eng = _engines[_page];
      final tentative = _strokePtr != null && eng.activeLen < 16.0;
      if (tentative) {
        eng.cancelActive();
        _strokePtr = null;
        _startFlip();
      } else if (_strokePtr == null) {
        _startFlip();
      }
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
    }
  }

  void _onUp(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (e.pointer == _strokePtr) {
      _engines[_page].endStroke();
      _strokePtr = null;
    }
    if (_flipping && _touchCount < 2) _settleFlip();
  }

  void _startFlip() {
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

  // ================= 跨模式动作（按模式路由） =================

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

  Future<void> _assist() => _ai.assist(_activeDoc);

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
        : InfiniteView(engine: _infinite, style: _style);

    return Scaffold(
      backgroundColor: const Color(0xFF1B2620),
      body: Stack(
        children: [
          surface,
          // 工具栏：AI 状态与无限缩放百分比各自驱动重建
          ListenableBuilder(
            listenable: _ai,
            builder: (_, __) => ListenableBuilder(
              listenable: _infinite,
              builder: (_, ___) => ChalkTray(
                mode: _mode,
                onModeChanged: _switchMode,
                tool: _tool,
                color: _chalkColor,
                size: _chalkSize,
                boardCount: _engines.length,
                currentPage: _page,
                zoomPercent: _infinite.zoomPercent,
                onZoomFit: _infinite.zoomToFit,
                aiPhase: _ai.phase,
                onPickColor: (c) => setState(() {
                  _chalkColor = c;
                  _tool = Tool.chalk;
                }),
                onPickSize: (s) => setState(() {
                  _chalkSize = s;
                  _tool = Tool.chalk;
                }),
                onToggleEraser: () => setState(
                  () => _tool = _tool == Tool.eraser ? Tool.chalk : Tool.eraser,
                ),
                onUndo: _undo,
                onClear: _clear,
                onBench: _runBench,
                onAssist: _assist,
                onAddBoard: _addBoard,
                onJumpBoard: _jumpBoard,
              ),
            ),
          ),
          // AI 状态浮签（模式3）
          ListenableBuilder(
            listenable: _ai,
            builder: (_, __) {
              final ph = _ai.phase;
              final n = _ai.note;
              if (ph == AiPhase.idle && n == null) return const SizedBox.shrink();
              return Positioned(
                top: 14,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0x559FD8E8)),
                      ),
                      child: Text(
                        ph == AiPhase.thinking
                            ? 'AI 思考中…'
                            : ph == AiPhase.writing
                                ? 'AI 书写中…'
                                : (n ?? 'AI 完成'),
                        style: const TextStyle(color: Color(0xFF9FD8E8), fontSize: 12),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          if (_benchRunning || _bench != null)
            Positioned(top: 14, left: 14, right: 90, child: _benchPanel()),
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
                      style: TextStyle(color: Colors.white38, fontSize: 10)),
                ],
              ),
      ),
    );
  }
}
