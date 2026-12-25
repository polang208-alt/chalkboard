import 'dart:async' show Timer, unawaited;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, visibleForTesting;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalMaterialLocalizations, GlobalWidgetsLocalizations;

import '../../ai/ai_board_mode.dart';
import '../../ai/stroke_library.dart' show AiStrokeSpec;
import '../../document/board_document.dart';
import '../../engine/stroke.dart';
import '../../storage/board_codec.dart';
import '../../trace/ocr_language.dart';
import '../../trace/sketch_edges.dart' show SketchStyle;
import '../../trace/svg_to_strokes.dart';
import '../../trace/trace_mode.dart';
import '../appearance.dart';
import '../app_palette.dart';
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

/// 面板能画的面板名。
const chromeSheetNames = {'intent', 'doodle', 'chalkEdit', 'board', 'trace'};

/// 主 app 打开原生面板的 payload：带上外观——面板跑在独立引擎里，不知道主 app 的主题。
Map<String, Object?> chromeSheetPayloadFor(String sheet,
        [Map<String, Object?> data = const {}]) =>
    {
      'sheet': sheet,
      'brightness': currentBrightness.name,
      'accent': accentChoice.value.name,
      ...data,
    };

/// 原生面板的 app。原生面板跑在自己的引擎里（veneer 的 UIKit sheet），
/// 和主 app 不共享状态：数据从 [chromeSheetPayload] 拿，动作通过
/// [chromeSheetRequest] 发回主 app。
class ChromeSheetApp extends StatefulWidget {
  const ChromeSheetApp({super.key, this.payload, this.shown});

  /// 测试用：替换 [chromeSheetPayload]（每次向主 app 要数据时调用）。
  @visibleForTesting
  final Future<Object?> Function()? payload;

  /// 测试用：替换 [chromeSheetShown] 的上屏状态。
  @visibleForTesting
  final ValueListenable<bool>? shown;

  @override
  State<ChromeSheetApp> createState() => _ChromeSheetAppState();
}

class _ChromeSheetAppState extends State<ChromeSheetApp> {
  Map<String, Object?>? _payload;
  Widget? _panel;
  String? _failure;
  Timer? _deadline;
  late final ValueListenable<bool> _shown = widget.shown ?? chromeSheetShown;

  @override
  void initState() {
    super.initState();
    // 面板出了错就直接写在面板上：release 下默认只是一个没有文字的浅色框。
    ErrorWidget.builder =
        (details) => _SheetFailure('面板构建失败：${details.exceptionAsString()}');
    _requestPayload();
    // 面板引擎会预热（主 app 启动时、每次关闭面板后），initState 可能比上屏
    // 早很多秒：3 秒超时只能从真正上屏开始算，否则每次打开都先看到失败页。
    _shown.addListener(_onSheetShownChanged);
    if (_shown.value) _onSheetShownChanged();
  }

  /// 向主 app 要 payload。
  ///
  /// 预热引擎里第一次调用会挂在原生层等 present；present 时原生按「面板引擎的
  /// 插件是否已注册」把挂着的请求答掉——引擎还没注册上时，那次应答和
  /// `sheetPresented` 事件都会丢。所以上屏后再要一次：这时原生直接回
  /// `session.payload`，不依赖那次推送。
  void _requestPayload() {
    (widget.payload?.call() ?? chromeSheetPayload()).then((p) {
      if (!mounted) return;
      // null 不是错误：主 app 还没把面板交出去（预热中，或面板被拆掉时原生把
      // 挂着的请求答成 null）。等上屏再要一次。
      if (p == null) return;
      setState(() {
        _deadline?.cancel();
        // 数据到了就以它为准：预热门板的那次超时只说明还没上屏，
        // 不能把随后到达的真数据挡在外面。
        _failure = null;
        if (p is Map) {
          _payload = p.cast<String, Object?>();
        } else {
          _failure = '面板收到的数据不是键值对：$p';
        }
      });
    }, onError: (Object e) {
      if (mounted) setState(() => _failure = '面板取数据失败：$e');
    });
  }

