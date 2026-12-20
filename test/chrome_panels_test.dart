// 主画布的底部面板走 chrome 抽象层的 showChromeSheet。
// veneer 后端在宿主 VM 上是 Flutter 复刻（NativeSheetRoute）：面板在 sheet 里渲染、
// 交互可用、点完自己能关。真 UIKit 的面板要靠真机验证。
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalMaterialLocalizations, GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:veneer/veneer.dart';
import 'package:chalkboard_mvp/ai/ai_config.dart';
import 'package:chalkboard_mvp/ai/stroke_library.dart';
import 'package:chalkboard_mvp/trace/svg_to_strokes.dart';
import 'package:chalkboard_mvp/trace/trace_mode.dart';
import 'package:chalkboard_mvp/ui/board_page.dart';
import 'package:chalkboard_mvp/ui/chrome/chrome.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/pages/trace_sheet.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';

final _png1x1 = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');

SvgTraceResult _result() => SvgTraceResult(
      [
        for (var i = 0; i < 2; i++)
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
      2,
      modeLabel: '临摹',
    );

Future<void> _pumpVeneer(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  ChromeDebug.backendOverride = ChromeBackend.veneer;
  addTearDown(() => ChromeDebug.backendOverride = null);
  await tester.pumpWidget(ChromeRoot(
    child: CupertinoApp(
      localizationsDelegates: [
        GlobalCupertinoLocalizations.delegate,
        ...chromeExtraLocalizationsDelegates(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: home,
    ),
  ));
  await tester.pump();
}

Future<void> _pumpHome(WidgetTester tester) async {
  // 模式会持久化；每个用例从板组开始。
  saveStudioMode(StudioMode.paged);
  await _pumpVeneer(tester, const ChalkboardHome());
  // 启动后有一个 600ms 的 web 自动化延时；先让它跑完，避免收尾时报 pending timer。
  await tester.pump(const Duration(milliseconds: 700));
}

/// 面板内容必须落在 veneer 复刻的面板路由里（不是 Cupertino 的 modal popup）。
void _expectInSheet(WidgetTester tester, Finder content) {
  expect(
      ModalRoute.of(tester.element(content)), isA<NativeSheetRoute<dynamic>>());
}

/// 面板自己不再画抓手（sheet 已经画了）：只剩零高度。
void _expectNoOwnGrabber(WidgetTester tester) {
  expect(tester.getSize(find.byType(ChromeSheetGrabber)).height, 0);
}

void main() {
  testWidgets('粉笔编辑器：sheet 里渲染，换色保存后关闭', (tester) async {
    await _pumpHome(tester);
    await tester.tap(find.byKey(const Key('dock-chalk')));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const ValueKey('chalk-1')));
    await tester.pumpAndSettle();

    _expectInSheet(tester, find.byKey(const Key('chalk-derived-name')));
    _expectNoOwnGrabber(tester);

    await tester.tap(find.byKey(const ValueKey('chalk-swatch-5')));
    await tester.pump();
    expect(find.text('浅橙 · 50 档'), findsWidgets);
    await tester.tap(find.byKey(const Key('chalk-close')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chalk-derived-name')), findsNothing);
  });

  testWidgets('黑板与模式：sheet 里渲染，切到无限画布后关闭', (tester) async {
    await _pumpHome(tester);
    await tester.tap(find.textContaining('第 1 块'));
    await tester.pumpAndSettle();

    _expectInSheet(tester, find.text('黑板与模式'));
    expect(find.text('板组'), findsOneWidget);

    await tester.tap(find.text('无限画布').first);
    await tester.pumpAndSettle();

    expect(find.text('黑板与模式'), findsNothing);
    expect(find.textContaining('无限画布'), findsWidgets);
  });

  testWidgets('画一张：sheet 里渲染，画到当前板后关闭', (tester) async {
    await _pumpHome(tester);
    BoardPage board() => tester.widget<BoardPage>(find.byType(BoardPage).first);
    final before = board().engine.doc.strokes.length;

    await tester.tap(find.byIcon(CupertinoIcons.ellipsis));
    await tester.pumpAndSettle();
    await tester.tap(find.text('画一张涂鸦'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    _expectInSheet(tester, find.byKey(const Key('doodle-draw')));
    // 单一档位 = 整屏高：面板必须铺满 sheet，而不是按内容收缩。
    expect(tester.getSize(find.byType(ChromeSheetSurface)).height, 844,
        reason: '面板要填满 sheet 的高度');
    await tester.tap(find.byKey(const Key('doodle-draw')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(board().engine.doc.strokes.length, greaterThan(before));
    expect(find.byKey(const Key('doodle-draw')), findsNothing);
    // 让状态提示定时器走完，避免测试收尾报 pending timer。
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('让 AI 接过画笔：sheet 里渲染，提交后关闭', (tester) async {
    // 必然连不上的端点：验证失败链只落本地。
    AiConfig.save(const AiConfig(
        endpoint: 'http://127.0.0.1:9/v1', apiKey: '', model: 'm'));
    await _pumpHome(tester);
    BoardPage board() => tester.widget<BoardPage>(find.byType(BoardPage).first);
    final before = board().engine.doc.strokes.length;

    await tester.tap(find.byKey(const Key('ai-fab')));
    await tester.pumpAndSettle();

    _expectInSheet(tester, find.byKey(const Key('intent-input')));
    // 键盘弹出：面板自己抬到键盘上方（sheet 同时升到最大档位）。
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const Key('intent-input'))).bottom,
        lessThanOrEqualTo(844 - 320));

    await tester.enterText(find.byKey(const Key('intent-input')), '房子');
    await tester.pump();
    await tester.tap(find.byKey(const Key('intent-mode-edit')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('intent-primary-交给 AI')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('intent-input')), findsNothing);
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (board().engine.doc.strokes.length > before) break;
    }
    expect(board().engine.doc.strokes.length, greaterThan(before));
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('照片描摹：sheet 里渲染，放置后关闭', (tester) async {
    // 描摹 sheet 的入口是系统图片选择（平台通道），这里按 home.dart 的写法
    // 用同样的档位直接打开同一个面板。
    SvgTraceResult? placed;
    await _pumpVeneer(
      tester,
      Builder(
        builder: (ctx) => CupertinoButton(
          onPressed: () => showChromeSheet<void>(
            ctx,
            detents: const [0.7, 1.0],
            builder: (sheetCtx) => TraceSheet(
              imageBytes: _png1x1,
              initialMode: TraceMode.lineArt,
              process: (_) async => _result(),
              onPlace: (r) {
                placed = r;
                Navigator.of(sheetCtx).pop();
              },
              onClose: () => Navigator.of(sheetCtx).pop(),
            ),
          ),
          child: const Text('go'),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    _expectInSheet(tester, find.text('照片变成粉笔画'));
    expect(find.text('临摹 · 2 笔'), findsOneWidget);

    await tester.tap(find.text('放到当前板'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(placed, isNotNull);
    expect(placed!.strokes.length, 2);
    expect(find.text('照片变成粉笔画'), findsNothing);
  });
}
