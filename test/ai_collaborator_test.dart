import 'dart:ui' show Color, Offset, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_collaborator.dart';
import 'package:chalkboard_mvp/ai/mark_gesture.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';

void main() {
  test('MockTransport：AI 经公共 API 逐笔写入文档，相位闭环', () async {
    final doc = BoardDocument();
    doc.beginStroke(const Offset(10, 10), .5,
        const StrokeStyle(color: Color(0xFFFFFFFF), size: 6),
        simulatedPressure: true);
    doc.extendStroke(const Offset(200, 120), .5);
    doc.endStroke();
    final humanCount = doc.strokes.length;

    final ai = AiCollaborator(
      transport: MockChalkTransport(thinkFor: Duration.zero),
      tick: Duration.zero,
      pointsPerTick: 3,
    );
    final phases = <AiPhase>[];
    ai.addListener(() => phases.add(ai.phase));

    await ai.assist(doc);

    expect(ai.phase, AiPhase.idle);
    expect(doc.strokes.length, greaterThan(humanCount + 3)); // 人类 + 圈注若干
    const aiColor = Color(0xFF9FD8E8);
    expect(doc.strokes.any((s) => s.style.color == aiColor), isTrue);
    expect(doc.strokes.every((s) => s.points.isNotEmpty), isTrue);
    expect(phases.first, AiPhase.thinking);
    expect(phases.contains(AiPhase.writing), isTrue);
    expect(phases.last, AiPhase.idle);
    expect(ai.note, isNotNull);
  });

  test('标记模式：circle 标记 → 圈注 region；AI 笔画 author = ai', () async {
    final doc = BoardDocument();
    doc.beginStroke(const Offset(10, 10), .5,
        const StrokeStyle(color: Color(0xFFFFFFFF), size: 6),
        simulatedPressure: true);
    doc.extendStroke(const Offset(200, 120), .5);
    doc.endStroke();

    final ai = AiCollaborator(
      transport: MockChalkTransport(thinkFor: Duration.zero),
      tick: Duration.zero,
      pointsPerTick: 99,
    );
    final region = const Rect.fromLTWH(0, 0, 220, 130);
    await ai.assist(doc,
        mark: MarkGesture(
            kind: MarkKind.circle, region: region, anchor: region.center));

    final aiStrokes = doc.strokes.where((s) => s.author == StrokeAuthor.ai).toList();
    expect(aiStrokes, isNotEmpty);
    expect(doc.strokes.first.author, StrokeAuthor.human); // 原稿未被覆盖
    // 圈注笔画应环绕 region 外扩（非覆盖内容）：四边均存在
    final xs = aiStrokes.expand((s) => s.points.map((p) => p.pos.dx)).toList()..sort();
    expect(xs.first, lessThan(region.left));
    expect(xs.last, greaterThan(region.right));
    expect(ai.note, contains('圈住'));
  });

  test('标记模式：question 标记 → 回应画在标记旁边', () async {
    final doc = BoardDocument();
    final ai = AiCollaborator(
      transport: MockChalkTransport(thinkFor: Duration.zero),
      tick: Duration.zero,
      pointsPerTick: 99,
    );
    const anchor = Offset(300, 200);
    await ai.assist(doc,
        mark: const MarkGesture(
            kind: MarkKind.question,
            region: Rect.fromLTWH(280, 180, 40, 40),
            anchor: anchor));

    final aiStrokes = doc.strokes.where((s) => s.author == StrokeAuthor.ai).toList();
    expect(aiStrokes, isNotEmpty);
    // 回复起笔在 anchor 右侧（不压标记本身）
    final firstPt = aiStrokes.first.points.first.pos;
    expect(firstPt.dx, greaterThan(anchor.dx));
    expect(ai.note, contains('成立'));
  });

  test('AI 写入期间用户执笔 -> AI 等笔（不覆盖 active）', () async {
    final doc = BoardDocument();
    doc.beginStroke(const Offset(0, 0), .5,
        const StrokeStyle(color: Color(0xFFFFFFFF), size: 6),
        simulatedPressure: true);

    final ai = AiCollaborator(
      transport: MockChalkTransport(thinkFor: Duration.zero),
      tick: Duration.zero,
      pointsPerTick: 99,
    );
    var done = false;
    final f = ai.assist(doc).then((_) => done = true);

    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(done, isFalse); // 在等用户抬笔
    expect(doc.active, isNotNull);

    doc.endStroke(); // 用户抬笔
    await f;
    expect(done, isTrue);
    expect(doc.strokes.length, greaterThan(1));
  });
}
