import 'dart:ui' show Color, Offset, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_task.dart';
import 'package:chalkboard_mvp/ai/board_transform.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';

const _chalk = StrokeStyle(color: Color(0xFFFFFFFF), size: 6);

void _seed(BoardDocument doc, Offset a, Offset b) {
  doc.beginStroke(a, .5, _chalk, simulatedPressure: true);
  doc.extendStroke(b, .5);
  doc.endStroke();
}

TransformPlan _plan(List<TransformAction> actions) =>
    TransformPlan(understanding: 'u', actions: actions, note: 'n');

void main() {
  group('strokesInside（区域认领）', () {
    test('包围盒 100% 在区域内 → 认领', () {
      final doc = BoardDocument();
      _seed(doc, const Offset(0, 0), const Offset(100, 100));
      final hit = BoardTransform.strokesInside(
          doc, const Rect.fromLTWH(-10, -10, 120, 120));
      expect(hit, hasLength(1));
    });

    test('交集不足 55% → 不认领；exclude 生效', () {
      final doc = BoardDocument();
      _seed(doc, const Offset(0, 0), const Offset(100, 100));
      expect(
          BoardTransform.strokesInside(
              doc, const Rect.fromLTWH(-10, -10, 50, 120)),
          isEmpty);
      final s = doc.strokes.first;
      expect(
          BoardTransform.strokesInside(
              doc, const Rect.fromLTWH(-10, -10, 120, 120), exclude: {s}),
          isEmpty);
    });
  });

  group('applyMoves', () {
    test('区域成员按组中心平移，记录旧点位', () {
      final doc = BoardDocument();
      _seed(doc, const Offset(0, 0), const Offset(100, 100));
      final plan = _plan([
        const TransformAction(
          kind: TransformKind.move,
          from: Rect.fromLTWH(-10, -10, 120, 120),
          to: Offset(300, 300),
        ),
      ]);
      final rec = BoardTransform.applyMoves(doc, plan);
      expect(rec.oldPoints, hasLength(1));
      expect(rec.addedDecorations, isEmpty);
      // 组中心 ~ (50,50) → delta (250,250)
      expect(doc.strokes.first.points.first.pos.dx, closeTo(250, 1));
      expect(doc.strokes.first.points.first.pos.dy, closeTo(250, 1));
      // 空间网格已按新位置重建
      expect(doc.strokesIn(const Rect.fromLTWH(200, 200, 150, 150)),
          hasLength(1));
    });

    test('目标已在原处（位移 <20）→ 不动', () {
      final doc = BoardDocument();
      _seed(doc, const Offset(0, 0), const Offset(100, 100));
      final plan = _plan([
        const TransformAction(
          kind: TransformKind.move,
          from: Rect.fromLTWH(-10, -10, 120, 120),
          to: Offset(55, 55),
        ),
      ]);
      final rec = BoardTransform.applyMoves(doc, plan);
      expect(rec.oldPoints, isEmpty);
      expect(doc.strokes.first.points.first.pos, const Offset(0, 0));
    });

    test('区域外的笔画不移动', () {
      final doc = BoardDocument();
      _seed(doc, const Offset(0, 0), const Offset(100, 100));
      _seed(doc, const Offset(600, 600), const Offset(700, 700));
      final plan = _plan([
        const TransformAction(
          kind: TransformKind.move,
          from: Rect.fromLTWH(-10, -10, 120, 120),
          to: Offset(300, 300),
        ),
      ]);
      BoardTransform.applyMoves(doc, plan);
      expect(doc.strokes.last.points.first.pos, const Offset(600, 600));
    });
  });

  group('decorationsFor', () {
    test('box/underline/arrow/divide 生成本地装饰笔画', () {
      final doc = BoardDocument();
      final plan = _plan([
        const TransformAction(
            kind: TransformKind.box, around: Rect.fromLTWH(0, 0, 100, 50)),
        const TransformAction(
            kind: TransformKind.underline,
            around: Rect.fromLTWH(0, 100, 100, 20)),
        const TransformAction(
            kind: TransformKind.arrow,
            arrowFrom: Offset(0, 200),
            arrowTo: Offset(100, 200)),
        const TransformAction(kind: TransformKind.divide, at: 300),
      ]);
      final specs = BoardTransform.decorationsFor(doc, plan,
          boardBounds: const Rect.fromLTWH(0, 0, 400, 400));
      expect(specs.length, greaterThan(10));
      expect(specs.every((s) => s.color == const Color(0xFF9FD8E8)), isTrue);
      expect(specs.every((s) => s.points.length >= 2), isTrue);
      // 下划线两条，一条在区域下方
      final underline = specs.where((s) =>
          s.points.every((p) => (p.dy - 130).abs() < 20));
      expect(underline.length, greaterThanOrEqualTo(2));
    });

    test('框带标签时多一条标签线', () {
      final doc = BoardDocument();
      final plain = BoardTransform.decorationsFor(
          doc,
          _plan([
            const TransformAction(
                kind: TransformKind.box, around: Rect.fromLTWH(0, 0, 100, 50)),
          ]),
          boardBounds: const Rect.fromLTWH(0, 0, 400, 400));
      final labeled = BoardTransform.decorationsFor(
          doc,
          _plan([
            const TransformAction(
                kind: TransformKind.box,
                around: Rect.fromLTWH(0, 0, 100, 50),
                label: '重点'),
          ]),
          boardBounds: const Rect.fromLTWH(0, 0, 400, 400));
      expect(labeled.length, plain.length + 1);
    });
  });

  group('undo', () {
    test('恢复移动前的点位并删除装饰', () {
      final doc = BoardDocument();
      _seed(doc, const Offset(0, 0), const Offset(100, 100));
      final plan = _plan([
        const TransformAction(
          kind: TransformKind.move,
          from: Rect.fromLTWH(-10, -10, 120, 120),
          to: Offset(300, 300),
        ),
        const TransformAction(
            kind: TransformKind.box, around: Rect.fromLTWH(0, 0, 200, 200)),
      ]);
      final rec = BoardTransform.applyMoves(doc, plan);
      final specs = BoardTransform.decorationsFor(doc, plan,
          boardBounds: const Rect.fromLTWH(0, 0, 400, 400));
      for (final spec in specs) {
        doc.beginStroke(spec.points.first, .5,
            StrokeStyle(color: spec.color, size: spec.size),
            simulatedPressure: false, author: StrokeAuthor.ai);
        for (var i = 1; i < spec.points.length; i++) {
          doc.extendStroke(spec.points[i], .5);
        }
        rec.addedDecorations.add(doc.endStroke()!);
      }
      expect(doc.strokes.length, greaterThan(1));

      BoardTransform.undo(doc, rec);
      expect(doc.strokes, hasLength(1));
      expect(doc.strokes.first.points.first.pos, const Offset(0, 0));
    });
  });
}
