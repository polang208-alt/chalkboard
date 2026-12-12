import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/engine/stroke.dart' show StrokePoint;
import 'package:chalkboard_mvp/ui/board_page.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';

/// 与落点、缩放无关的形状签名：平移到原点、按最长边归一化后取点。
String _shapeSignature(List<List<StrokePoint>> group) {
  final points = [for (final s in group) ...s];
  if (points.isEmpty) return '';
  var minX = points.first.pos.dx, maxX = minX;
  var minY = points.first.pos.dy, maxY = minY;
  for (final p in points) {
    minX = math.min(minX, p.pos.dx);
    maxX = math.max(maxX, p.pos.dx);
    minY = math.min(minY, p.pos.dy);
    maxY = math.max(maxY, p.pos.dy);
  }
  final span = math.max(maxX - minX, maxY - minY);
  if (span <= 0) return '';
  return group
      .map((s) => s
          .map((p) =>
              '${((p.pos.dx - minX) / span).toStringAsFixed(4)},'
              '${((p.pos.dy - minY) / span).toStringAsFixed(4)}')
          .join(';'))
      .join('|');
}

void main() {
  testWidgets('更多 → 画一张 → 逐笔写入当前板（不清空已有笔迹）',
      (tester) async {
    saveStudioMode(StudioMode.paged);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    BoardPage board() =>
        tester.widget<BoardPage>(find.byType(BoardPage).first);

    // 先由用户画一笔，验证涂鸦是追加而不是覆盖。
    final g = await tester.startGesture(const Offset(195, 300));
    await g.moveBy(const Offset(40, 10));
    await g.up();
    await tester.pump();
    final before = board().engine.doc.strokes.length;
    expect(before, greaterThan(0));

    await tester.tap(find.byKey(const Key('top-more')));
    await tester.pumpAndSettle();
    expect(find.text('画一张涂鸦'), findsOneWidget);

    await tester.tap(find.text('画一张涂鸦'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('画一张'), findsOneWidget);
    expect(find.byKey(const Key('doodle-draw')), findsOneWidget);

    await tester.tap(find.byKey(const Key('doodle-draw')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(board().engine.doc.strokes.length, greaterThan(before));
    expect(find.byKey(const Key('doodle-draw')), findsNothing);

    // 让状态提示定时器走完，避免测试收尾报 pending timer。
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('换一张：sheet 不关闭、替换刚画的那张，且仍是一次撤销',
      (tester) async {
    saveStudioMode(StudioMode.paged);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    BoardPage board() =>
        tester.widget<BoardPage>(find.byType(BoardPage).first);

    await tester.tap(find.byKey(const Key('top-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('画一张涂鸦'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    final before = board().engine.doc.strokes.length;
    await tester.tap(find.byKey(const Key('doodle-reroll')));
    // 写入管线每笔有一帧延时；sheet 不关闭时没有路由动画帮 pumpAndSettle 推进。
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doodle-draw')), findsOneWidget); // sheet 仍在
    final afterOne = board().engine.doc.strokes.length;
    expect(afterOne, greaterThan(before));
    final firstIds = board()
        .engine
        .doc
        .strokes
        .skip(before)
        .map((s) => s.id)
        .toSet();

    // 再换一张：替换刚画的那组，笔画数不无限累加。
    // （两张样本的笔数不同，按 id 判断替换比按笔数判断可靠。）
    await tester.tap(find.byKey(const Key('doodle-reroll')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    final afterTwo = board().engine.doc.strokes.length;
    expect(afterTwo, greaterThan(before));
    expect(
        board()
            .engine
            .doc
            .strokes
            .skip(before)
            .map((s) => s.id)
            .toSet()
            .intersection(firstIds),
        isEmpty,
        reason: '上一张的笔画应被整组替换掉');

    // 整组作为一次撤销单元。
    board().engine.removeLastStroke();
    await tester.pump();
    expect(board().engine.doc.strokes.length, before);
    await tester.pump(const Duration(seconds: 31));

  });

  testWidgets('同一句连画两次：样本/姿态不再完全相同', (tester) async {
    saveStudioMode(StudioMode.paged);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    BoardPage board() =>
        tester.widget<BoardPage>(find.byType(BoardPage).first);

    Future<void> drawOnce() async {
      await tester.tap(find.byKey(const Key('top-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('画一张涂鸦'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('doodle-draw')));
      await tester.pumpAndSettle();
    }

    await drawOnce();
    final firstCount = board().engine.doc.strokes.length;
    expect(firstCount, greaterThan(0));
    final firstSig = _shapeSignature(
        board().engine.doc.strokes.take(firstCount).map((s) => s.points).toList());

    await drawOnce();
    final all = board().engine.doc.strokes;
    expect(all.length, greaterThan(firstCount));
    final secondSig = _shapeSignature(
        all.skip(firstCount).map((s) => s.points).toList());

    expect(firstSig, isNotEmpty);
    expect(secondSig, isNotEmpty);
    expect(secondSig, isNot(firstSig));
    await tester.pump(const Duration(seconds: 31));
  });
}
