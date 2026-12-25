import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/stroke_library.dart';
import 'package:chalkboard_mvp/trace/sketch_edges.dart' show SketchStyle;
import 'package:chalkboard_mvp/trace/svg_to_strokes.dart';
import 'package:chalkboard_mvp/trace/trace_mode.dart';
import 'package:chalkboard_mvp/ui/pages/trace_sheet.dart';

final _png1x1 = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');

SvgTraceResult _result({int n = 2, String label = '临摹'}) => SvgTraceResult(
      [
        for (var i = 0; i < n; i++)
          AiStrokeSpec(
            color: const ui.Color(0xFFF6F1E4),
            size: 5,
            points: [
              ui.Offset(i * 10, 0),
              ui.Offset(i * 10 + 5, 10),
              ui.Offset(i * 10 + 10, 20),
            ],
          ),
      ],
      ui.Rect.zero,
      n,
      modeLabel: label,
    );

Future<void> _pump(WidgetTester tester, TraceSheet sheet) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(CupertinoApp(home: sheet));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('默认按设置档位生成，显示笔画数并可放置', (tester) async {
    final modes = <TraceMode>[];
    SvgTraceResult? placed;
    await _pump(
        tester,
        TraceSheet(
          imageBytes: _png1x1,
          initialMode: TraceMode.lineArt,
          process: (m, s) async {
            modes.add(m);
            return _result();
          },
          onPlace: (r) => placed = r,
          onClose: () {},
        ));

    expect(modes, [TraceMode.lineArt]);
    expect(find.text('临摹'), findsOneWidget);
    expect(find.text('粉笔预览'), findsOneWidget);
    expect(find.text('临摹 · 2 笔'), findsOneWidget);

    await tester.tap(find.text('放到当前板'));
    expect(placed, isNotNull);
    expect(placed!.strokes.length, 2);
  });

  testWidgets('誊写档位：初始即按誊写生成（不被默认临摹覆盖）', (tester) async {
    final modes = <TraceMode>[];
    await _pump(
        tester,
        TraceSheet(
          imageBytes: _png1x1,
          initialMode: TraceMode.transcribe,
          process: (m, s) async {
            modes.add(m);
            return _result(label: m == TraceMode.transcribe ? '誊写' : '临摹');
          },
          onPlace: (_) {},
          onClose: () {},
        ));
    expect(modes, [TraceMode.transcribe]);
    expect(find.text('誊写 · 2 笔'), findsOneWidget);
  });

  testWidgets('切到誊写会按新档位重新生成', (tester) async {
    final modes = <TraceMode>[];
    await _pump(
        tester,
        TraceSheet(
          imageBytes: _png1x1,
          initialMode: TraceMode.lineArt,
          process: (m, s) async {
            modes.add(m);
            return _result(label: m == TraceMode.transcribe ? '誊写' : '临摹');
          },
          onPlace: (_) {},
          onClose: () {},
        ));

    await tester.tap(find.text('誊写'));
    await tester.pumpAndSettle();

    expect(modes, [TraceMode.lineArt, TraceMode.transcribe]);
    expect(find.text('誊写 · 2 笔'), findsOneWidget);
  });

  testWidgets('线稿档位：说明跟着换，切档按线稿重新生成', (tester) async {
    final modes = <TraceMode>[];
    await _pump(
        tester,
        TraceSheet(
          imageBytes: _png1x1,
          initialMode: TraceMode.lineArt,
          sketchStyle: SketchStyle.line,
          process: (m, s) async {
            modes.add(m);
            return _result(label: m == TraceMode.sketch ? '线稿' : '临摹');
          },
          onPlace: (_) {},
          onClose: () {},
        ));

    expect(find.textContaining('临摹：照着原图的线条描'), findsOneWidget);
    // 风格切换只在「线稿」档位下出现。
    expect(find.byKey(const Key('trace-style-line')), findsNothing);

    await tester.tap(find.text('线稿'));
    await tester.pumpAndSettle();

    expect(modes, [TraceMode.lineArt, TraceMode.sketch]);
    expect(find.text('线稿 · 2 笔'), findsOneWidget);
    expect(find.textContaining('线条：提取照片或画作的轮廓线'), findsOneWidget);
    expect(find.textContaining('图里的文字原位重写成粉笔字'), findsOneWidget);
    expect(find.byKey(const Key('trace-style-line')), findsOneWidget);
    expect(find.byKey(const Key('trace-style-tone')), findsOneWidget);
  });

  testWidgets('线稿风格：切到素描按新风格重新生成，说明跟着换', (tester) async {
    final calls = <(TraceMode, SketchStyle)>[];
    await _pump(
        tester,
        TraceSheet(
          imageBytes: _png1x1,
          initialMode: TraceMode.sketch,
          sketchStyle: SketchStyle.line,
          process: (m, s) async {
            calls.add((m, s));
            return _result(label: s == SketchStyle.tone ? '素描' : '线稿');
          },
          onPlace: (_) {},
          onClose: () {},
        ));

    expect(calls, [(TraceMode.sketch, SketchStyle.line)]);
    expect(find.text('线稿 · 2 笔'), findsOneWidget);

    await tester.tap(find.byKey(const Key('trace-style-tone')));
    await tester.pumpAndSettle();

    expect(calls, [
      (TraceMode.sketch, SketchStyle.line),
      (TraceMode.sketch, SketchStyle.tone),
    ]);
    expect(find.text('素描 · 2 笔'), findsOneWidget);
    expect(find.textContaining('素描：手绘感的粗线条加网点明暗'), findsOneWidget);
    expect(find.textContaining('图里的文字原位重写成粉笔字'), findsOneWidget);
  });

  testWidgets('空结果：诚实提示，不提供放置', (tester) async {
    await _pump(
        tester,
        TraceSheet(
          imageBytes: _png1x1,
          initialMode: TraceMode.lineArt,
          process: (_, __) async => SvgTraceResult(const [], ui.Rect.zero, 0,
              emptyHint: '这张彩色图暂时只能在 web 上描摹'),
          onPlace: (_) {},
          onClose: () {},
        ));

    expect(find.text('这张彩色图暂时只能在 web 上描摹'), findsOneWidget);
    final btn = tester.widget<Opacity>(find.byKey(const Key('trace-place')));
    expect(btn.opacity, lessThan(1)); // 放置按钮置灰
  });

  testWidgets('关闭（右上角 X）只关闭，不放置任何笔画', (tester) async {
    var closed = 0;
    var placed = 0;
    await _pump(
        tester,
        TraceSheet(
          imageBytes: _png1x1,
          initialMode: TraceMode.lineArt,
          process: (_, __) async => _result(),
          onPlace: (_) => placed++,
          onClose: () => closed++,
        ));

    // 只有一个关闭入口：右上角 X（底部不再有「取消」）。
    expect(find.text('取消'), findsNothing);
    await tester.tap(find.byIcon(CupertinoIcons.xmark));
    expect(closed, 1);
    expect(placed, 0);
  });

  testWidgets('自动档：打开先判定，按判定结果生成，并显示自动选择结果', (tester) async {
    final calls = <TraceMode>[];
    var guessed = 0;
    await _pump(
        tester,
        TraceSheet(
          imageBytes: _png1x1,
          initialMode: TraceMode.lineArt,
          autoFirst: true,
          guess: () async {
            guessed++;
            return TraceMode.sketch;
          },
          sketchStyle: SketchStyle.line,
          process: (m, s) async {
            calls.add(m);
            return _result(label: m == TraceMode.sketch ? '线稿' : '临摹');
          },
          onPlace: (_) {},
          onClose: () {}));

    expect(guessed, 1);
    expect(calls, [TraceMode.sketch]);
    expect(find.textContaining('已自动选为「线稿 · 线条」'), findsOneWidget);
    expect(find.text('线稿 · 2 笔'), findsOneWidget);
    // 判成线稿：线稿风格切换出现；「自动」按钮在面板里。
    expect(find.byKey(const Key('trace-style-line')), findsOneWidget);
    expect(find.byKey(const Key('trace-mode-auto')), findsOneWidget);
  });

  testWidgets('自动档：点其他档位按手动档位生成，自动提示消失', (tester) async {
    final calls = <TraceMode>[];
    await _pump(
        tester,
        TraceSheet(
          imageBytes: _png1x1,
          initialMode: TraceMode.lineArt,
          autoFirst: true,
          guess: () async => TraceMode.sketch,
          sketchStyle: SketchStyle.line,
          process: (m, s) async {
            calls.add(m);
            return _result(label: m == TraceMode.sketch ? '线稿' : '临摹');
          },
          onPlace: (_) {},
          onClose: () {}));
    expect(calls, [TraceMode.sketch]);

    await tester.tap(find.text('临摹'));
    await tester.pumpAndSettle();

    expect(calls, [TraceMode.sketch, TraceMode.lineArt]);
    expect(find.textContaining('已自动选为'), findsNothing);
    expect(find.textContaining('临摹：照着原图的线条描'), findsOneWidget);
    expect(find.byKey(const Key('trace-style-line')), findsNothing);
  });

  testWidgets('手动档位点「自动」会重新判定；自动档换线稿风格不重新判定', (tester) async {
    var guessed = 0;
    final calls = <(TraceMode, SketchStyle)>[];
    await _pump(
        tester,
        TraceSheet(
          imageBytes: _png1x1,
          initialMode: TraceMode.lineArt,
          guess: () async {
            guessed++;
            return TraceMode.sketch;
          },
          sketchStyle: SketchStyle.line,
          process: (m, s) async {
            calls.add((m, s));
            return _result(
                label: m != TraceMode.sketch
                    ? '临摹'
                    : (s == SketchStyle.tone ? '素描' : '线稿'));
          },
          onPlace: (_) {},
          onClose: () {}));
    expect(calls, [(TraceMode.lineArt, SketchStyle.line)]);
    expect(find.textContaining('已自动选为'), findsNothing);

    await tester.tap(find.byKey(const Key('trace-mode-auto')));
    await tester.pumpAndSettle();
    expect(guessed, 1);
    expect(calls, [
      (TraceMode.lineArt, SketchStyle.line),
      (TraceMode.sketch, SketchStyle.line),
    ]);
    expect(find.textContaining('已自动选为「线稿 · 线条」'), findsOneWidget);

    await tester.tap(find.byKey(const Key('trace-style-tone')));
    await tester.pumpAndSettle();
    expect(guessed, 1, reason: '换风格不重新判定档位');
    expect(calls.last, (TraceMode.sketch, SketchStyle.tone));
    expect(find.textContaining('已自动选为「线稿 · 素描」'), findsOneWidget);
  });

  testWidgets('自动档：判定中提示「正在识别图片…」，判定为誊写后显示结果', (tester) async {
    final gate = Completer<TraceMode>();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final calls = <TraceMode>[];
    await tester.pumpWidget(CupertinoApp(
        home: TraceSheet(
      imageBytes: _png1x1,
      initialMode: TraceMode.lineArt,
      autoFirst: true,
      guess: () => gate.future,
      process: (m, s) async {
        calls.add(m);
        return _result(label: m == TraceMode.transcribe ? '誊写' : '临摹');
      },
      onPlace: (_) {},
      onClose: () {},
    )));
    await tester.pump();

    expect(find.text('正在识别图片…'), findsOneWidget);
    expect(calls, isEmpty);

    gate.complete(TraceMode.transcribe);
    await tester.pumpAndSettle();

    expect(calls, [TraceMode.transcribe]);
    expect(find.textContaining('已自动选为「誊写」'), findsOneWidget);
    expect(find.text('誊写 · 2 笔'), findsOneWidget);
  });

  testWidgets('没有判定能力（guess 为空）时没有「自动」按钮', (tester) async {
    await _pump(
        tester,
        TraceSheet(
          imageBytes: _png1x1,
          initialMode: TraceMode.lineArt,
          process: (_, __) async => _result(),
          onPlace: (_) {},
          onClose: () {},
        ));
    expect(find.byKey(const Key('trace-mode-auto')), findsNothing);
    expect(find.text('自动'), findsNothing);
  });

  testWidgets('大号字体（2.0×）：描摹面板不溢出且可滚到放置按钮', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pump(
        tester,
        TraceSheet(
          imageBytes: _png1x1,
          initialMode: TraceMode.sketch,
          process: (_, __) async => _result(),
          onPlace: (_) {},
          onClose: () {},
          guess: () async => TraceMode.sketch,
        ));
    expect(find.text('线条'), findsOneWidget);
    expect(find.text('素描'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.drag(
        find.byType(SingleChildScrollView).first, const Offset(0, -260));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('trace-place')));
    await tester.pumpAndSettle();
    expect(find.text('放到当前板'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
