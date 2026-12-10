import 'dart:convert';

import 'package:flutter/painting.dart' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;
import 'package:chalkboard_mvp/ui/chalk_presets.dart';
import 'package:chalkboard_mvp/ui/chalk_theme.dart';

void main() {
  setUp(() => kv.write(kChalkPresetsKey, ''));

  group('预设模型', () {
    test('默认 7 支与旧版一致（颜色 × 粗细 × 名称）', () {
      expect(kDefaultChalkPresets, hasLength(7));
      expect(
        kDefaultChalkPresets.map((p) => p.color.toARGB32()).toList(),
        <int>[
          0xFFF6F1E4, 0xFFF6F1E4, 0xFFF6F1E4, //
          0xFFEBD65A, 0xFFF2AEC0, 0xFFA7C6E9, 0xFFA5D6A8,
        ],
      );
      expect(
        kDefaultChalkPresets.map((p) => p.size).toList(),
        <double>[4.5, 7.0, 11.0, 5.0, 5.0, 5.0, 5.0],
      );
      expect(
        kDefaultChalkPresets.map((p) => p.displayName).toList(),
        <String>['白 · 细', '白 · 中', '白 · 粗', '黄', '粉', '蓝', '绿'],
      );
    });

    test('短标签：带粗细档位的取档位，其余取整名', () {
      expect(kDefaultChalkPresets[1].shortLabel, '中');
      expect(kDefaultChalkPresets[3].shortLabel, '黄');
      const custom = ChalkPreset(color: ChalkColors.blue, size: 9);
      expect(custom.displayName, '#A7C6E9');
      expect(custom.shortLabel, 'A7C6E9');
    });

    test('JSON 往返保真；alpha 被丢掉（粉笔不透明）', () {
      const p = ChalkPreset(color: Color(0x80A7C6E9), size: 9.5, name: '海蓝');
      final back = ChalkPreset.fromJson(jsonDecode(jsonEncode(p.toJson())));
      expect(back, isNotNull);
      expect(back!.color.toARGB32(), 0xFFA7C6E9);
      expect(back.size, 9.5);
      expect(back.name, '海蓝');
    });

    test('容错：坏条目返回 null；粗细越界 clamp；名称超长截断', () {
      expect(ChalkPreset.fromJson('x'), isNull);
      expect(ChalkPreset.fromJson(<String, dynamic>{}), isNull);
      expect(
        ChalkPreset.fromJson(<String, dynamic>{'color': 'red', 'size': 5}),
        isNull,
      );
      final big = ChalkPreset.fromJson(
          <String, dynamic>{'color': 0xFFFFFFFF, 'size': 999});
      expect(big!.size, kChalkSizeMax);
      final small = ChalkPreset.fromJson(
          <String, dynamic>{'color': 0xFFFFFFFF, 'size': 0.1});
      expect(small!.size, kChalkSizeMin);
      final named = ChalkPreset.fromJson(<String, dynamic>{
        'color': 0xFFFFFFFF,
        'size': 5,
        'name': '一二三四五六七八九十十一十二',
      });
      expect(named!.name!.length, kChalkNameMax);
      final blank = ChalkPreset.fromJson(
          <String, dynamic>{'color': 0xFFFFFFFF, 'size': 5, 'name': '   '});
      expect(blank!.name, isNull);
    });
  });

  group('持久化', () {
    test('没有记录 / 坏 JSON / 非数组 / 空数组 → 默认 7 支', () {
      expect(loadChalkPresets(), hasLength(7));
      kv.write(kChalkPresetsKey, 'not json');
      expect(loadChalkPresets(), hasLength(7));
      kv.write(kChalkPresetsKey, '{"a":1}');
      expect(loadChalkPresets(), hasLength(7));
      kv.write(kChalkPresetsKey, '[]');
      expect(loadChalkPresets(), hasLength(7));
    });

    test('写入后读回一致；坏条目被跳过而不是整体报废', () {
      final list = <ChalkPreset>[
        const ChalkPreset(color: ChalkColors.yellow, size: 6, name: '黄'),
        const ChalkPreset(color: ChalkColors.blue, size: 12),
      ];
      saveChalkPresets(list);
      final back = loadChalkPresets();
      expect(back, hasLength(2));
      expect(back.first.name, '黄');
      expect(back.last.displayName, '#A7C6E9');

      kv.write(kChalkPresetsKey,
          '[{"color":1,"size":5},{"bad":true},{"color":2,"size":6}]');
      final partial = loadChalkPresets();
      expect(partial, hasLength(2), reason: '坏条目跳过，好条目保留');
    });

    test('超过上限截断到 12 支；空列表不落盘', () {
      final many = <ChalkPreset>[
        for (var i = 0; i < 20; i++)
          ChalkPreset(color: ChalkColors.cream, size: 3 + i.toDouble()),
      ];
      saveChalkPresets(many);
      expect(loadChalkPresets(), hasLength(kChalkPresetMax));

      kv.write(kChalkPresetsKey, '');
      saveChalkPresets(const <ChalkPreset>[]);
      expect(kv.read(kChalkPresetsKey), isEmpty, reason: '空粉笔盒不写盘');
    });
  });

  group('外形推导', () {
    test('默认 7 支沿用历史手调值（外观零变化）', () {
      expect(
        kDefaultChalkPresets.map(chalkStickWidth).toList(),
        <double>[5, 9, 14, 10, 10, 10, 10],
      );
      expect(
        kDefaultChalkPresets.map(chalkStickHeight).toList(),
        <double>[23, 31, 39, 30, 33, 31, 34],
      );
      expect(
        [for (var i = 0; i < 7; i++) chalkStickAngle(kDefaultChalkPresets[i], i)],
        <double>[-4, 2, -2, 4, -3, 2, -3],
      );
      expect(
        kDefaultChalkPresets.map(chalkMiniWidth).toList(),
        <double>[3.2, 5.2, 8.2, 5.8, 5.8, 5.8, 5.8],
      );
    });

    test('自定义粉笔：越粗越宽越高，且都在合理范围', () {
      const thin = ChalkPreset(color: ChalkColors.pink, size: 2);
      const thick = ChalkPreset(color: ChalkColors.pink, size: 24);
      expect(chalkStickWidth(thin), lessThan(chalkStickWidth(thick)));
      expect(chalkStickHeight(thin), lessThan(chalkStickHeight(thick)));
      expect(chalkStickWidth(thin), greaterThanOrEqualTo(4.0));
      expect(chalkStickWidth(thick), lessThanOrEqualTo(24.0));
      expect(chalkMiniWidth(thin), greaterThanOrEqualTo(2.6));
      expect(chalkMiniWidth(thick), lessThanOrEqualTo(12.0));
    });

    test('倾角按下标轮换（自定义粉笔不排成一条直线）', () {
      const p = ChalkPreset(color: ChalkColors.pink, size: 6);
      expect(chalkStickAngle(p, 0), isNot(chalkStickAngle(p, 1)));
    });
  });

  group('编辑器辅助', () {
    test('HSL 往返：不透明且颜色一致', () {
      const c = Color(0xFFF2B880);
      final hsl = chalkHsl(c);
      final back = chalkFromHsl(hsl.hue, hsl.saturation, hsl.lightness);
      expect(back.toARGB32(), c.toARGB32());
      expect(back.toARGB32() >> 24, 0xFF);
    });

    test('最近色板：默认 5 色都能对上下标', () {
      expect(nearestSwatchIndex(ChalkColors.cream), 0);
      expect(nearestSwatchIndex(ChalkColors.yellow), 1);
      expect(nearestSwatchIndex(ChalkColors.pink), 2);
      expect(nearestSwatchIndex(ChalkColors.blue), 3);
      expect(nearestSwatchIndex(ChalkColors.green), 4);
    });

    test('规整：数量上限 / 粗细 clamp / 名称规整 / 颜色不透明', () {
      final out = sanitizeChalkPresets(<ChalkPreset>[
        const ChalkPreset(color: Color(0x40FFFFFF), size: 99, name: '  '),
        const ChalkPreset(color: ChalkColors.cream, size: 0.2, name: '白'),
        for (var i = 0; i < 15; i++)
          const ChalkPreset(color: ChalkColors.cream, size: 5),
      ]);
      expect(out, hasLength(kChalkPresetMax));
      expect(out.first.color.toARGB32(), 0xFFFFFFFF);
      expect(out.first.size, kChalkSizeMax);
      expect(out.first.name, isNull);
      expect(out[1].size, kChalkSizeMin);
      expect(out[1].name, '白');
    });

    test('粗细档位与说明文字', () {
      expect(chalkWidthWord(4.5), '细');
      expect(chalkWidthWord(7), '中');
      expect(chalkWidthWord(11), '粗');
      expect(chalkSizeText(const ChalkPreset(color: ChalkColors.cream, size: 7)),
          '7 画布单位');
      expect(
          chalkSizeText(const ChalkPreset(color: ChalkColors.cream, size: 4.5)),
          '4.5 画布单位');
    });
  });
}
