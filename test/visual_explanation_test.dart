import 'package:chalkboard_mvp/ui/experiments/triangle_lesson.dart';
import 'package:chalkboard_mvp/ui/pages/visual_explanation_page.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _toggle = Key('lesson-toggle');
const _next = Key('lesson-next');
const _previous = Key('lesson-previous');
const _result = Key('lesson-result');

Future<void> _open(WidgetTester tester, {bool reduceMotion = false}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    CupertinoApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: child!,
      ),
      home: const VisualExplanationPage(),
    ),
  );
}

double _position(WidgetTester tester) => tester
    .widget<TriangleLessonBoard>(find.byType(TriangleLessonBoard))
    .playback
    .value;

void main() {
  test('每一步的静态跳转都对应完整画面，不提前切入下一步', () {
    for (var i = 0; i < TriangleLesson.steps.length; i++) {
      expect(TriangleLesson.frame(TriangleLesson.drawnAt(i)), (
        step: i,
        drawing: 1.0,
      ));
    }
    expect(TriangleLesson.frame(0), (step: 0, drawing: 0.0));
    expect(TriangleLesson.frame(1), (step: 2, drawing: 1.0));
  });

  testWidgets('播放、暂停和继续：暂停保留当前画面，继续不会从头来', (tester) async {
    await _open(tester);
    expect(find.text('跟着粉笔线看'), findsOneWidget);

    await tester.tap(find.byKey(_toggle));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('先找到底和高'), findsOneWidget);
    expect(
      TriangleLesson.frame(_position(tester)).drawing,
      inExclusiveRange(0, 1),
    );

    await tester.tap(find.byKey(_toggle));
    await tester.pump();
    final pausedAt = _position(tester);
    await tester.pump(const Duration(seconds: 5));
    expect(_position(tester), pausedAt);
    expect(find.text('继续播放'), findsOneWidget);

    await tester.tap(find.byKey(_toggle));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('用两块拼成一块'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('可逐步前后回看，直接看结论后可以重播', (tester) async {
    await _open(tester);
    await tester.tap(find.byKey(_next));
    await tester.pump();
    expect(find.text('先找到底和高'), findsOneWidget);
    await tester.tap(find.byKey(_next));
    await tester.pump();
    expect(find.text('用两块拼成一块'), findsOneWidget);
    await tester.tap(find.byKey(_previous));
    await tester.pump();
    expect(find.text('先找到底和高'), findsOneWidget);
    expect(TriangleLesson.frame(_position(tester)).drawing, 1);

    await tester.tap(find.byKey(_result));
    await tester.pump();
    expect(find.text('一块就是一半'), findsOneWidget);
    expect(find.text('从头看'), findsOneWidget);
    expect(_position(tester), 1);

    await tester.tap(find.byKey(_toggle));
    await tester.pump();
    expect(find.text('先找到底和高'), findsOneWidget);
    expect(_position(tester), lessThan(1));
    await tester.pumpAndSettle();
  });

  testWidgets('减少动态效果：播放按钮改为显示完整的静态步骤', (tester) async {
    await _open(tester, reduceMotion: true);
    expect(find.text('开始看'), findsOneWidget);
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    expect(TriangleLesson.frame(_position(tester)), (step: 0, drawing: 1.0));
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    expect(TriangleLesson.frame(_position(tester)), (step: 1, drawing: 1.0));
    expect(find.text('暂停'), findsNothing);
  });
}
