import 'dart:async' show unawaited;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalMaterialLocalizations, GlobalWidgetsLocalizations;

import '../../ai/stroke_library.dart' show AiStrokeSpec;
import '../../document/board_document.dart';
import '../../engine/stroke.dart';
import '../../storage/board_codec.dart';
import '../../trace/svg_to_strokes.dart';
import '../../trace/trace_mode.dart';
import '../chalk_presets.dart';
import '../chrome/chrome.dart';
import '../pages/board_sheet.dart';
import '../pages/chalk_edit_sheet.dart';
import '../pages/doodle_sheet.dart';
import '../pages/intent_sheet.dart';
import '../pages/trace_sheet.dart';
import '../studio_mode.dart';

/// 原生底部面板的入口名：主 app 用它打开面板、预热面板引擎。
///
/// 所有面板共用这一个入口。原生面板各跑在自己的引擎里，引擎要预热才不用等它启动；
/// 共用一个入口就只需要预热一个引擎，打开哪个面板由 payload 里的 `sheet` 决定。
const chromeSheetEntrypoint = 'chromeSheet';

/// 原生面板的 app。原生面板跑在自己的引擎里（veneer 的 UIKit sheet），
/// 和主 app 不共享状态：数据从 [chromeSheetPayload] 拿，动作通过
/// [chromeSheetRequest] 发回主 app。
class ChromeSheetApp extends StatefulWidget {
  const ChromeSheetApp({super.key});

  @override
  State<ChromeSheetApp> createState() => _ChromeSheetAppState();
}

class _ChromeSheetAppState extends State<ChromeSheetApp> {
  Map<String, Object?>? _payload;
  Widget? _panel;

