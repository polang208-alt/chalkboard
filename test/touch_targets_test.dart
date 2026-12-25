import 'dart:convert';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_board_mode.dart';
import 'package:chalkboard_mvp/ai/stroke_library.dart';
import 'package:chalkboard_mvp/trace/sketch_edges.dart' show SketchStyle;
import 'package:chalkboard_mvp/trace/svg_to_strokes.dart';
import 'package:chalkboard_mvp/trace/trace_mode.dart';
import 'package:chalkboard_mvp/ui/pages/intent_sheet.dart';
import 'package:chalkboard_mvp/ui/pages/trace_sheet.dart';

final _png1x1 = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');

SvgTraceResult _result() => SvgTraceResult(
      const [
        AiStrokeSpec(
          color: ui.Color(0xFFF6F1E4),
          size: 5,
          points: [ui.Offset(0, 0), ui.Offset(5, 10), ui.Offset(10, 20)],
        ),
      ],
      ui.Rect.zero,
      1,
      modeLabel: '线稿',
    );

void main() {
  testWidgets('描摹：线稿风格按钮命中区 ≥44pt，点边缘也切换', (tester) async {
    final calls = <(TraceMode, SketchStyle)>[];
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(CupertinoApp(
      home: TraceSheet(
        imageBytes: _png1x1,
        initialMode: TraceMode.sketch,
        sketchStyle: SketchStyle.line,
        process: (m, s) async {
          calls.add((m, s));
          return _result();
        },
        onPlace: (_) {},
        onClose: () {},
      ),
    ));
    await tester.pumpAndSettle();

    final tone = find.byKey(const Key('trace-style-tone'));
    final size = tester.getSize(tone);
    expect(size.height, greaterThanOrEqualTo(44));
    expect(size.width, greaterThanOrEqualTo(44));

    final rect = tester.getRect(tone);
    await tester.tapAt(Offset(rect.right - 4, rect.center.dy));
    await tester.pumpAndSettle();
    expect(calls.last.$2, SketchStyle.tone);
  });

  testWidgets('AI 对话：类型分段与发送钮命中区 ≥44pt，点边缘生效且选中态进读屏',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    String? submittedText;
    AiBoardMode? submittedMode;
    var closed = 0;
    await tester.pumpWidget(CupertinoApp(
      home: IntentSheet(
        modelReady: true,
        modelHost: 'example.test',
        initialText: '画一只猫',
        onSubmit: (text, mode,
            {required bool explicit, required bool needsBoard}) async {
          submittedText = text;
          submittedMode = mode;
        },
        onClose: () => closed++,
      ),
    ));
    await tester.pumpAndSettle();

    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('自动，已选中，当前识别为画图'), findsOneWidget);

    final edit = find.byKey(const Key('intent-mode-edit'));
    expect(tester.getSize(edit).height, greaterThanOrEqualTo(44));
    final editRect = tester.getRect(edit);
    await tester.tapAt(editRect.topLeft + const Offset(2, 2));
    await tester.pump();
    expect(find.textContaining('当前板｜'), findsOneWidget);
    expect(find.bySemanticsLabel('当前板，已选中'), findsOneWidget);
    semantics.dispose();

    final send = find.byKey(const Key('intent-send'));
    final sendSize = tester.getSize(send);
    expect(sendSize.width, greaterThanOrEqualTo(44));
    expect(sendSize.height, greaterThanOrEqualTo(44));
    final sendRect = tester.getRect(send);
    await tester.tapAt(sendRect.bottomRight - const Offset(2, 2));
    await tester.pumpAndSettle();

    expect(submittedText, '画一只猫');
    expect(submittedMode, AiBoardMode.edit);
    expect(closed, 1);
  });
}
