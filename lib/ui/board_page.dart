import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/board_engine.dart';
import 'bench.dart' show seedDemoScribbles;
import 'board_painter.dart';

/// 单块黑板页：底图 + 内容层各自 RepaintBoundary，互不拖累。
class BoardPage extends StatelessWidget {
  final BoardEngine engine;
  const BoardPage({super.key, required this.engine});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, cons) {
      final size = cons.biggest;
      engine.setViewport(size, math.min(MediaQuery.devicePixelRatioOf(context), 3.0));

      // 首块板预置一组"演算"涂鸦，打开就有粉笔味。
      if (!engine.seeded && engine.id == 0 && size.width > 0) {
        engine.seeded = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => seedDemoScribbles(engine.doc));
      }

      return RepaintBoundary(
        child: Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(child: CustomPaint(painter: const BackgroundPainter())),
            ),
            Positioned.fill(
              child: ListenableBuilder(
                listenable: engine,
                builder: (_, __) => CustomPaint(painter: BoardPainter(engine)),
              ),
            ),
          ],
        ),
      );
    });
  }
}
