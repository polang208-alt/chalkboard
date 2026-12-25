import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;

import 'package:cupertino_ui/cupertino_ui.dart';

import '../../ai/stroke_library.dart' show AiStrokeSpec;
import '../../trace/ocr_language.dart';
import '../../trace/sketch_edges.dart' show SketchStyle;
import '../../trace/svg_to_strokes.dart';
import '../../trace/trace_mode.dart';
import '../app_palette.dart';
import '../chrome/chrome.dart';

/// 照片描摹任务 sheet：先看原图，再选临摹/誊写，看到笔画预览后
/// 才决定「放到当前板」。生成过程不写文档——取消不留痕迹。
class TraceSheet extends StatefulWidget {
  final Uint8List imageBytes;
  final TraceMode initialMode;

  /// 誊写 OCR 语言；null = 面板自己按设置读（回落路径）。
  /// 原生面板跑在独立引擎里，读不到主 app 的设置缓存，由主 app 传进来。
  final OcrLanguage? ocrLanguage;

  /// 线稿风格（线条 / 素描）；null = 面板自己按设置读（回落路径）。
  final SketchStyle? sketchStyle;

  /// 打开时是否停在「自动」档位（设置里选的是自动）。
  final bool autoFirst;

  /// 自动档：向主 app 要图片判定结果（规则见 `trace_guess.dart`）。
  /// null = 自动档不可用（面板不显示「自动」按钮）。
  final Future<TraceMode> Function()? guess;

  final Future<SvgTraceResult> Function(TraceMode mode, SketchStyle style)
      process;
  final ValueChanged<SvgTraceResult> onPlace;
  final VoidCallback onClose;

  const TraceSheet({
    super.key,
    required this.imageBytes,
    required this.initialMode,
    required this.process,
    required this.onPlace,
    required this.onClose,
    this.ocrLanguage,
    this.sketchStyle,
    this.autoFirst = false,
    this.guess,
  });

  @override
  State<TraceSheet> createState() => _TraceSheetState();
}

class _TraceSheetState extends State<TraceSheet> {
  AppPalette get _p => AppPaletteScope.of(context);

  late TraceMode _mode;

  /// 是否停在「自动」档位：进面板时先让主 app 判定，再按判定出的档位生成。
  /// `_mode` 在判定后就是判定出的档位。
  late bool _auto;

  /// 自动档是否已经拿到判定结果（拿到后才显示「已自动选为…」）。
  bool _resolved = false;

  /// 线稿风格：只在「线稿」档位下参与生成。
  late SketchStyle _style;

