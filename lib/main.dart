import 'package:flutter/foundation.dart' show LicenseRegistry, LicenseEntryWithLineBreaks;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'ui/home.dart';

void main() {
  // 笔画中线数据（Arphic 派生）与霞鹜文楷字体（SIL OFL 1.1）的许可随应用展示。
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
        const ['Hanzi stroke medians · Make Me a Hanzi'],
        await rootBundle.loadString('assets/hanzi/NOTICE.txt'));
    yield LicenseEntryWithLineBreaks(
        const ['Arphic Public License 1999'],
        await rootBundle.loadString('assets/hanzi/ARPHIC-1999.txt'));
    yield LicenseEntryWithLineBreaks(
        const ['LXGW WenKai · SIL Open Font License 1.1'],
        await rootBundle.loadString('assets/fonts/OFL-LXGWWenKai.txt'));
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