  void _onSheetShownChanged() {
    if (!mounted) return;
    if (_shown.value) {
      if (_payload == null) {
        _requestPayload();
        if (_failure == null) _armDeadline();
      }
    } else {
      _deadline?.cancel();
    }
  }

  /// 主 app 的数据迟迟不到：面板会停在全高、什么都没有。
  void _armDeadline() {
    _deadline?.cancel();
    _deadline = Timer(const Duration(seconds: 3), () {
      if (mounted && _payload == null && _failure == null) {
        setState(() => _failure = '面板没有收到主 app 传过来的数据（等了 3 秒）');
      }
    });
  }

  @override
  void dispose() {
    _deadline?.cancel();
    _shown.removeListener(_onSheetShownChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final payload = _payload;
    final failure = _failure;
    if (failure != null) return _SheetFailure(failure);
    if (payload == null) return const SizedBox.shrink();
    if (!chromeSheetNames.contains(payload['sheet'])) {
      return _SheetFailure(
          '面板收到的数据里没有可识别的 sheet：${payload.keys.toList()}');
    }
    final palette = AppPalette.of(
      payload['brightness'] == ui.Brightness.light.name
          ? ui.Brightness.light
          : ui.Brightness.dark,
      AccentChoice.values.firstWhere((a) => a.name == payload['accent'],
          orElse: () => AccentChoice.yellow),
    );
    return AppPaletteScope(
      palette: palette,
      child: CupertinoApp(
        debugShowCheckedModeBanner: false,
        // 与主 app 的主题一致。
        theme: appTheme(palette),
        localizationsDelegates: [
          GlobalCupertinoLocalizations.delegate,
          ...chromeExtraLocalizationsDelegates(),
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        // 与主 app 一致：v1.0 只声明简体中文。
        supportedLocales: const [Locale('zh', 'CN')],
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
      ),
    );
  }
}

/// 面板没能画出来时的说明（白底红字，浅色深色下都看得清）。
class _SheetFailure extends StatelessWidget {
  const _SheetFailure(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.ltr,
        child: ColoredBox(
          color: const Color(0xFFFFFFFF),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(message,
                style: const TextStyle(color: Color(0xFFD70015), fontSize: 13)),
          ),
        ),
      );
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
        initialMode: AiBoardMode.fromName(payload['initialMode']),
        onSubmit: (q, mode, {required explicit, required needsBoard}) async {
          await chromeSheetRequest('intent.submit', {
            'text': q,
            'mode': mode.name,
            'explicit': explicit,
            'needsBoard': needsBoard,
          });
        },
        onPreflight: (text) async {
          final raw = await chromeSheetRequest('intent.preflight', {'text': text});
          return raw is Map
              ? raw.map((k, v) => MapEntry(k.toString(), v))
              : null;
        },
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
        autoFirst: payload['auto'] == true,
        // 自动档：向主 app 要判定结果（规则在 trace_guess.dart，OCR 在主 app）。
        guess: () async {
          final raw = await chromeSheetRequest('trace.guess');
          final reply = raw is Map ? raw : const {};
          return TraceMode.values.firstWhere((m) => m.name == reply['mode'],
              orElse: () => TraceMode.lineArt);
        },
        // 面板引擎读不到主 app 的设置缓存：语言与线稿风格由 payload 带进来。
        ocrLanguage: payload['ocrLanguage'] == OcrLanguage.korean.name
            ? OcrLanguage.korean
            : OcrLanguage.general,
        sketchStyle: payload['sketchStyle'] == SketchStyle.tone.name
            ? SketchStyle.tone
            : SketchStyle.line,
        process: (mode, style) async {
          final raw = await chromeSheetRequest(
              'trace.process', {'mode': mode.name, 'style': style.name});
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
/// 列表里的 Map 也要转（笔画在 `strokes` 列表里），否则 `e as Map<String, dynamic>` 会抛。
Map<String, dynamic> _jsonMap(Object? raw) => raw is Map
    ? raw.map((k, v) => MapEntry(k.toString(), _jsonValue(v)))
    : const {};

Object? _jsonValue(Object? v) {
  if (v is Map) return _jsonMap(v);
  if (v is List) return [for (final e in v) _jsonValue(e)];
  return v;
}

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
