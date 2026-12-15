import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/engine/textures.dart';

void main() {
  test('ChalkTextures 颜色 shader 缓存有 LRU 上限，超出淘汰不崩', () {
    for (var i = 0; i < 60; i++) {
      // 每个颜色都不同（模拟 HSL 滑条拖出一串唯一颜色）
      final color = ui.Color(0xFF000000 | ((i * 7919 + 31) & 0xFFFFFF));
      expect(ChalkTextures.shaderFor(color), isNotNull);
    }
    expect(ChalkTextures.debugCachedColorCount, lessThanOrEqualTo(32),
        reason: '静态缓存必须有上限，否则每拖出一个颜色就永久累积原生纹理');
    // 命中已有颜色仍可用
    expect(ChalkTextures.shaderFor(const ui.Color(0xFF000000)), isNotNull);
  });
}
