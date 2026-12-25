import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoApp, GlobalCupertinoLocalizations;
import 'package:flutter/foundation.dart'
    show LicenseRegistry, LicenseEntryWithLineBreaks;
// Cupertino 的本地化委托必须用 cupertino_ui 自己那份（类型与 SDK 版本不同）；
// Material / Widgets 仍走 flutter_localizations——项目还没迁 material_ui。
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalMaterialLocalizations, GlobalWidgetsLocalizations;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart'
    show
        AppLifecycleState,
        WidgetsBinding,
        WidgetsFlutterBinding,
        runApp,
        Widget,
        BuildContext,
        StatefulWidget,
        State,
        WidgetsBindingObserver,
        ValueListenableBuilder;
import 'dart:async' show unawaited;
import 'dart:ui' show Locale;

import 'ai/ai_storage.dart';
import 'perf/perf_trace.dart';
import 'ui/appearance.dart';
import 'ui/app_palette.dart';
import 'ui/chrome/chrome.dart';
import 'ui/sheets/sheet_app.dart';
import 'ui/veneer_spike/spike_entry.dart';

Future<void> main() async {
  // 必须先初始化绑定：ensureStorageReady 会走 shared_preferences 的平台通道，
  // 未初始化时调用会抛异常并被静默吞掉，导致每次冷启动都读不回已保存的配置。
  WidgetsFlutterBinding.ensureInitialized();
  PerfTrace.mark('main');
  // 描摹模式/AI 配置/服务端点在非 web 平台经 shared_preferences 持久化；
  // 预载入同步缓存，保证首帧 UI 读到已持久化的值。
  await ensureStorageReady();
  PerfTrace.mark('storageReady');
  // 笔画中线数据（Arphic 字形派生）与拉丁单线字形（Hershey）的许可随应用展示。
  // （誊写已不使用任何字体——此前 LXGW 文楷的 OFL 条目随字体移除。）
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
        const ['Hanzi stroke medians · Make Me a Hanzi'],
        await rootBundle.loadString('assets/hanzi/NOTICE.txt'));
    yield LicenseEntryWithLineBreaks(const ['Arphic Public License 1999'],
        await rootBundle.loadString('assets/hanzi/ARPHIC-1999.txt'));
    yield LicenseEntryWithLineBreaks(const ['Hershey Simplex · hersheytextjs'],
        await rootBundle.loadString('assets/hershey/NOTICE.txt'));
    yield LicenseEntryWithLineBreaks(const ['Hershey Simplex MIT License'],
        await rootBundle.loadString('assets/hershey/LICENSE-MIT.txt'));
    yield LicenseEntryWithLineBreaks(
        const ['Japanese transcription data · kana + KanjiVG'],
        await rootBundle.loadString('assets/japanese/NOTICE.txt'));
    yield LicenseEntryWithLineBreaks(const [
      'KanjiVG CC BY-SA 3.0'
    ], await rootBundle.loadString('assets/japanese/KANJIVG-CC-BY-SA-3.0.txt'));
    yield LicenseEntryWithLineBreaks(
        const ['Hangul stroke data · hangul-writer'],
        await rootBundle.loadString('assets/hangul/NOTICE.txt'));
    yield LicenseEntryWithLineBreaks(const ['hangul-writer MIT License'],
        await rootBundle.loadString('assets/hangul/LICENSE-MIT.txt'));
    yield LicenseEntryWithLineBreaks(const ['Korean OCR · PaddleOCR PP-OCRv5'],
        await rootBundle.loadString('assets/ocr/KOREAN-NOTICE.txt'));
    yield LicenseEntryWithLineBreaks(const ['PaddleOCR Apache License 2.0'],
        await rootBundle.loadString('assets/ocr/APACHE-2.0.txt'));
    yield LicenseEntryWithLineBreaks(const ['Quick Draw doodles · CC BY 4.0'],
        await rootBundle.loadString('assets/doodles/NOTICE.txt'));
  });
  PerfTrace.mark('runApp');
  loadAppearance();
  applyNativeAppearance();
  runApp(const ChalkboardApp());
  // 预热原生面板的引擎，让第一次打开不用等它启动。
  unawaited(chromePrewarmSheet(chromeSheetEntrypoint));
}

/// 原生底部面板的入口（veneer 的 UIKit sheet，跑在面板自己的引擎里）。
@pragma('vm:entry-point')
Future<void> chromeSheet(List<String> args) async {
  // 面板是独立引擎：绑定与持久化设置都要在这里再初始化一次，
  // 否则面板里 load*() 读到的是空缓存（默认值），和主 app 的设置对不上。
  WidgetsFlutterBinding.ensureInitialized();
  await ensureStorageReady();
  runChromeSheetApp(const ChromeSheetApp());
}

/// iOS 风格壳：CupertinoApp + 统一色板（深浅由 [AppearanceMode]、强调色由
/// [AccentChoice] 决定）。画布页在自己的子树里另挂黑板主题。
/// （M3 起全面 Cupertino 化：大标题导航、右滑返回、系统动作表/对话框。）
class ChalkboardApp extends StatefulWidget {
  const ChalkboardApp({super.key});

  @override
  State<ChalkboardApp> createState() => _ChalkboardAppState();
}

class _ChalkboardAppState extends State<ChalkboardApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 系统深浅切换：跟随系统时主题要跟着变。
  @override
  void didChangePlatformBrightness() => setState(() {});

  /// 回到前台时再告诉一次原生层外观设置：冷启动时窗口可能还没建好。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) applyNativeAppearance();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppearanceMode>(
      valueListenable: appearanceMode,
      builder: (context, mode, _) {
        final brightness = resolveAppearance(mode,
            WidgetsBinding.instance.platformDispatcher.platformBrightness);
        return ValueListenableBuilder<AccentChoice>(
          valueListenable: accentChoice,
          builder: (context, accent, _) {
            final palette = AppPalette.of(brightness, accent);
            return AppPaletteScope(
              palette: palette,
              child: _app(palette),
            );
          },
        );
      },
    );
  }

  Widget _app(AppPalette palette) {
    return CupertinoApp(
      title: '粉笔黑板',
      debugShowCheckedModeBanner: false,
      navigatorObservers: chromeNavigatorObservers(),
      theme: appTheme(palette),
      // 混入 Material localizations 兜底：个别遗留 Material 组件
      // （如文本选择菜单）在完全 Cupertino 化完成前仍可能查询它。
      localizationsDelegates: [
        GlobalCupertinoLocalizations.delegate,
        ...chromeExtraLocalizationsDelegates(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      // v1.0 只有简体中文文案：只声明 zh_CN，避免英文系统出现中英混排。
      supportedLocales: const [Locale('zh', 'CN')],
      home: ChromeRoot(child: spikeHome()),
    );
  }
}
