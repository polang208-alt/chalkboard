import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../ai/stroke_library.dart' show AiStrokeSpec;
import '../../trace/svg_to_strokes.dart';
import '../../trace/trace_mode.dart';
import '../chalk_theme.dart';

/// 照片描摹任务 sheet：先看原图，再选临摹/誊写，看到笔画预览后
/// 才决定「放到当前板」。生成过程不写文档——取消不留痕迹。
class TraceSheet extends StatefulWidget {
  final Uint8List imageBytes;
  final TraceMode initialMode;
  final Future<SvgTraceResult> Function(TraceMode mode) process;
  final ValueChanged<SvgTraceResult> onPlace;
  final VoidCallback onClose;

  const TraceSheet({
    super.key,
    required this.imageBytes,
    required this.initialMode,
    required this.process,
    required this.onPlace,
    required this.onClose,
  });

  @override
  State<TraceSheet> createState() => _TraceSheetState();
}

class _TraceSheetState extends State<TraceSheet> {
  late TraceMode _mode;
  bool _busy = true;
  bool _placing = false;
  SvgTraceResult? _result;
  String? _error;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _doRun();
  }

  void _selectMode(TraceMode m) {
    if (m == _mode) return;
    setState(() {
      _mode = m;
      _busy = true;
      _result = null;
      _error = null;
    });
    _doRun();
  }

  Future<void> _doRun() async {
    final token = ++_token;
    try {
      final result = await widget.process(_mode);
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
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height - 88,
      ),
      decoration: const BoxDecoration(
        color: ChalkColors.sheet,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [
          BoxShadow(
              color: Color(0x30101E17), blurRadius: 32, offset: Offset(0, -8)),
        ],
      ),
      padding: EdgeInsets.fromLTRB(24, 10, 24, 18 + bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: Container(
                width: 32,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0x9980917A),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 44,
              child: Row(
                children: [
                  const Text('照片变成粉笔画',
                      style: TextStyle(
                          color: ChalkColors.cream,
                          fontSize: 17,
                          fontWeight: FontWeight.w600)),
                  const Spacer(),
                  _closeButton(),
                ],
              ),
            ),
            const Text(
              '从本地选一张照片，让线条留在黑板上。',
              style: TextStyle(
                  color: Color(0xFFB3C0A9), fontSize: 12, height: 1.7),
            ),
            const SizedBox(height: 12),
            _modeSwitch(),
            const SizedBox(height: 8),
            const Text(
              '誊写支持中文、英文、日文与韩文；其他语言请用临摹。',
              style: TextStyle(
                  color: Color(0xFF8FA08A), fontSize: 11.5, height: 1.5),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _PreviewTile(
                    label: '原图',
                    caption: '仅本次转换',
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
                    caption: _busy
                        ? '识别中…'
                        : _result == null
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
            const SizedBox(height: 2),
            _cancelButton(),
            const SizedBox(height: 4),
            const Text(
              '照片只用于本次转换；放置后得到可擦除、可撤销的粉笔笔画。',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Color(0xFF8FA08A), fontSize: 11.5, height: 1.6),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chalkPreview() {
    if (_busy) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CupertinoActivityIndicator(radius: 10),
            SizedBox(height: 8),
            Text('正在识别…',
                style: TextStyle(color: Color(0xFFA8BBA0), fontSize: 11)),
          ],
        ),
      );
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
                style: TextStyle(color: Color(0xFF8FA08A), fontSize: 11)),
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
      return const Row(
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CupertinoActivityIndicator(radius: 7),
          ),
          SizedBox(width: 8),
          Expanded(
            child: Text('正在识别轮廓与文字…',
                style: TextStyle(color: Color(0xFFB3C0A9), fontSize: 12)),
          ),
        ],
      );
    }
    if (_error != null) {
      return Row(
        children: [
          Expanded(
            child: Text('描摹失败：$_error',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: ChalkColors.danger, fontSize: 12, height: 1.5)),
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
              style: const TextStyle(
                  color: Color(0xFFA4B49C), fontSize: 12, height: 1.5),
            ),
          ),
        ],
      );
    }
    return Row(
      children: [
        const Icon(CupertinoIcons.check_mark_circled,
            size: 15, color: ChalkColors.cyan),
        const SizedBox(width: 6),
        Expanded(
          child: Text('${result.modeLabel} · ${result.strokes.length} 笔',
              style: const TextStyle(color: Color(0xFFDCE2D2), fontSize: 12)),
        ),
      ],
    );
  }

  Widget _modeSwitch() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF18281F),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(child: _modeButton('临摹', TraceMode.lineArt)),
          Expanded(child: _modeButton('誊写', TraceMode.transcribe)),
        ],
      ),
    );
  }

  Widget _modeButton(String label, TraceMode m) {
    final active = _mode == m;
    return Semantics(
      button: true,
      selected: active,
      label: '$label，${m == TraceMode.lineArt ? '保留轮廓与构图' : '中英文识别重写'}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: active ? null : () => _selectMode(m),
        child: Container(
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? ChalkColors.yellow : const Color(0x00000000),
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
              style: TextStyle(
                  color: active
                      ? const Color(0xFF25372D)
                      : const Color(0xFFA9B99F),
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
            height: 52,
            decoration: BoxDecoration(
              color: ChalkColors.yellow,
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: const Text('放到当前板',
                style: TextStyle(
                    color: Color(0xFF2A3D2F),
                    fontSize: 17,
                    fontWeight: FontWeight.w600)),
          ),
        ),
      ),
    );
  }

  Widget _cancelButton() {
    return Semantics(
      button: true,
      label: '取消描摹',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onClose,
        child: Container(
          height: 44,
          alignment: Alignment.center,
          child: const Text('取消',
              style: TextStyle(color: Color(0xFFD4DFC7), fontSize: 15)),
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
              decoration: const BoxDecoration(
                color: Color(0x0FF6F1E4),
                shape: BoxShape.circle,
              ),
              child: const Icon(CupertinoIcons.xmark,
                  size: 16, color: Color(0xFFCAD4C0)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _textButton(String label, VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: 44,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Center(
            child: Text(label,
                style: const TextStyle(color: ChalkColors.cream, fontSize: 13)),
          ),
        ),
      ),
    );
  }
}

class _PreviewTile extends StatelessWidget {
  final String label;
  final String caption;
  final Widget child;

  const _PreviewTile({
    required this.label,
    required this.caption,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: Container(
            height: 134,
            color: const Color(0xFF1B2620),
            child: child,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            children: [
              Text(label,
                  style: const TextStyle(
                      color: Color(0xFFC0CDB7), fontSize: 11.5)),
              const Spacer(),
              Text(caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Color(0xFF8FA08A), fontSize: 10.5)),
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
