import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

void main() {
  group('App Store 提审配置', () {
    late String info;
    late String manifest;
    late String project;

    setUpAll(() {
      info = _read('ios/Runner/Info.plist');
      manifest = _read('ios/Runner/PrivacyInfo.xcprivacy');
      project = _read('ios/Runner.xcodeproj/project.pbxproj');
    });

    test('Info.plist 声明加密合规与简体中文', () {
      expect(info,
          contains('<key>ITSAppUsesNonExemptEncryption</key>\n\t<false/>'));
      expect(
          info,
          contains(
              '<key>CFBundleDevelopmentRegion</key>\n\t<string>zh-Hans</string>'));
      expect(
          info,
          contains('<key>CFBundleLocalizations</key>\n\t<array>\n'
              '\t\t<string>zh-Hans</string>\n\t</array>'));
      expect(info, isNot(contains(r'$(DEVELOPMENT_LANGUAGE)')));
    });

    test('PrivacyInfo.xcprivacy 覆盖声明并加入 Runner 资源', () {
      expect(manifest, contains('<key>NSPrivacyTracking</key>\n\t<false/>'));
      expect(manifest,
          contains('<key>NSPrivacyCollectedDataTypes</key>\n\t<array/>'));
      expect(manifest,
          contains('<string>NSPrivacyAccessedAPICategoryUserDefaults</string>'));
      expect(manifest, contains('<string>CA92.1</string>'));

      expect(project, contains('PrivacyInfo.xcprivacy in Resources'));
      expect(project, contains('path = PrivacyInfo.xcprivacy;'));
      expect(project, contains('PBXFileReference; lastKnownFileType = text.xml; '
          'path = PrivacyInfo.xcprivacy;'));
    });

    test('Xcode 工程开发区域为简体中文', () {
      expect(project, contains('developmentRegion = "zh-Hans";'));
      expect(project, contains('"zh-Hans",\n\t\t\t\tBase,'));
    });
  });
}
