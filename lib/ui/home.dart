import 'dart:async';
import 'dart:convert' show base64Encode, jsonEncode;
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show kIsWeb;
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
import '../trace/fonts_ready.dart';
import '../trace/image_source.dart';
import '../trace/ocr_boxes.dart';
import '../trace/remote_skeleton.dart';
import '../ai/stroke_library.dart' show AiStrokeSpec;
import '../trace/skeleton.dart' as skel;
import '../trace/svg_to_strokes.dart';
import '../trace/vtracer_bridge.dart';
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

  /// 自动化验收：fetch 同源图片直接走描摹管线（绕过文件选择器）。
  Future<void> _traceTestImage(String url) async {
    if (_tracing) return;
    _tracing = true;
    _setTrace('准备字体…');
    await ensureFontsReady();
    debugPrint('[trace] 开始 $url');
    _setTrace('描摹中…');
    try {
      final resp = await http.get(Uri.parse(url));
      debugPrint('[trace] fetch ${resp.statusCode} ${resp.bodyBytes.length}B');
      if (resp.statusCode != 200) throw 'HTTP ${resp.statusCode}';
      final img = await _decodeScaled(resp.bodyBytes, 1024);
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
      // 自动验收通道：同步批量写入（headless 后台页 timer 节流会拖慢逐笔动画）
      for (final spec in result.strokes) {
        final style = StrokeStyle(color: spec.color, size: spec.size);
        doc.beginStroke(spec.points.first, 0.5, style,
            simulatedPressure: false, author: StrokeAuthor.ai);
        for (var j = 1; j < spec.points.length; j++) {
          doc.extendStroke(spec.points[j], 0.5);
        }
        doc.endStroke();
      }
      swWrite.stop();
      debugPrint('[trace] 写入烘焙 ${swWrite.elapsedMilliseconds}ms');
      _setTrace(
          '${result.modeLabel}：已描摹 ${result.strokes.length} 笔');
    } catch (e) {
      _setTrace('描摹失败: $e', holdSeconds: 30);
    } finally {
      _tracing = false;
    }
  }

  Future<void> _importImage() async {
    if (_tracing) return;
    if (!kIsWeb) {
      _setTrace('图片描摹目前仅 web 版可用', holdSeconds: 6);
      return;
    }
    // 点击即有反馈——文件选择器打不开的环境（内嵌 WebView 等）也能看到状态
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
    _setTrace('准备字体…', holdSeconds: 60);
    await ensureFontsReady();
    _setTrace('描摹中…');
    try {
      final img = await _decodeScaled(bytes, 1024);
      debugPrint('[trace] 解码 ${img.$2}x${img.$3}');
      final result = await _traceDispatch(img.$1, img.$2, img.$3,
          originalBytes: bytes);
      debugPrint('[trace] 笔画 ${result.strokes.length}/${result.pathCount} '
          'anchor=$_traceAnchor()');
      if (result.strokes.isNotEmpty) {
        final all = result.strokes.expand((s) => s.points);
        var mx = 1e9, my = 1e9, Mx = -1e9, My = -1e9;
        for (final p in all) {
          if (p.dx < mx) mx = p.dx;
          if (p.dy < my) my = p.dy;
          if (p.dx > Mx) Mx = p.dx;
          if (p.dy > My) My = p.dy;
        }
        debugPrint('[trace] 内容世界范围 x[$mx~$Mx] y[$my~$My] '
            '板尺寸=${_activeDoc == _engines[_page].doc ? _engines[_page].size : _infinite.viewport}');
      }
      if (result.strokes.isEmpty) {
        _setTrace('没能识别出轮廓，换张边缘清晰的图试试');
        return;
      }
      final doc = _activeDoc;
      var drawn = 0;
      for (final spec in result.strokes) {
        final style = StrokeStyle(color: spec.color, size: spec.size);
        doc.beginStroke(spec.points.first, 0.5, style,
            simulatedPressure: false, author: StrokeAuthor.ai);
        for (var j = 1; j < spec.points.length; j++) {
          doc.extendStroke(spec.points[j], 0.5);
          if (++drawn % 40 == 0) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
        }
        doc.endStroke();
        await Future<void>.delayed(const Duration(milliseconds: 8));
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

  /// 单行誊写：手写字体离屏渲染该行 → 骨架化 → 世界坐标笔画。
  ///
  /// [lineCenterWorld]：该行框中心的世界坐标；[worldW]/[worldH]：行框的
  /// 世界尺寸。渲染分辨率放大 2.5 倍保证骨架化质量。
  Future<List<AiStrokeSpec>> _transcribeLine(
    String text,
    ui.Offset lineCenterWorld,
    double worldW,
    double worldH,
    double renderScale,
  ) async {
    final rw = (worldW * renderScale * 2.5).round().clamp(240, 2600);
    final rh = (worldH * renderScale * 2.5).round().clamp(70, 700);
    Uint8List rgba = Uint8List(0);
    // 自校验重试：字体未就绪时渲染出 fallback 方块/空白（暗像素率过低），
    // 等待引擎完成 asset 字体下载后重试（最多 6 次 × 1.5 秒）
    for (var attempt = 0; attempt < 6; attempt++) {
      final rec = ui.PictureRecorder();
      final cv = ui.Canvas(rec);
      cv.drawPaint(ui.Paint()..color = const ui.Color(0xFFFFFFFF));
      final tp = TextPainter()
        ..text = TextSpan(
            text: text,
            style: TextStyle(
              color: const ui.Color(0xFF202020),
              fontSize: rh * 0.82,
              fontFamily: 'LongCang',
            ))
        ..textDirection = ui.TextDirection.ltr;
      tp.layout(maxWidth: rw - 20);
      tp.paint(cv, ui.Offset(12, (rh - tp.height) / 2));
      final pic = rec.endRecording();
      final img = await pic.toImage(rw, rh);
      final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      rgba = bd!.buffer.asUint8List();
      var dark = 0;
      for (var i = 0; i < rgba.length; i += 4) {
        if (rgba[i] < 120) dark++;
      }
      final ratio = dark / (rw * rh);
      debugPrint('[trace] 誊写渲染尝试#$attempt 暗像素率 ${(ratio * 100).toStringAsFixed(1)}%');
      if (attempt == 0 && text.contains('北海')) {
        final pngBd = await img.toByteData(format: ui.ImageByteFormat.png);
        // ignore: avoid_print
        print('[trace-img] ' + base64Encode(pngBd!.buffer.asUint8List()));
      }
      if (ratio > 0.04) break; // 字体就绪（手写体墨量 6~15%）
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    }

    // 骨架化：渲染 bbox → fit 回行框世界大小，中心 = 行中心世界坐标
    final out = skel.SkeletonTrace.trace(
      rgba,
      rw,
      rh,
      anchor: lineCenterWorld,
      maxW: worldW,
      maxH: worldH,
      forceOtsu: true,
      pruneSpur: 0,
      noMerge: true,
    );
    debugPrint('[trace] 骨架输出 ${out.length} 笔');
    if (text.contains('北海')) {
      final dump = out
          .map((s) => s.points.map((p) => [
                (p.dx * 100).round() / 100,
                (p.dy * 100).round() / 100
              ]).toList())
          .toList();
      // ignore: avoid_print
      print('[trace-skel] ' + jsonEncode(dump));
    }
    return out;
  }

  /// 誊写重写：逐行 OCR → 手写字体重写为粉笔笔画（工整可读）。
  /// 非文字区域（涂鸦/图形）保持骨架化临摹（优先远程管线，降级本地）。
  Future<SvgTraceResult> _transcribe(
      List<OcrLine> lines, Uint8List rgba, int w, int h,
      {List<AiStrokeSpec>? remoteStrokes}) async {
    const contentW = 720.0, contentH = 480.0;
    final anchor = _traceAnchor();
    // 誊写排版：行高按黑板可读字号（不按原图等比缩小——黑板上小字不可读）
    const lineH = 96.0;
    final all = <AiStrokeSpec>[];
    var lineCount = 0;
    for (final line in lines) {
      if (line.text.trim().isEmpty) continue;
      final aspect = line.rect.width / math.max(1, line.rect.height);
      final worldH = lineH;
      final worldW = (worldH * aspect).clamp(80.0, contentW - 40);
      // 行中心：按原图相对垂直位置分布，水平居中
      final relY = (line.rect.center.dy / h).clamp(0.0, 1.0);
      final center = ui.Offset(
        anchor.dx,
        anchor.dy + (relY - 0.5) * (contentH - lineH),
      );
      final strokes = await _transcribeLine(
          line.text.trim(), center, worldW, worldH, 0.9);
      all.addAll(strokes);
      lineCount++;
      var bx0 = 1e9, by0 = 1e9, bx1 = -1e9, by1 = -1e9;
      for (final s in strokes) {
        for (final p in s.points) {
          if (p.dx < bx0) bx0 = p.dx;
          if (p.dx > bx1) bx1 = p.dx;
          if (p.dy < by0) by0 = p.dy;
          if (p.dy > by1) by1 = p.dy;
        }
      }
      debugPrint('[trace] 誊写行 "${line.text}" → ${strokes.length} 笔 '
          'worldBBox x[$bx0~$bx1] y[$by0~$by1] (anchor=$_traceAnchor() '
          '板尺寸=${_engines[_page].size})');
    }
    // 非文字区域（涂鸦/图形）：骨架化临摹，文本框内笔画被誊写替换 → 剔除
    if (remoteStrokes != null) {
      // 远程管线：剔除落在文本框内的笔画（被誊写替换）
      const pad = 6.0;
      for (final s in remoteStrokes) {
        final mid = s.points[s.points.length ~/ 2];
        final inside =
            lines.any((l) => l.rect.inflate(pad).contains(mid));
        if (!inside) all.add(s);
      }
    } else {
      final doodle = skel.SkeletonTrace.trace(rgba, w, h,
          anchor: anchor,
          maxW: contentW,
          maxH: contentH,
          textBoxes: [for (final l in lines) l.rect.inflate(6)]);
      all.addAll(doodle);
    }
    // 诊断 dump：前 12 笔的世界坐标（判断笔画形态）
    for (var i = 0; i < math.min(12, all.length); i++) {
      final s = all[i];
      // ignore: avoid_print
      print('[trace-stroke#$i] pts=${s.points.length} size=${s.size} '
          'first=${s.points.first} mid=${s.points[s.points.length ~/ 2]}');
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
      final gScale = math.min(720 / w, 480 / h);
      final src = originalBytes ?? rgba;
      final ocrRes = await fetchOcrBoxes(src, w).timeout(
          const Duration(seconds: 4), onTimeout: () => null);
      final ocr = (ocrRes ?? const <OcrLine>[])
          .where((l) => l.text.trim().isNotEmpty)
          .toList();
      // 远程骨架（OpenCV 管线：自适应/彩墨/去横线/skeletonize），失败降级本地
      final remote = await fetchRemoteSkeleton(
        src,
        anchor: _traceAnchor(),
        maxW: 720,
        maxH: 480,
        gScale: gScale,
        origW: w,
        origH: h,
      );
      debugPrint('[trace] OCR ${ocr.length} 行 | 远程骨架 '
          '${remote == null ? "不可用" : "${remote.strokes.length} 笔"}');
      if (ocr.isNotEmpty) {
        return await _transcribe(ocr, rgba, w, h,
            remoteStrokes: remote?.strokes);
      }
      if (remote != null && remote.strokes.isNotEmpty) {
        return SvgTraceResult(remote.strokes, ui.Rect.zero,
            remote.strokes.length,
            modeLabel: '线稿模式');
      }
      final strokes = skel.SkeletonTrace.trace(rgba, w, h,
          anchor: _traceAnchor());
      return SvgTraceResult(strokes, ui.Rect.zero, strokes.length,
          modeLabel: '线稿模式');
    }
    final (srgba, sw, sh) = _downsample(rgba, w, h, 512);
    final svg = await traceSvg(srgba, sw, sh,
        '{"preset":"poster","mode":"spline","simplify":1.2,'
        '"filter_speckle":6,"max_colors":6,"optimize":2}')
        .timeout(const Duration(seconds: 30), onTimeout: () => throw '描摹超时');
    debugPrint('[trace] svg ${svg.length}B');
    return SvgToStrokes.convert(svg, anchor: _traceAnchor(),
        modeLabel: '图片模式');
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
                                onPickChalk: (i) => setState(() {
                                  _chalk = i;
                                  _tool = Tool.chalk;
                                }),
                                onToggleEraser: () => setState(
                                  () => _tool =
                                      _tool == Tool.eraser ? Tool.chalk : Tool.eraser,
                                ),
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
