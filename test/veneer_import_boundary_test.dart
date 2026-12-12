// web 不能引用 veneer（dart:ffi）：任何被 web 入口引用到的文件 import veneer，
// `flutter build web` 就会失败。这条测试守住边界——veneer 只能出现在
// chrome 实现与尖刺页里。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('veneer 只在 chrome 实现与尖刺页里被 import', () {
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      final allowed = path == 'lib/ui/chrome/chrome_veneer.dart' ||
          path.startsWith('lib/ui/veneer_spike/');
      if (allowed) continue;
      if (entity.readAsStringSync().contains('package:veneer/')) {
        offenders.add(path);
      }
    }
    expect(offenders, isEmpty,
        reason: '这些文件被 web 引用时会编译失败；请改走 lib/ui/chrome/chrome.dart');
  });

  test('chrome.dart 的条件导出：web 拿 cupertino，原生拿 veneer', () {
    final src = File('lib/ui/chrome/chrome.dart').readAsStringSync();
    expect(src, contains("export 'chrome_cupertino.dart'"));
    expect(src, contains("if (dart.library.io) 'chrome_veneer.dart'"));
    expect(
        File('lib/ui/chrome/chrome_cupertino.dart')
            .readAsStringSync()
            .contains('package:veneer/'),
        isFalse);
  });
}
