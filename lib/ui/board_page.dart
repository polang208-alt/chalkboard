import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/board_engine.dart';
import 'bench.dart' show seedDemoScribbles;
import 'board_painter.dart';
import 'chalk_dust.dart';

/// 单块黑板页：底图 + 内容层各自 RepaintBoundary，互不拖累。
class BoardPage extends StatelessWidget {
  final BoardEngine engine;
  const BoardPage({super.key, required this.engine});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, cons) {
      final size = cons.biggest;
      engine.setViewport(size, math.min(MediaQuery.devicePixelRatioOf(context), 3.0));

      // 种子涂鸦仅在 bench 演示模式注入（?bench=1），正常使用保持空板。
      if (!engine.seeded &&
          engine.id == 0 &&
          size.width > 0 &&
          Uri.base.queryParameters['bench'] == '1') {
        engine.seeded = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => seedDemoScribbles(engine.doc));
      }

      return RepaintBoundary(
        child: Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                  child: CustomPaint(painter: BackgroundPainter())),
            ),
            Positioned.fill(
              // painter 自己监听引擎（repaint），这里不再逐事件重建 widget。
              child: CustomPaint(painter: BoardPainter(engine)),
            ),
            Positioned.fill(
              child: ChalkDustOverlay(
                engine: engine,
                readActive: () => engine.active,
                toScreen: (p) => p,
              ),
            ),
          ],
        ),
      );
    });
  }
}