  @override
  void initState() {
    super.initState();
    chromeSheetPayload().then((p) {
      if (!mounted) return;
      setState(() => _payload = p is Map ? p.cast<String, Object?>() : const {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final payload = _payload;
    if (payload == null) return const SizedBox.shrink();
    return CupertinoApp(
      debugShowCheckedModeBanner: false,
      // 与 main.dart 的主题一致。
      theme: const CupertinoThemeData(
        brightness: Brightness.dark,
        primaryColor: Color(0xFFEBD65A),
        scaffoldBackgroundColor: Color(0xFF1B2620),
        barBackgroundColor: Color(0xF01B2620),
      ),
      localizationsDelegates: [
        GlobalCupertinoLocalizations.delegate,
        ...chromeExtraLocalizationsDelegates(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      home: Builder(builder: (ctx) {
        // 面板只建一次：之后键盘、旋转带来的重建不用再解一遍 payload。
        _panel ??= buildChromeSheetPanel(ctx, payload);
        // chromeSheetContent：让面板高度跟着内容走（主 app 打开时传了 sizeToContent）。
        return chromeSheetContent(
          // 面板自己的引擎里，视图高度就是面板高度；面板按视图高度限高，
          // 贴着内容高度时会越缩越小——这里把尺寸换成整屏。
          MediaQuery(
            data: MediaQuery.of(ctx).copyWith(size: _screenSize(ctx)),
            child: _panel!,
          ),
        );
      }),
    );
  }
}

/// 按 payload 里的 `sheet` 画对应的面板，并把它接回主 app。
Widget buildChromeSheetPanel(BuildContext context, Map<String, Object?> payload) {
  // 发请求但不等回执：这些动作之后面板就关了，回执来不来都无所谓。
  void send(String name, [Object? args]) =>
      unawaited(chromeSheetRequest(name, args).catchError((Object _) => null));
  void close() => chromeSheetClose(context);

  switch (payload['sheet']) {
    case 'intent':
      return IntentSheet(
        modelReady: payload['modelReady'] as bool? ?? false,
        modelHost: payload['modelHost'] as String?,
        initialText: payload['initialText'] as String? ?? '',
        onSubmit: (q) => send('intent.submit', {'text': q}),
        onClose: close,
        onOpenSettings: () async {
          // 先让主 app 打开设置页，再关掉自己（请求要趁面板还开着发出去）。
          await chromeSheetRequest('intent.openSettings');
          if (context.mounted) await chromeSheetClose(context);
        },
      );

    case 'doodle':
      return DoodleSheet(
        onDraw: (q, roll, {required replace}) async =>
            send('doodle.draw', {'text': q, 'roll': roll, 'replace': replace}),
        onClose: close,
        onAskAi: payload['aiAvailable'] == true
            ? () {
                send('doodle.askAi');
                close();
              }
            : null,
      );

    case 'chalkEdit':
      final canDelete = payload['canDelete'] == true;
      return ChalkEditSheet(
        initial: ChalkPreset.fromJson(payload['preset']) ??
            kDefaultChalkPresets.first,
        isNew: payload['isNew'] == true,
        canDelete: canDelete,
        onSave: (p) => send('chalkEdit.save', {'preset': p.toJson()}),
        onDelete: canDelete ? () => send('chalkEdit.delete') : null,
        onResetDefaults:
            payload['canReset'] == true ? () => send('chalkEdit.reset') : null,
        onClose: close,
      );

    case 'board':
      final boards = payload['boards'] as List? ?? const [];
      return BoardSheet(
        mode: StudioMode.values.firstWhere((m) => m.name == payload['mode'],
            orElse: () => StudioMode.paged),
        page: payload['page'] as int? ?? 0,
        boardCount: payload['boardCount'] as int? ?? boards.length,
        docs: [
          for (final b in boards)
            BoardDocument()
              ..restoreStrokes(BoardCodec.docFromJson(_jsonMap(b))),
        ],
        zoomPercent: payload['zoomPercent'] as int? ?? 100,
        onClose: close,
        onMode: (m) {
          send('board.mode', {'mode': m.name});
          close();
        },
        onJumpBoard: (i) {
          send('board.jump', {'index': i});
          close();
        },
        onAddBoard: () {
          send('board.add');
          close();
        },
        onZoomFit: () {
          send('board.zoomFit');
          close();
        },
      );

    case 'trace':
      // 放置时凭它让主 app 用原结果落笔（面板手里的只是预览数据）。
      var token = -1;
      return TraceSheet(
        imageBytes: payload['image'] as Uint8List,
        initialMode: TraceMode.values.firstWhere(
            (m) => m.name == payload['mode'],
            orElse: () => TraceMode.lineArt),
        process: (mode) async {
          final raw = await chromeSheetRequest('trace.process', {'mode': mode.name});
          final reply = raw is Map ? raw : const {};
          if (reply['ok'] != true) throw reply['error'] ?? '描摹失败';
          token = reply['token'] as int;
          return SvgTraceResult(
            [for (final s in reply['strokes'] as List? ?? const []) _strokeSpec(s as Map)],
            ui.Rect.zero,
            0,
            modeLabel: reply['modeLabel'] as String? ?? '',
            emptyHint: reply['emptyHint'] as String?,
          );
        },
        onPlace: (_) {
          if (token >= 0) send('trace.place', {'token': token});
          close();
        },
        onClose: close,
      );
  }
  return const SizedBox.shrink();
}

/// 一块板给面板的缩略数据（[BoardCodec] 的 JSON 口径，标准消息编解码能带走）。
///
/// 带上限：面板只画 74pt 高的小图，板面再满也不会把跨引擎的消息撑大。
Map<String, dynamic> encodeBoardForSheet(BoardDocument doc,
    {int maxStrokes = 800, int maxPoints = 64}) {
  return BoardCodec.docToJson([
    for (final s in doc.strokes.take(maxStrokes))
      if (s.points.length <= maxPoints)
        s
      else
        Stroke(s.style, _thin(s.points, maxPoints), s.simulatedPressure,
            author: s.author, id: s.id),
  ]);
}

/// 描摹结果给面板的预览数据：面板只画预览，放置时凭 token 让主 app 用原结果落笔。
List<Map<String, Object?>> encodeTraceStrokes(List<AiStrokeSpec> strokes) => [
      for (final s in strokes)
        {
          'c': s.color.toARGB32(),
          'w': s.size,
          'pts': <double>[for (final p in s.points) ...[p.dx, p.dy]],
        },
    ];

/// 等距抽稀到 [n] 个点（保留首尾）。
List<StrokePoint> _thin(List<StrokePoint> pts, int n) {
  final step = (pts.length - 1) / (n - 1);
  return [for (var i = 0; i < n; i++) pts[(i * step).round()]];
}

/// 标准消息编解码解出来的 Map 是 `Map<Object?, Object?>`；[BoardCodec] 要 `Map<String, dynamic>`。
Map<String, dynamic> _jsonMap(Object? raw) => raw is Map
    ? raw.map((k, v) => MapEntry(k.toString(), v is Map ? _jsonMap(v) : v))
    : const {};

AiStrokeSpec _strokeSpec(Map raw) {
  final pts = (raw['pts'] as List).cast<num>();
  return AiStrokeSpec(
    color: ui.Color((raw['c'] as num).toInt()),
    size: (raw['w'] as num).toDouble(),
    points: [
      for (var i = 0; i + 1 < pts.length; i += 2)
        ui.Offset(pts[i].toDouble(), pts[i + 1].toDouble()),
    ],
  );
}

/// 整屏的逻辑尺寸（面板引擎的视图只是面板自己那一块）。
Size _screenSize(BuildContext context) {
  final display = View.of(context).display;
  return Size(display.size.width / display.devicePixelRatio,
      display.size.height / display.devicePixelRatio);
}
