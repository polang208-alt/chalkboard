// 原生面板自己的 app：payload 里的 `sheet` 决定画哪个面板，面板的动作按约定的
// 请求名发回主 app。宿主 VM 上没有独立的面板引擎，[buildChromeSheetPanel] 直接
// 在测试里搭出来，请求由测试装的主 app 处理函数接住。
import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show StandardMessageCodec;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalMaterialLocalizations, GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:veneer/veneer.dart';
import 'package:chalkboard_mvp/ai/stroke_library.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/storage/board_codec.dart';
import 'package:chalkboard_mvp/ui/chalk_presets.dart';
import 'package:chalkboard_mvp/ui/chalk_theme.dart';
import 'package:chalkboard_mvp/ui/chrome/chrome.dart';
import 'package:chalkboard_mvp/ui/pages/board_sheet.dart';
import 'package:chalkboard_mvp/ui/pages/intent_sheet.dart';
import 'package:chalkboard_mvp/ui/pages/trace_sheet.dart';
import 'package:chalkboard_mvp/ui/sheets/sheet_app.dart';
import 'package:chalkboard_mvp/trace/trace_mode.dart';

final _png1x1 = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');

const _style = StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7);

void main() {
  late List<(String, Object?)> requests;
  Object? reply;

  setUp(() {
    requests = [];
    reply = null;
    ChromeDebug.backendOverride = ChromeBackend.veneer;
    NativeSheet.setRequestHandler((name, args) async {
      requests.add((name, args));
      return reply;
    });
  });

  tearDown(() {
    ChromeDebug.backendOverride = null;
    NativeSheet.setRequestHandler(null);
  });

  Future<void> pumpPanel(
      WidgetTester tester, Map<String, Object?> payload) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(CupertinoApp(
      localizationsDelegates: [
        GlobalCupertinoLocalizations.delegate,
        ...chromeExtraLocalizationsDelegates(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: Builder(builder: (ctx) => buildChromeSheetPanel(ctx, payload)),
    ));
    await tester.pump();
  }

  testWidgets('让 AI 接过画笔：提交发回主 app', (tester) async {
    await pumpPanel(tester, {
      'sheet': 'intent',
      'modelReady': true,
      'modelHost': 'example.com',
      'initialText': '',
    });
    await tester.enterText(find.byKey(const Key('intent-input')), '画一座房子');
    await tester.pump();
    await tester.tap(find.byKey(const Key('intent-send')));
    await tester.pump();

    expect(requests.single.$1, 'intent.submit');
    expect(requests.single.$2, {
      'text': '画一座房子',
      'mode': 'draw',
      'explicit': false,
      'needsBoard': true,
    });
  });

  testWidgets('AI 对话：多行输入，回车换行不发送', (tester) async {
    await pumpPanel(tester, {
      'sheet': 'intent',
      'modelReady': true,
      'modelHost': 'example.com',
    });
    final input = find.byKey(const Key('intent-input'));
    final oneLine = tester.getSize(input).height;
    await tester.enterText(input, '画一只猫\n旁边再画一朵花');
    await tester.pump();
    // 输入框随文字长高；换行不会误发送。
    expect(tester.getSize(input).height, greaterThan(oneLine));
    expect(requests, isEmpty);

    await tester.tap(find.byKey(const Key('intent-send')));
    await tester.pump();
    expect(requests.single.$1, 'intent.submit');
    final args = requests.single.$2! as Map;
    expect(args['text'], '画一只猫\n旁边再画一朵花');
    expect(args['mode'], 'draw');
  });

  testWidgets('画一张：落笔与「让 AI 排场景」都发回主 app', (tester) async {
    await pumpPanel(tester, {'sheet': 'doodle', 'aiAvailable': true});
    expect(find.text('画一张'), findsOneWidget);

    await tester.tap(find.byKey(const Key('doodle-draw')));
    await tester.pump();
    final draw = requests.single;
    expect(draw.$1, 'doodle.draw');
    expect((draw.$2! as Map)['text'], '猫');
    expect((draw.$2! as Map)['replace'], false);

    await tester.tap(find.byKey(const Key('doodle-ask-ai')));
    await tester.pump();
    expect(requests.last.$1, 'doodle.askAi');
  });

  testWidgets('画一张：「换一张」之后主按钮只是「完成」，不再追加一张', (tester) async {
    await pumpPanel(tester, {'sheet': 'doodle', 'aiAvailable': false});

    await tester.tap(find.byKey(const Key('doodle-reroll')));
    await tester.pump();
    expect(requests.single.$1, 'doodle.draw');
    expect((requests.single.$2! as Map)['replace'], true);
    expect(find.text('完成'), findsOneWidget);

    // 「完成」只收起面板：不再发一次 doodle.draw（否则板上会叠两张）。
    await tester.tap(find.byKey(const Key('doodle-draw')));
    await tester.pump();
    expect(requests, hasLength(1));
  });

  testWidgets('粉笔编辑：保存发回改过的预设', (tester) async {
    await pumpPanel(tester, {
      'sheet': 'chalkEdit',
      'preset': const ChalkPreset(color: ChalkColors.cream, grade: 50).toJson(),
      'isNew': false,
      'canDelete': true,
      'canReset': true,
    });
    expect(find.text('编辑粉笔'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('chalk-swatch-5')));
    await tester.pump();
    // 自动保存防抖 350ms。
    await tester.pump(const Duration(milliseconds: 400));

    expect(requests.single.$1, 'chalkEdit.save');
    final saved = ChalkPreset.fromJson((requests.single.$2! as Map)['preset']);
    expect(saved!.color, kChalkSwatches[5]);
    expect(saved.grade, 50);
  });

  testWidgets('板与模式：板面从 payload 还原，切模式发回主 app', (tester) async {
    final doc = BoardDocument()
      ..restoreStrokes([
        Stroke(_style, const [
          StrokePoint(Offset(0, 0), 0.5),
          StrokePoint(Offset(40, 40), 0.5),
        ], true),
      ]);
    await pumpPanel(tester, {
      'sheet': 'board',
      'mode': 'paged',
      'page': 0,
      'boardCount': 1,
      'zoomPercent': 100,
      'boards': [encodeBoardForSheet(doc)],
    });
    expect(find.text('板与模式'), findsOneWidget);
    final sheet = tester.widget<BoardSheet>(find.byType(BoardSheet));
    expect(sheet.docs.single.strokes.single.points.length, 2);

    await tester.tap(find.text('无限画布').first);
    await tester.pump();
    expect(requests.single.$1, 'board.mode');
    expect((requests.single.$2! as Map)['mode'], 'infinite');
  });

  testWidgets('板与模式：payload 过了标准消息编解码也能还原板面', (tester) async {
    final doc = BoardDocument()
      ..restoreStrokes([
        Stroke(_style, const [
          StrokePoint(Offset(0, 0), 0.5),
          StrokePoint(Offset(40, 40), 0.5),
        ], true),
      ]);
    // 原生面板拿到的 payload 是标准消息编解码解出来的：每一层都是 Map<Object?, Object?>。
    const codec = StandardMessageCodec();
    final decoded = codec.decodeMessage(codec.encodeMessage({
      'sheet': 'board',
      'mode': 'paged',
      'page': 0,
      'boardCount': 1,
      'zoomPercent': 100,
      'boards': [encodeBoardForSheet(doc)],
    }))! as Map<Object?, Object?>;

    await pumpPanel(tester, decoded.cast<String, Object?>());
    expect(find.text('板与模式'), findsOneWidget);
    final sheet = tester.widget<BoardSheet>(find.byType(BoardSheet));
    expect(sheet.docs.single.strokes.single.points.length, 2);
  });

  testWidgets('照片描摹：payload mode=transcribe 时初始为誊写', (tester) async {
    reply = {
      'ok': true,
      'token': 1,
      'strokes': encodeTraceStrokes(const []),
      'modeLabel': '誊写模式',
      'emptyHint': null,
    };
    await pumpPanel(tester, {
      'sheet': 'trace',
      'image': _png1x1,
      'mode': 'transcribe',
    });
    await tester.pump();
    final sheet = tester.widget<TraceSheet>(find.byType(TraceSheet));
    expect(sheet.initialMode, TraceMode.transcribe);
    expect((requests.first.$2 as Map)['mode'], 'transcribe');
  });

  testWidgets('照片描摹：识别请求换回预览，放置凭 token 发回主 app', (tester) async {
    reply = {
      'ok': true,
      'token': 7,
      'strokes': encodeTraceStrokes(const [
        AiStrokeSpec(color: ui.Color(0xFFF6F1E4), size: 5, points: [
          Offset(0, 0),
          Offset(10, 10),
          Offset(20, 0),
        ]),
      ]),
      'modeLabel': '临摹',
      'emptyHint': null,
    };
    await pumpPanel(tester, {
      'sheet': 'trace',
      'image': _png1x1,
      'mode': 'lineArt',
    });
    await tester.pump();

    expect(requests.single.$1, 'trace.process');
    expect((requests.single.$2! as Map)['mode'], 'lineArt');
    expect(find.text('临摹 · 1 笔'), findsOneWidget);

    await tester.tap(find.byKey(const Key('trace-place')));
    await tester.pump();
    expect(requests.last.$1, 'trace.place');
    expect((requests.last.$2! as Map)['token'], 7);
  });

  testWidgets('照片描摹：payload auto=true 时先问自动判定，再按判定的档位生成', (tester) async {
    NativeSheet.setRequestHandler((name, args) async {
      requests.add((name, args));
      if (name == 'trace.guess') return {'ok': true, 'mode': 'sketch'};
      return {
        'ok': true,
        'token': 3,
        'strokes': encodeTraceStrokes(const []),
        'modeLabel': '线稿',
        'emptyHint': null,
      };
    });
    await pumpPanel(tester, {
      'sheet': 'trace',
      'image': _png1x1,
      'mode': 'lineArt',
      'auto': true,
    });
    await tester.pump();
    await tester.pump();

    final sheet = tester.widget<TraceSheet>(find.byType(TraceSheet));
    expect(sheet.autoFirst, isTrue);
    expect(sheet.guess, isNotNull);
    expect(requests.map((r) => r.$1).toList(), ['trace.guess', 'trace.process']);
    expect((requests.last.$2! as Map)['mode'], 'sketch');
    expect(find.textContaining('已自动选为「线稿 · 线条」'), findsOneWidget);
  });

  testWidgets('照片描摹：payload 没有 auto 时停在显式档位，不问自动判定', (tester) async {
    reply = {
      'ok': true,
      'token': 1,
      'strokes': encodeTraceStrokes(const []),
      'modeLabel': '临摹',
      'emptyHint': null,
    };
    await pumpPanel(tester, {
      'sheet': 'trace',
      'image': _png1x1,
      'mode': 'lineArt',
    });
    await tester.pump();

    final sheet = tester.widget<TraceSheet>(find.byType(TraceSheet));
    expect(sheet.autoFirst, isFalse);
    expect(requests.single.$1, 'trace.process');
    expect(find.textContaining('已自动选为'), findsNothing);
  });

  // 面板 app 的等待逻辑：预热不计时、上屏后再要一次数据、迟到的数据能恢复。
  group('原生面板的等待', () {
    const intent = {
      'sheet': 'intent',
      'modelReady': false,
      'modelHost': null,
      'initialText': '',
    };

    Future<void> pumpSheetApp(
      WidgetTester tester, {
      required Future<Object?> Function() payload,
      required ValueNotifier<bool> shown,
    }) async {
      // 面板会在 initState 里装全局 ErrorWidget.builder，测试结束要还原。
      final previousErrorBuilder = ErrorWidget.builder;
      addTearDown(() => ErrorWidget.builder = previousErrorBuilder);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ChromeSheetApp(payload: payload, shown: shown));
      await tester.pump();
    }

    testWidgets('预热不计时；上屏后再要一次数据', (tester) async {
      final shown = ValueNotifier(false);
      addTearDown(shown.dispose);
      var calls = 0;
      await pumpSheetApp(tester, shown: shown, payload: () async {
        calls++;
        // 预热时主 app 还没把面板交出去：原生把挂着的请求答成 null。
        return calls == 1 ? null : intent;
      });

      // 预热阶段等多久都不该报错，也不该把 null 当成「数据不是键值对」。
      await tester.pump(const Duration(seconds: 5));
      expect(find.textContaining('没有收到主 app'), findsNothing);
      expect(find.textContaining('不是键值对'), findsNothing);

      // 上屏后再要一次：这次原生直接回 payload。
      shown.value = true;
      await tester.pump();
      await tester.pump();
      expect(calls, greaterThanOrEqualTo(2));
      expect(find.byType(IntentSheet), findsOneWidget);
    });

    testWidgets('上屏 3 秒仍没有数据才提示', (tester) async {
      final shown = ValueNotifier(false);
      addTearDown(shown.dispose);
      await pumpSheetApp(tester, shown: shown, payload: () async => null);

      shown.value = true;
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(find.textContaining('没有收到主 app'), findsOneWidget);
      expect(find.textContaining('不是键值对'), findsNothing);
    });

    testWidgets('迟到的数据能恢复', (tester) async {
      final shown = ValueNotifier(false);
      addTearDown(shown.dispose);
      final first = Completer<Object?>();
      var calls = 0;
      await pumpSheetApp(tester, shown: shown, payload: () {
        calls++;
        return calls == 1 ? first.future : Future.value(null);
      });

      shown.value = true;
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(find.textContaining('没有收到主 app'), findsOneWidget);

      // 挂着的那个请求迟到答回真数据：失败页要撤掉。
      first.complete(intent);
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('没有收到主 app'), findsNothing);
      expect(find.byType(IntentSheet), findsOneWidget);
    });

    testWidgets('英文系统语言下面板引擎回落到简体中文', (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      final shown = ValueNotifier(false);
      addTearDown(shown.dispose);
      await pumpSheetApp(tester, shown: shown, payload: () async => intent);
      shown.value = true;
      await tester.pump();
      await tester.pump();

      final context = tester.element(find.byType(IntentSheet));
      expect(Localizations.localeOf(context), const Locale('zh', 'CN'));
    });

    testWidgets('大号字体（2.0×）AI 面板不溢出', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final shown = ValueNotifier(false);
      addTearDown(shown.dispose);
      await pumpSheetApp(tester, shown: shown, payload: () async => {
            'sheet': 'intent',
            'modelReady': true,
            'modelHost': 'example.com',
            'initialText': '',
          });
      shown.value = true;
      await tester.pump();
      await tester.pump();
      expect(find.byType(IntentSheet), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.enterText(
          find.byKey(const Key('intent-input')), '画一只猫');
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('intent-send')), findsOneWidget);
    });
  });

  test('板面缩略数据：笔画数与每笔点数有上限，首尾点保留', () {
    final doc = BoardDocument()
      ..restoreStrokes([
        for (var i = 0; i < 5; i++)
          Stroke(_style, [
            for (var j = 0; j < 20; j++)
              StrokePoint(Offset(j.toDouble(), i.toDouble()), 0.5),
          ], true),
      ]);
    final strokes = BoardCodec.docFromJson(
        encodeBoardForSheet(doc, maxStrokes: 3, maxPoints: 4));

    expect(strokes.length, 3);
    expect(strokes.first.points.map((p) => p.pos),
        const [Offset(0, 0), Offset(6, 0), Offset(13, 0), Offset(19, 0)]);
    // 板面本身的笔画没有被改写。
    expect(doc.strokes.first.points.length, 20);
  });
}
