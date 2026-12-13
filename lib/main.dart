import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoApp, CupertinoThemeData, GlobalCupertinoLocalizations;
import 'package:flutter/foundation.dart'
    show LicenseRegistry, LicenseEntryWithLineBreaks;
// Cupertino 的本地化委托必须用 cupertino_ui 自己那份（类型与 SDK 版本不同）；
// Material / Widgets 仍走 flutter_localizations——项目还没迁 material_ui。
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalMaterialLocalizations, GlobalWidgetsLocalizations;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart'
    show WidgetsFlutterBinding, runApp, Widget, BuildContext, StatelessWidget;
import 'dart:async' show unawaited;
import 'dart:ui' show Brightness, Color, Locale;

import 'ai/ai_storage.dart';
import 'perf/perf_trace.dart';
import 'ui/chrome/chrome.dart';
import 'ui/sheets/intent_sheet_app.dart';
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
  runApp(const ChalkboardApp());
  // 预热原生面板的引擎，让第一次打开不用等它启动。
  unawaited(chromePrewarmSheet(intentSheetEntrypoint));
}

/// 原生「让 AI 接过画笔」面板的入口（veneer 的 UIKit sheet，跑在面板自己的引擎里）。
@pragma('vm:entry-point')
void intentSheet(List<String> args) => runChromeSheetApp(const IntentSheetApp());

/// iOS 风格壳：CupertinoApp + 粉笔调色板暗色主题。
/// （M3 起全面 Cupertino 化：大标题导航、右滑返回、系统动作表/对话框。）
class ChalkboardApp extends StatelessWidget {
  const ChalkboardApp({super.key});

  @override
  Widget build(BuildContext context) {
    return CupertinoApp(
      title: '粉笔黑板',
      debugShowCheckedModeBanner: false,
      navigatorObservers: chromeNavigatorObservers(),
      theme: CupertinoThemeData(
        brightness: Brightness.dark,
        // 粉笔黄：按钮 / 开关 / 滑条等交互强调色
        primaryColor: Color(0xFFEBD65A),
        // 黑板绿黑（与画布同色）
        scaffoldBackgroundColor: Color(0xFF1B2620),
        // 导航栏半透明深绿
        barBackgroundColor: Color(0xF01B2620),
      ),
      // 混入 Material localizations 兜底：个别遗留 Material 组件
      // （如文本选择菜单）在完全 Cupertino 化完成前仍可能查询它。
      localizationsDelegates: [
        GlobalCupertinoLocalizations.delegate,
        ...chromeExtraLocalizationsDelegates(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: [
        Locale('zh', 'CN'),
        Locale('en', 'US'),
      ],
      home: ChromeRoot(child: spikeHome()),
    );
  }
}