  /// 誊写 OCR 语言：打开面板时定下来，说明文案不声称没开的语言。
  late final OcrLanguage _ocrLanguage;
  bool _busy = true;
  bool _placing = false;
  SvgTraceResult? _result;
  String? _error;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _auto = widget.autoFirst && widget.guess != null;
    _style = widget.sketchStyle ?? loadSketchStyle();
    _ocrLanguage = widget.ocrLanguage ?? loadOcrLanguage();
    _doRun();
  }

  void _selectMode(TraceMode m) {
    if (!_auto && m == _mode) return;
    setState(() {
      _auto = false;
      _resolved = false;
      _mode = m;
      _busy = true;
      _result = null;
      _error = null;
    });
    _doRun();
  }

  void _selectAuto() {
    if (_auto || widget.guess == null) return;
    setState(() {
      _auto = true;
      _resolved = false;
      _busy = true;
      _result = null;
      _error = null;
    });
    _doRun();
  }

  void _selectStyle(SketchStyle s) {
    if (s == _style) return;
    setState(() {
      _style = s;
      _busy = true;
      _result = null;
      _error = null;
    });
    _doRun();
  }

  Future<void> _doRun() async {
    final token = ++_token;
    try {
      if (_auto && !_resolved) {
        // 自动档：先判定档位。只判定一次——之后只换线稿风格不重新判定。
        final picked = await widget.guess!();
        if (!mounted || token != _token) return;
        setState(() {
          _mode = picked;
          _resolved = true;
        });
      }
      final result = await widget.process(_mode, _style);
      if (!mounted || token != _token) return;
      setState(() {
        _result = result;
        _busy = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || token != _token) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  void _retry() {
    setState(() {
      _busy = true;
      _result = null;
      _error = null;
    });
    _doRun();
  }

  bool get _canPlace =>
      !_busy && !_placing && _result != null && _result!.strokes.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height - 88,
      ),
      child: ChromeSheetSurface(
        color: _p.sheet,
        padding: EdgeInsets.fromLTRB(24, 10, 24, 18 + bottom),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const ChromeSheetGrabber(),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Text('照片变成粉笔画',
                          style: TextStyle(
                              color: _p.label,
                              fontSize: 17,
                              fontWeight: FontWeight.w600)),
                    ),
                    _closeButton(),
                  ],
                ),
              ),
              Text(
                '从本地选一张照片，让线条留在黑板上。',
                style: TextStyle(
                    color: _p.secondaryLabel, fontSize: 13, height: 1.7),
              ),
              const SizedBox(height: 12),
              _modeSwitch(),
              const SizedBox(height: 8),
              if (_mode == TraceMode.sketch) ...[
                _styleSwitch(),
                const SizedBox(height: 8),
              ],
              Text(
                _hint,
                style: TextStyle(
                    color: _auto && _resolved
                        ? _p.secondaryLabel
                        : _p.tertiaryLabel,
                    fontSize: 13,
                    height: 1.5),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _PreviewTile(
                      label: '原图',
                      child: Image.memory(
                        widget.imageBytes,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        cacheWidth: 420,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _PreviewTile(
                      label: '粉笔预览',
                      // 识别状态只由底部状态行说；busy 时这里不再重复「识别中」。
                      caption: _result == null
                          ? '待生成'
                          : '${_result!.strokes.length} 笔',
                      child: _chalkPreview(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _statusLine(),
              const SizedBox(height: 14),
              _placeButton(),
              const SizedBox(height: 8),
              Text(
                '照片只用于本次转换；放置后得到可擦除、可撤销的粉笔笔画。',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: _p.tertiaryLabel, fontSize: 12, height: 1.6),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 底部状态行的进行中文案：自动档判定阶段单独一句话。
  String get _busyText {
    if (_auto && !_resolved) return '正在识别图片…';
    return _mode != TraceMode.sketch
        ? '正在识别轮廓与文字…'
        : (_style == SketchStyle.tone ? '正在生成素描…' : '正在生成线稿…');
  }

  /// 档位说明：自动档显示判定结果（已自动选为…），显式档位显示该档说明。
  String get _hint {
    if (_auto) {
      if (!_resolved) return '自动：按图片内容在临摹 / 誊写 / 线稿里挑一档。';
      return switch (_mode) {
        TraceMode.sketch =>
          '已自动选为「线稿 · ${_style == SketchStyle.tone ? '素描' : '线条'}」：图片像照片或画作。',
        TraceMode.transcribe => '已自动选为「誊写」：图里认出了可重写的文字。',
        TraceMode.lineArt => '已自动选为「临摹」：图片像手写或线稿，没认出足够文字。',
      };
    }
    return switch (_mode) {
      TraceMode.transcribe =>
        '誊写只识别${labelOfOcrLanguage(_ocrLanguage)}；其他语言请用临摹。',
      TraceMode.sketch => switch (_style) {
          SketchStyle.tone => '素描：手绘感的粗线条加网点明暗，越暗的地方网点越密；图里的文字原位重写成粉笔字。',
          SketchStyle.line => '线条：提取照片或画作的轮廓线，再画到黑板上；图里的文字原位重写成粉笔字。',
        },
      TraceMode.lineArt => '临摹：照着原图的线条描，保留原来的笔迹形态。',
    };
  }

  Widget _chalkPreview() {
    if (_busy) {
      // 识别中只留转圈：文字统一由底部状态行说。
      return const Center(child: CupertinoActivityIndicator(radius: 10));
    }
    final result = _result;
    if (result == null || result.strokes.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(CupertinoIcons.photo, size: 20, color: Color(0x3DF6F1E4)),
            SizedBox(height: 6),
            Text('没有可预览的笔画',
                style: TextStyle(color: Color(0xFF8FA08A), fontSize: 12)),
          ],
        ),
      );
    }
    return CustomPaint(
      painter: _TracePreviewPainter(result.strokes),
      child: const SizedBox.expand(),
    );
  }

  Widget _statusLine() {
    if (_busy) {
      return Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CupertinoActivityIndicator(radius: 7),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(_busyText,
                style: TextStyle(color: _p.secondaryLabel, fontSize: 13)),
          ),
        ],
      );
    }
    if (_error != null) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text('描摹失败：$_error',
                style: TextStyle(
                    color: _p.danger, fontSize: 13, height: 1.5)),
          ),
          _textButton('重试', _retry),
        ],
      );
    }
    final result = _result;
    if (result == null || result.strokes.isEmpty) {
      return Row(
        children: [
          Expanded(
            child: Text(
              result?.emptyHint ?? '没识别出可放置的笔画，换张边缘清晰的图，或切到临摹。',
              style: TextStyle(
                  color: _p.secondaryLabel, fontSize: 13, height: 1.5),
            ),
          ),
        ],
      );
    }
    return Row(
      children: [
        Icon(CupertinoIcons.check_mark_circled, size: 15, color: _p.accent),
        const SizedBox(width: 6),
        Expanded(
          child: Text('${result.modeLabel} · ${result.strokes.length} 笔',
              style: TextStyle(color: _p.label, fontSize: 13)),
        ),
      ],
    );
  }

  Widget _modeSwitch() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: _p.track,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          // 「自动」由图片内容判定档位（主 app 给判定结果）；没有判定能力就不显示。
          if (widget.guess != null) Expanded(child: _autoButton()),
          Expanded(child: _modeButton('临摹', TraceMode.lineArt)),
          Expanded(child: _modeButton('誊写', TraceMode.transcribe)),
          Expanded(child: _modeButton('线稿', TraceMode.sketch)),
        ],
      ),
    );
  }

  /// 线稿风格（只在「线稿」档位下出现）：线条 / 素描。
  Widget _styleSwitch() {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: _p.track,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(child: _styleButton('线条', SketchStyle.line)),
          Expanded(child: _styleButton('素描', SketchStyle.tone)),
        ],
      ),
    );
  }

  Widget _styleButton(String label, SketchStyle s) {
    final active = _style == s;
    return Semantics(
      button: true,
      selected: active,
      label: '$label，${s == SketchStyle.tone ? '手绘线条加网点明暗' : '只画轮廓线'}',
      child: GestureDetector(
        key: Key('trace-style-${s.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: active ? null : () => _selectStyle(s),
        child: Container(
          constraints: const BoxConstraints(minHeight: 34),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? _p.accentFill : const Color(0x00000000),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(label,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: active ? _p.onAccent : _p.secondaryLabel,
                  fontSize: 13.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400)),
        ),
      ),
    );
  }

  Widget _modeButton(String label, TraceMode m) {
    return _tab(
      key: Key('trace-mode-${m.name}'),
      label: label,
      active: !_auto && _mode == m,
      semanticsLabel: '$label，${switch (m) {
        TraceMode.lineArt => '保留轮廓与构图',
        TraceMode.transcribe => '${labelOfOcrLanguage(_ocrLanguage)}识别重写',
        TraceMode.sketch => '照片转线条',
      }}',
      onTap: () => _selectMode(m),
    );
  }

  Widget _autoButton() {
    return _tab(
      key: const Key('trace-mode-auto'),
      label: '自动',
      active: _auto,
      semanticsLabel: '自动，按图片内容在临摹、誊写、线稿里选一档',
      onTap: _selectAuto,
    );
  }

  Widget _tab({
    required Key key,
    required String label,
    required bool active,
    required String semanticsLabel,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      selected: active,
      label: semanticsLabel,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: active ? null : onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? _p.accentFill : const Color(0x00000000),
            borderRadius: BorderRadius.circular(8),
            boxShadow: active
                ? const [
                    BoxShadow(
                        color: Color(0x18000000),
                        blurRadius: 3,
                        offset: Offset(0, 1))
                  ]
                : null,
          ),
          child: Text(label,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: active ? _p.onAccent : _p.secondaryLabel,
                  fontSize: 15,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400)),
        ),
      ),
    );
  }

  Widget _placeButton() {
    return Semantics(
      button: true,
      enabled: _canPlace,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _canPlace
            ? () {
                final r = _result;
                if (r == null) return;
                setState(() => _placing = true);
                widget.onPlace(r);
              }
            : null,
        child: Opacity(
          key: const Key('trace-place'),
          opacity: _canPlace ? 1 : 0.45,
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              color: _p.accentFill,
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: Text('放到当前板',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: _p.onAccent,
                    fontSize: 17,
                    fontWeight: FontWeight.w600)),
          ),
        ),
      ),
    );
  }

  Widget _closeButton() {
    return Semantics(
      button: true,
      label: '关闭',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onClose,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: _p.iconButton,
                shape: BoxShape.circle,
              ),
              child: Icon(CupertinoIcons.xmark, size: 16, color: _p.icon),
            ),
          ),
        ),
      ),
    );
  }

  Widget _textButton(String label, VoidCallback onTap) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Center(
              child: Text(label,
                  style: TextStyle(color: _p.accent, fontSize: 13)),
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewTile extends StatelessWidget {
  final String label;

  /// 右上角小字；null 时不显示（隐私说明只在面板底部说一遍）。
  final String? caption;
  final Widget child;

  const _PreviewTile({
    required this.label,
    this.caption,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPaletteScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: Container(
            // 预览画在板面上：保持黑板色。
            height: 134,
            color: const Color(0xFF1B2620),
            child: child,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: Text(label,
                    style: TextStyle(
                        color: p.secondaryLabel, fontSize: 12)),
              ),
              if (caption != null)
                Flexible(
                  flex: 2,
                  child: Text(caption!,
                      textAlign: TextAlign.right,
                      style:
                          TextStyle(color: p.tertiaryLabel, fontSize: 12)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 笔画预览：按包围盒缩放到小图，只画线条轮廓（不是最终粉笔纹理）。
class _TracePreviewPainter extends CustomPainter {
  final List<AiStrokeSpec> strokes;

  _TracePreviewPainter(this.strokes);

  @override
  void paint(Canvas canvas, Size size) {
    final usable = strokes.where((s) => s.points.length >= 2).toList();
    if (usable.isEmpty) return;
    var loX = double.infinity, loY = double.infinity;
    var hiX = -double.infinity, hiY = -double.infinity;
    for (final s in usable) {
      for (final p in s.points) {
        if (p.dx < loX) loX = p.dx;
        if (p.dy < loY) loY = p.dy;
        if (p.dx > hiX) hiX = p.dx;
        if (p.dy > hiY) hiY = p.dy;
      }
    }
    final b = Rect.fromLTRB(loX, loY, hiX, hiY);
    if (!b.isFinite || b.width <= 0 || b.height <= 0) return;
    const pad = 8.0;
    final s = math.min(
      (size.width - pad * 2) / b.width,
      (size.height - pad * 2) / b.height,
    );
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(s);
    canvas.translate(-b.center.dx, -b.center.dy);
    var n = 0;
    for (final stroke in usable) {
      if (n++ > 1500) break;
      final path = Path()
        ..moveTo(stroke.points.first.dx, stroke.points.first.dy);
      for (final p in stroke.points.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      final screenW = (stroke.size * s).clamp(0.6, 2.4);
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = screenW / s
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = stroke.color,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TracePreviewPainter oldDelegate) =>
      oldDelegate.strokes != strokes;
}
