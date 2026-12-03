import 'package:flutter/foundation.dart' show LicenseRegistry, LicenseEntryWithLineBreaks;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'ai/ai_storage.dart';
import 'ui/home.dart';

Future<void> main() async {
  // 描摹模式/AI 配置/服务端点在非 web 平台经 shared_preferences 持久化；
  // 预载入同步缓存，保证首帧 UI 读到已持久化的值。
  await ensureStorageReady();
  // 笔画中线数据（Arphic 字形派生）的许可随应用展示。
  // （誊写已不使用任何字体——此前 LXGW 文楷的 OFL 条目随字体移除。）
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
        const ['Hanzi stroke medians · Make Me a Hanzi'],
        await rootBundle.loadString('assets/hanzi/NOTICE.txt'));
    yield LicenseEntryWithLineBreaks(
        const ['Arphic Public License 1999'],
        await rootBundle.loadString('assets/hanzi/ARPHIC-1999.txt'));
  });
  runApp(const ChalkboardApp());
}

class ChalkboardApp extends StatelessWidget {
  const ChalkboardApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '粉笔黑板',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: const ChalkboardHome(),
    );
  }
}
