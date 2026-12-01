import 'dart:ui' show Color, Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_collaborator.dart';
import 'package:chalkboard_mvp/ai/ai_task.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';

void _seed(BoardDocument doc, Offset a, Offset b) {
  doc.beginStroke(a, .5, const StrokeStyle(color: Color(0xFFFFFFFF), size: 6),
      simulatedPressure: true);
  doc.extendStroke(b, .5);
  doc.endStroke();
}

void main() {
  test('Mock 整理：内容平移 + 分隔线装饰，可整体撤销', () async {
    final doc = BoardDocument();
    _seed(doc, const Offset(40, 40), const Offset(140, 90)); // 上半区
    _seed(doc, const Offset(40, 360), const Offset(140, 410)); // 下半区
    final beforeTop = List.of(doc.strokes.first.points);

    final ai = AiCollaborator(
      transport: MockChalkTransport(thinkFor: Duration.zero),
      tick: Duration.zero,
      pointsPerTick: 999,
    );
    final phases = <AiPhase>[];
    ai.addListener(() => phases.add(ai.phase));

    await ai.runTask(doc, AiTask.organize);

    expect(ai.phase, AiPhase.idle);
    expect(ai.note, isNotNull);
    expect(ai.canUndoAi, isTrue);
    // 内容确实移动了
    expect(doc.strokes.first.points.first.pos, isNot(beforeTop.first.pos));
    // 分隔线等装饰以 AI 身份写入（青色）
    final aiStrokes =
        doc.strokes.where((s) => s.author == StrokeAuthor.ai).toList();
    expect(aiStrokes, isNotEmpty);
    expect(aiStrokes.every((s) => s.style.color == const Color(0xFF9FD8E8)),
        isTrue);
    expect(phases.first, AiPhase.thinking);
    expect(phases.contains(AiPhase.writing), isTrue);
    expect(phases.last, AiPhase.idle);

    // 原子撤销：移动恢复 + 装饰删除
    await ai.undoAi();
    expect(ai.canUndoAi, isFalse);
    expect(doc.strokes.length, 2);
    expect(doc.strokes.first.points.first.pos, beforeTop.first.pos);
  });

  test('Mock 美化：框 + 下划线装饰，不动原稿', () async {
    final doc = BoardDocument();
    _seed(doc, const Offset(40, 40), const Offset(240, 140));
    final humanCount = doc.strokes.length;

    final ai = AiCollaborator(
      transport: MockChalkTransport(thinkFor: Duration.zero),
      tick: Duration.zero,
      pointsPerTick: 999,
    );
    await ai.runTask(doc, AiTask.beautify);

    expect(doc.strokes.length, greaterThan(humanCount + 2));
    expect(doc.strokes.first.author, StrokeAuthor.human); // 原稿仍在、未动
    final aiStrokes =
        doc.strokes.where((s) => s.author == StrokeAuthor.ai).toList();
    expect(aiStrokes.length, greaterThanOrEqualTo(6)); // 框 4 边 + 双下划线
    expect(ai.note, isNotNull);
  });

  test('空板：不加任何笔画，note 提示先画内容', () async {
    final doc = BoardDocument();
    final ai = AiCollaborator(
      transport: MockChalkTransport(thinkFor: Duration.zero),
      tick: Duration.zero,
    );
    await ai.runTask(doc, AiTask.organize);
    expect(doc.strokes, isEmpty);
    expect(ai.canUndoAi, isFalse);
    expect(ai.note, contains('先画点什么'));
  });

  test('AI 写入期间用户执笔 → AI 等笔，抬笔后继续完成', () async {
    final doc = BoardDocument();
    _seed(doc, const Offset(20, 20), const Offset(120, 80));
    doc.beginStroke(
        const Offset(300, 300), .5, const StrokeStyle(color: Color(0xFFFFFFFF), size: 6),
        simulatedPressure: true); // 用户正执笔

    final ai = AiCollaborator(
      transport: MockChalkTransport(thinkFor: Duration.zero),
      tick: Duration.zero,
      pointsPerTick: 999,
    );
    var done = false;
    final f = ai.runTask(doc, AiTask.beautify).then((_) => done = true);

    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(done, isFalse); // 在等用户抬笔
    expect(doc.active, isNotNull);

    doc.endStroke(); // 用户抬笔
    await f;
    expect(done, isTrue);
    expect(doc.strokes.where((s) => s.author == StrokeAuthor.ai), isNotEmpty);
  });
}
