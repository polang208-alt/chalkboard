import 'dart:ui' show Color, Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_collaborator.dart';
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
