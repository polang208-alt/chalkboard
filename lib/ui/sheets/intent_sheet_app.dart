import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalMaterialLocalizations, GlobalWidgetsLocalizations;

import '../chrome/chrome.dart';
import '../pages/intent_sheet.dart';

/// 原生「让 AI 接过画笔」面板的入口名：主 app 用它打开面板、预热面板引擎。
const intentSheetEntrypoint = 'intentSheet';

/// 原生「让 AI 接过画笔」面板的 app。原生面板跑在自己的引擎里（veneer 的 UIKit sheet），
/// 和主 app 不共享状态：数据从 [chromeSheetPayload] 拿，动作通过 [chromeSheetRequest]
/// 发回主 app。
class IntentSheetApp extends StatefulWidget {
  const IntentSheetApp({super.key});

  @override
  State<IntentSheetApp> createState() => _IntentSheetAppState();
}

class _IntentSheetAppState extends State<IntentSheetApp> {
  Map<String, Object?>? _payload;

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
      home: Builder(
        builder: (ctx) => IntentSheet(
          modelReady: payload['modelReady'] as bool? ?? false,
          modelHost: payload['modelHost'] as String?,
          initialText: payload['initialText'] as String? ?? '',
          onSubmit: (q) => chromeSheetRequest('submit', {'text': q}),
          onClose: () => chromeSheetClose(ctx),
          onOpenSettings: () async {
            // 先让主 app 打开设置页，再关掉自己（请求要趁面板还开着发出去）。
            await chromeSheetRequest('openSettings');
            if (ctx.mounted) await chromeSheetClose(ctx);
          },
        ),
      ),
    );
  }
}
