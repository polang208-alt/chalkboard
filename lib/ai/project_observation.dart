import 'dart:ui' as ui;

import 'board_observation.dart';

/// 一块板的轻量摘要（不截图）：板数多时控制请求体积。
class BoardBrief {
  final int index;
  final int strokes;
  final bool hasAi;

  /// 该板上的文字预览（当前板可能带 OCR 标注；其余板通常为 null）。
  final String? preview;

  const BoardBrief({
    required this.index,
    required this.strokes,
    this.hasAi = false,
    this.preview,
  });

  String get line {
    final who = hasAi ? '含 AI 笔迹' : '用户笔迹';
    final p = (preview == null || preview!.trim().isEmpty)
        ? ''
        : '，文字：${_clip(preview!, 16)}';
    return '第 ${index + 1} 块：$strokes 笔（$who）$p';
  }
}

/// 项目级观察：给 AI 的画板全貌。
///
/// 只截当前板（[board]），其余板只给文字摘要（[boards]）——不给每块板都截图，
/// 控制请求体积与 token。无限画布额外给出相机缩放与可见世界矩形，让模型知道
/// 「视野之外还有内容」。
class ProjectObservation {
  /// 'paged'（板组）或 'infinite'（无限画布）。
  final String mode;
  final int boardCount;
  final int currentBoard; // 0-based
  final List<BoardBrief> boards;
  final BoardObservation board;
  final double zoom;
  final ui.Rect? visibleWorld;
  final ui.Rect? contentBounds;

  const ProjectObservation({
    required this.mode,
    required this.boardCount,
    required this.currentBoard,
    required this.boards,
    required this.board,
    this.zoom = 1.0,
    this.visibleWorld,
    this.contentBounds,
  });

  String get summary {
    final b = StringBuffer();
    b.writeln('项目视图：${mode == 'infinite' ? '无限画布' : '板组'}，'
        '共 $boardCount 块板，当前第 ${currentBoard + 1} 块。');
    if (boards.isNotEmpty) {
      b.writeln('各板概况：');
      for (final e in boards.take(8)) {
        b.writeln('- ${e.line}');
      }
      if (boards.length > 8) b.writeln('- …另有 ${boards.length - 8} 块未列出');
    }
    if (mode == 'infinite') {
      final v = visibleWorld;
      final c = contentBounds;
      b.writeln('视图：缩放 ${(zoom * 100).round()}%，'
          '可见区域 ${v == null ? '未知' : _fmtRect(v)}，'
          '内容范围 ${c == null ? '空' : _fmtRect(c)}。');
    }
    return b.toString().trimRight();
  }
}

String _fmtRect(ui.Rect r) =>
    '[${r.left.round()},${r.top.round()},${r.width.round()},${r.height.round()}]';

String _clip(String s, int max) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > max ? '${t.substring(0, max)}…' : t;
}
