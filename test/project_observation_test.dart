import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/board_observation.dart';
import 'package:chalkboard_mvp/ai/project_observation.dart';

void main() {
  BoardObservation board() => const BoardObservation(
        image: null,
        area: Rect.fromLTWH(0, 0, 390, 700),
        summary: '',
        snapshot: BoardSnapshot(
            revision: 1, area: Rect.fromLTWH(0, 0, 390, 700), regions: []),
      );

  test('板组摘要：板数、当前页、各板笔数', () {
    final obs = ProjectObservation(
      mode: 'paged',
      boardCount: 5,
      currentBoard: 1,
      boards: const [
        BoardBrief(index: 0, strokes: 12),
        BoardBrief(index: 1, strokes: 0, preview: '你好'),
      ],
      board: board(),
    );
    final s = obs.summary;
    expect(s, contains('板组'));
    expect(s, contains('共 5 块板，当前第 2 块'));
    expect(s, contains('第 1 块：12 笔（用户笔迹）'));
    expect(s, contains('文字：你好'));
  });

  test('无限画布摘要：缩放、可见区域、内容范围', () {
    final obs = ProjectObservation(
      mode: 'infinite',
      boardCount: 1,
      currentBoard: 0,
      boards: const [BoardBrief(index: 0, strokes: 3, hasAi: true)],
      board: board(),
      zoom: 1.5,
      visibleWorld: const Rect.fromLTWH(-100, -50, 400, 600),
      contentBounds: const Rect.fromLTWH(0, 0, 1200, 900),
    );
    final s = obs.summary;
    expect(s, contains('无限画布'));
    expect(s, contains('缩放 150%'));
    expect(s, contains('可见区域 [-100,-50,400,600]'));
    expect(s, contains('内容范围 [0,0,1200,900]'));
    expect(s, contains('含 AI 笔迹'));
  });

  test('板数多于 8 块：只列前 8 块并说明', () {
    final boards = [
      for (var i = 0; i < 12; i++) BoardBrief(index: i, strokes: i)
    ];
    final obs = ProjectObservation(
        mode: 'paged',
        boardCount: 12,
        currentBoard: 0,
        boards: boards,
        board: board());
    expect(obs.summary, contains('另有 4 块未列出'));
  });
}
