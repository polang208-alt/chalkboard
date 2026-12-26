import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/material.dart';

import '../../document/board_document.dart';
import '../../engine/stroke_renderer.dart';
import '../app_palette.dart';
import '../board_surface.dart';
import '../board_tone.dart';
import '../chalk_theme.dart';
import '../chrome/chrome.dart';
import '../pressable.dart';
import '../studio_mode.dart';

/// 「板组与模式」任务 sheet：模式切换、板导航、新增板、适合画面。
///
/// A 方案把模式从顶栏拿掉：模式是文档语义，应该和板号在一起。
/// 切换模式不会转换笔迹；两种模式各自保存画面与相机。
class BoardSheet extends StatelessWidget {
  final StudioMode mode;
  final int page;
  final int boardCount;
  final List<BoardDocument> docs;
  final int zoomPercent;
  final VoidCallback onClose;
  final ValueChanged<StudioMode> onMode;
  final ValueChanged<int> onJumpBoard;
  final VoidCallback onAddBoard;
  final VoidCallback onZoomFit;

  const BoardSheet({
    super.key,
    required this.mode,
    required this.page,
    required this.boardCount,
    required this.docs,
    required this.zoomPercent,
    required this.onClose,
    required this.onMode,
    required this.onJumpBoard,
    required this.onAddBoard,
    required this.onZoomFit,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPaletteScope.of(context);
    final bottom = MediaQuery.paddingOf(context).bottom;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height - 88,
      ),
      child: ChromeSheetSurface(
        color: p.sheet,
        padding: EdgeInsets.fromLTRB(24, 10, 24, 20 + bottom),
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
                  children: [
                    Expanded(
                      child: Text('板与模式',
                          style: TextStyle(
                              color: p.label,
                              fontSize: 17,
                              fontWeight: FontWeight.w600)),
                    ),
                    _closeButton(p),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '多块板左右翻页；无限画布是一块延伸的板。',
                style: TextStyle(
                    color: p.secondaryLabel, fontSize: 13, height: 1.7),
              ),
              const SizedBox(height: 14),
              _modeSwitch(p),
              const SizedBox(height: 8),
              Text(
                mode == StudioMode.paged
                    ? '板组：一屏一块，双指左右拖动翻板；新增的板接在最后一页。'
                    : '无限画布：双指拖动平移，捏合缩放。',
                style: TextStyle(
                    color: p.secondaryLabel, fontSize: 13, height: 1.7),
              ),
              const SizedBox(height: 16),
              Divider(height: 1, color: p.separator),
              const SizedBox(height: 16),
              if (mode == StudioMode.paged) ...[
                Text('全部板',
                    style: TextStyle(
                        color: p.secondaryLabel,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.4)),
                const SizedBox(height: 10),
                _boardGrid(),
              ] else
                _infiniteCard(p),
              const SizedBox(height: 16),
              Text(
                '切换模式不会转换笔迹，两种模式各自保存自己的画面：'
                '首次切过去空白是正常的，切回来原来的内容仍在。',
                style: TextStyle(
                    color: p.tertiaryLabel, fontSize: 13, height: 1.7),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _closeButton(AppPalette p) {
    return Semantics(
      button: true,
      label: '关闭',
      child: Pressable(
        onTap: onClose,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Container(
            margin: const EdgeInsets.only(left: 8),
            decoration: BoxDecoration(
              color: p.iconButton,
              shape: BoxShape.circle,
            ),
            child: Icon(CupertinoIcons.xmark, size: 17, color: p.icon),
          ),
        ),
      ),
    );
  }

  Widget _modeSwitch(AppPalette p) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.track,
        borderRadius: BorderRadius.circular(12),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _modeButton('板组', StudioMode.paged, p)),
            Expanded(child: _modeButton('无限画布', StudioMode.infinite, p)),
          ],
        ),
      ),
    );
  }

  Widget _modeButton(String label, StudioMode m, AppPalette p) {
    final active = mode == m;
    return Semantics(
      button: true,
      selected: active,
      label: label,
      child: Pressable(
        onTap: active ? null : () => onMode(m),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? p.thumb : const Color(0x00000000),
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
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: active ? p.label : p.secondaryLabel,
              fontSize: 15,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }

  Widget _boardGrid() {
    return LayoutBuilder(builder: (_, cons) {
      const gap = 8.0;
      final cellW = (cons.maxWidth - gap * 2) / 3;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (var i = 0; i < boardCount; i++)
            SizedBox(
              width: cellW,
              height: 74,
              child: _BoardCell(
                doc: i < docs.length ? docs[i] : null,
                index: i,
                active: i == page,
                onTap: () => onJumpBoard(i),
              ),
            ),
          SizedBox(
            width: cellW,
            height: 74,
            child: _AddBoardCell(onTap: onAddBoard),
          ),
        ],
      );
    });
  }

  Widget _infiniteCard(AppPalette p) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.separator),
      ),
      child: Row(
        children: [
          Icon(CupertinoIcons.fullscreen, size: 22, color: p.label),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('无限画布',
                    style: TextStyle(
                        color: p.label,
                        fontSize: 15,
                        fontWeight: FontWeight.w500)),
                const SizedBox(height: 2),
                Text('当前 $zoomPercent%',
                    style: TextStyle(color: p.secondaryLabel, fontSize: 13)),
              ],
            ),
          ),
          Semantics(
            button: true,
            label: '适合画面',
            child: Pressable(
              onTap: onZoomFit,
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(
                    horizontal: 10, vertical: 8),
                alignment: Alignment.center,
                child: Text('适合画面',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.accent, fontSize: 13)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BoardCell extends StatelessWidget {
  final BoardDocument? doc;
  final int index;
  final bool active;
  final VoidCallback onTap;

  const _BoardCell({
    required this.doc,
    required this.index,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPaletteScope.of(context);
    final tone = boardTone.value;
    final empty = doc == null || doc!.isEmpty;
    return Semantics(
      button: true,
      selected: active,
      label: '第${index + 1}块${active ? '，当前' : ''}',
      child: Pressable(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            // 缩略图是板面，跟随当前黑板色；选中描边跟强调色。
            color: tone.base,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: active ? p.accent : p.separator,
              width: active ? 1.5 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned.fill(
                child: empty
                    ? CustomPaint(painter: _BlankBoardPainter(tone))
                    : CustomPaint(painter: _MiniBoardPainter(doc!, tone)),
              ),
              Positioned(
                left: 6,
                bottom: 5,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: tone.edge.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text('第 ${index + 1} 块',
                      style: TextStyle(
                          color: active
                              ? ChalkColors.cream
                              : const Color(0xFFA8BBA0),
                          fontSize: 12)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddBoardCell extends StatelessWidget {
  final VoidCallback onTap;

  const _AddBoardCell({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = AppPaletteScope.of(context);
    return Semantics(
      button: true,
      label: '新增一块板',
      child: Pressable(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: p.separator),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(CupertinoIcons.add, size: 18, color: p.secondaryLabel),
              const SizedBox(height: 5),
              Text('新增板',
                  style: TextStyle(color: p.secondaryLabel, fontSize: 12)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 空板：一道很淡的粉笔痕 + 一小支粉笔，避免一排「加载中」的钢笔图标。
class _BlankBoardPainter extends CustomPainter {
  final BoardTone tone;

  _BlankBoardPainter(this.tone);

  @override
  void paint(Canvas canvas, Size size) {
    paintBoardSurface(canvas, size, tone);
    final w = size.width, h = size.height;
    canvas.drawPath(
      Path()
        ..moveTo(w * 0.26, h * 0.58)
        ..lineTo(w * 0.52, h * 0.38),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x2EF6F1E4),
    );
    canvas.save();
    canvas.translate(w * 0.58, h * 0.70);
    canvas.rotate(-0.1);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH(0, 0, w * 0.20, 3.6), const Radius.circular(1.2)),
      Paint()..color = const Color(0x40F6F1E4),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BlankBoardPainter oldDelegate) =>
      oldDelegate.tone != tone;
}

/// 74pt 高的小黑板预览：按内容包围盒缩放，空板上方由 _BlankBoardPainter 占位。
class _MiniBoardPainter extends CustomPainter {
  final BoardDocument doc;
  final BoardTone tone;

  _MiniBoardPainter(this.doc, this.tone);

  @override
  void paint(Canvas canvas, Size size) {
    paintBoardSurface(canvas, size, tone);
    final b = doc.contentBounds;
    if (b == null || b.isEmpty) return;
    const pad = 8.0;
    final s = math.min(
      (size.width - pad * 2) / math.max(1, b.width),
      (size.height - pad * 2) / math.max(1, b.height),
    );
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(s);
    canvas.translate(-b.center.dx, -b.center.dy);
    for (final st in doc.strokesIn(b)) {
      if (st.style.eraser) continue;
      StrokeRenderer.paintStroke(canvas, st, complete: true);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MiniBoardPainter oldDelegate) =>
      oldDelegate.doc != doc || oldDelegate.tone != tone;
}
