import 'dart:convert';

import 'package:flutter/painting.dart' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/ui/chalk_presets.dart';
import 'package:chalkboard_mvp/ui/chalk_theme.dart';

void main() {
  setUp(() {
    kv.write(kChalkPresetsKey, '');
    kv.write(kChalkPresetsKeyV1, '');
  });

  group('档位与粗细', () {
    test('档位 → 画布单位：几何映射，5 号最细、100 号=24', () {
      expect(chalkSizeForGrade(100), closeTo(24.0, 0.01));
      expect(chalkSizeForGrade(5), closeTo(2.21, 0.05));
      expect(chalkSizeForGrade(50), closeTo(6.84, 0.05));
      // 越粗档位越大
      for (var g = kChalkGradeMin; g < kChalkGradeMax; g += kChalkGradeStep) {
        expect(chalkSizeForGrade(g + kChalkGradeStep),
            greaterThan(chalkSizeForGrade(g)));
      }
    });

    test('画布单位 → 档位：吸附到 5 的倍数', () {
      expect(chalkGradeForSize(4.5), 35);
      expect(chalkGradeForSize(7.0), 50);
      expect(chalkGradeForSize(11.0), 70);
      expect(chalkGradeForSize(5.0), 40);
      expect(chalkGradeForSize(2.0), 5, reason: '夹到最小档');
      expect(chalkGradeForSize(999), 100, reason: '夹到最大档');
    });

    test('规整：非 5 倍数吸附、越界夹紧', () {
      expect(normalizeChalkGrade(63), 65);
      expect(normalizeChalkGrade(0), 5);
      expect(normalizeChalkGrade(1000), 100);
      expect(normalizeChalkGrade(37.4), 35);
    });
  });

  group('颜色词与命名', () {
    test('12 色板推导名（3 档基准）', () {
      expect(chalkColorWord(ChalkColors.cream), '白');
      expect(chalkColorWord(ChalkColors.yellow), '浅黄');
      expect(chalkColorWord(ChalkColors.pink), '粉');
      expect(chalkColorWord(ChalkColors.blue), '浅蓝');
      expect(chalkColorWord(ChalkColors.green), '浅绿');
      expect(chalkColorWord(const Color(0xFFF2B880)), '浅橙');
      expect(chalkColorWord(const Color(0xFFF08A84)), '浅红');
      expect(chalkColorWord(const Color(0xFFC9B6E8)), '浅紫');
      expect(chalkColorWord(const Color(0xFF9ED8D6)), '浅青');
      expect(chalkColorWord(const Color(0xFFB9C2B8)), '灰');
      expect(chalkColorWord(const Color(0xFF7FA8D8)), '浅蓝');
      expect(chalkColorWord(const Color(0xFF6FA97A)), '绿');
    });

    test('红系明度阶梯：浅红 → 红 → 深红 → 暗红', () {
      expect(chalkColorWord(const Color(0xFFF08A84)), '浅红');
      expect(chalkColorWord(const Color(0xFFA32A25)), '红');
      expect(chalkColorWord(const Color(0xFF5E1614)), '深红');
      expect(chalkColorWord(const Color(0xFF2B0B0A)), '暗红');
    });

    test('极端无彩色', () {
      expect(chalkColorWord(const Color(0xFFFFFFFF)), '白');
      expect(chalkColorWord(const Color(0xFF808080)), '灰');
      expect(chalkColorWord(const Color(0xFF000000)), '黑');
    });

    test('名字 = 色系 + 深浅 + 档位；短标签去掉深浅', () {
      expect(chalkName(const Color(0xFFC9B6E8), 65), '浅紫65');
      expect(chalkName(const Color(0xFF5E1614), 100), '深红100');
      const p = ChalkPreset(color: Color(0xFFC9B6E8), grade: 65);
      expect(p.name, '浅紫65');
      expect(p.shortLabel, '紫65');
    });

    test('备注名优先于推导名', () {
      const p = ChalkPreset(color: Color(0xFFC9B6E8), grade: 65, note: '标题笔');
      expect(p.name, '标题笔');
      expect(p.shortLabel, '标题笔');
    });
  });

  group('粉笔盒短标签', () {
    test('默认「色系单字 + 档位」', () {
      const p = ChalkPreset(color: Color(0xFFA7C6E9), grade: 40);
      expect(chalkShortLabels(<ChalkPreset>[p]), <String>['蓝40']);
    });

    test('同档深浅重名时补上深浅修饰', () {
      const light = ChalkPreset(color: Color(0xFFA7C6E9), grade: 40); // 浅蓝
      const dark = ChalkPreset(color: Color(0xFF2F4A6B), grade: 40); // 深蓝
      expect(chalkShortLabels(<ChalkPreset>[light, dark]),
          <String>['浅蓝40', '深蓝40']);
    });

    test('全名仍相同（两支都叫浅蓝40）→ 追加序号', () {
      const a = ChalkPreset(color: Color(0xFFA7C6E9), grade: 40);
      const b = ChalkPreset(color: Color(0xFF7FA8D8), grade: 40);
      expect(chalkShortLabels(<ChalkPreset>[a, b]),
          <String>['浅蓝40', '浅蓝40·2']);
    });

    test('备注名不参与消歧', () {
      const a = ChalkPreset(color: Color(0xFFA7C6E9), grade: 40, note: '标题');
      const b = ChalkPreset(color: Color(0xFF7FA8D8), grade: 40);
      expect(chalkShortLabels(<ChalkPreset>[a, b]), <String>['标题', '蓝40']);
    });
  });

  group('预设模型', () {
    test('默认 7 支', () {
      expect(kDefaultChalkPresets, hasLength(7));
      expect(kDefaultChalkPresets.map((p) => p.grade).toList(),
          <int>[35, 50, 70, 40, 40, 40, 40]);
      expect(
        kDefaultChalkPresets.map((p) => p.name).toList(),
        <String>['白35', '白50', '白70', '浅黄40', '粉40', '浅蓝40', '浅绿40'],
      );
    });

    test('JSON v2 往返保真；alpha 丢掉', () {
      const p = ChalkPreset(color: Color(0x80A7C6E9), grade: 65, note: '海蓝');
      final back = ChalkPreset.fromJson(jsonDecode(jsonEncode(p.toJson())));
      expect(back, isNotNull);
      expect(back!.color.toARGB32(), 0xFFA7C6E9);
      expect(back.grade, 65);
      expect(back.note, '海蓝');
    });

    test('容错：坏条目 null；档位吸附；备注截断/空白→null', () {
      expect(ChalkPreset.fromJson('x'), isNull);
      expect(ChalkPreset.fromJson(<String, dynamic>{}), isNull);
      expect(
        ChalkPreset.fromJson(<String, dynamic>{'color': 'red', 'grade': 5}),
        isNull,
      );
      final snapped = ChalkPreset.fromJson(
          <String, dynamic>{'color': 0xFFFFFFFF, 'grade': 63});
      expect(snapped!.grade, 65);
      final noted = ChalkPreset.fromJson(<String, dynamic>{
        'color': 0xFFFFFFFF,
        'grade': 5,
        'note': '一二三四五六七八九十十一十二',
      });
      expect(noted!.note!.length, kChalkNoteMax);
      final blank = ChalkPreset.fromJson(
          <String, dynamic>{'color': 0xFFFFFFFF, 'grade': 5, 'note': '  '});
      expect(blank!.note, isNull);
    });
  });

  group('笔刷', () {
    test('默认经典粉笔；落笔风格带上笔刷', () {
      const p = ChalkPreset(color: ChalkColors.cream, grade: 50);
      expect(p.brush, BrushKind.chalk);
      expect(p.style.brush, BrushKind.chalk);
      expect(p.toJson().containsKey('brush'), isFalse,
          reason: '默认笔刷不落盘，旧文件体积不变');
    });

    test('粉笔感往返；未知值与缺字段 → 经典粉笔', () {
      const p = ChalkPreset(
          color: ChalkColors.yellow, grade: 40, brush: BrushKind.chalkDry);
      expect(p.style.brush, BrushKind.chalkDry);
      final j = jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>;
      expect(j['brush'], 'chalk_dry');
      expect(ChalkPreset.fromJson(j)!.brush, BrushKind.chalkDry);

      expect(
        ChalkPreset.fromJson(
            <String, dynamic>{'color': 0xFFFFFFFF, 'grade': 50})!.brush,
        BrushKind.chalk,
        reason: '旧 v2 数据没有 brush 字段',
      );
      expect(
        ChalkPreset.fromJson(<String, dynamic>{
          'color': 0xFFFFFFFF,
          'grade': 50,
          'brush': 'pencil',
        })!.brush,
        BrushKind.chalk,
        reason: '未知值兜底',
      );
    });

    test('copyWith / sanitize 保留笔刷', () {
      const p = ChalkPreset(
          color: ChalkColors.blue, grade: 40, brush: BrushKind.chalkDry);
      expect(p.copyWith(grade: 60).brush, BrushKind.chalkDry);
      expect(p.copyWith(brush: BrushKind.chalk).brush, BrushKind.chalk);
      expect(sanitizeChalkPresets(<ChalkPreset>[p]).single.brush,
          BrushKind.chalkDry);
    });

    test('存取往返：粉笔感落盘后读回仍是粉笔感', () {
      saveChalkPresets(const <ChalkPreset>[
        ChalkPreset(color: ChalkColors.cream, grade: 50),
        ChalkPreset(
            color: ChalkColors.blue, grade: 40, brush: BrushKind.chalkDry),
      ]);
      final back = loadChalkPresets();
      expect(back[0].brush, BrushKind.chalk);
      expect(back[1].brush, BrushKind.chalkDry);
    });
  });

  group('持久化与迁移', () {
    test('没有记录 / 坏 JSON / 非数组 / 空数组 → 默认 7 支', () {
      expect(loadChalkPresets(), hasLength(7));
      kv.write(kChalkPresetsKey, 'not json');
      expect(loadChalkPresets(), hasLength(7));
      kv.write(kChalkPresetsKey, '{"a":1}');
      expect(loadChalkPresets(), hasLength(7));
      kv.write(kChalkPresetsKey, '[]');
      expect(loadChalkPresets(), hasLength(7));
    });

    test('写入后读回一致；坏条目跳过', () {
      saveChalkPresets(const <ChalkPreset>[
        ChalkPreset(color: ChalkColors.yellow, grade: 40, note: '重点'),
        ChalkPreset(color: ChalkColors.blue, grade: 80),
      ]);
      final back = loadChalkPresets();
      expect(back, hasLength(2));
      expect(back.first.note, '重点');
      expect(back.last.name, '浅蓝80');

      kv.write(kChalkPresetsKey,
          '[{"color":1,"grade":5},{"bad":true},{"color":2,"grade":10}]');
      expect(loadChalkPresets(), hasLength(2));
    });

    test('超过上限截断到 12 支；空列表不落盘', () {
      saveChalkPresets(<ChalkPreset>[
        for (var i = 0; i < 20; i++)
          ChalkPreset(color: ChalkColors.cream, grade: 5 + 5 * (i % 20)),
      ]);
      expect(loadChalkPresets(), hasLength(kChalkPresetMax));

      kv.write(kChalkPresetsKey, '');
      saveChalkPresets(const <ChalkPreset>[]);
      expect(kv.read(kChalkPresetsKey), isEmpty);
    });

    test('一条坏条目不影响其它条目（非有限档位/抛异常）', () {
      kv.write(kChalkPresetsKey,
          '[{"color":4294967295,"grade":50},'
          '{"color":4294967295,"grade":1e400},'
          '{"color":4294967295,"grade":60}]');
      final loaded = loadChalkPresets();
      expect(loaded, hasLength(2), reason: '只丢坏的那一条');
      expect(loaded.map((p) => p.grade).toList(), <int>[50, 60]);
    });

    test('非有限档位规整不抛异常', () {
      expect(normalizeChalkGrade(double.infinity), kChalkGradeMax);
      expect(normalizeChalkGrade(double.negativeInfinity), kChalkGradeMin);
      expect(normalizeChalkGrade(double.nan), kChalkGradeMin);
    });

    test('v1 迁移：size→档位、自动名丢弃、用户备注保留，并写回 v2', () {
      kv.write(
        kChalkPresetsKeyV1,
        jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{'color': 0xFFF2B880, 'size': 9, 'name': '橙 · 粗'},
          <String, dynamic>{'color': 0xFFA7C6E9, 'size': 5, 'name': '#A7C6E9'},
          <String, dynamic>{'color': 0xFFF6F1E4, 'size': 7, 'name': '白 · 中'},
          <String, dynamic>{'color': 0xFFA5D6A8, 'size': 5, 'name': '我的绿'},
        ]),
      );

      final migrated = loadChalkPresets();
      expect(migrated, hasLength(4));
      expect(migrated[0].grade, 60, reason: '9.0 → 60 档');
      expect(migrated[0].note, '橙 · 粗', reason: '非预置组合按用户备注保留');
      expect(migrated[1].note, '#A7C6E9',
          reason: 'v1 从不落盘 #RRGGBB，存储里出现的一定是用户自己填的 → 保留');
      expect(migrated[2].note, isNull,
          reason: '颜色+粗细+名字全中预置 7 支 → 才是自动名，丢弃');
      expect(migrated[3].note, '我的绿');
      expect(migrated[2].name, '白50', reason: '改用推导名');

      expect(kv.read(kChalkPresetsKey), isNotEmpty, reason: '迁移结果落盘');
    });

    test('v1 迁移：名字像预置但颜色/粗细对不上 → 仍算用户备注', () {
      kv.write(
        kChalkPresetsKeyV1,
        jsonEncode(<Map<String, dynamic>>[
          // 名字是默认名「黄」，但颜色是橙、粗细 9：不是预置组合
          <String, dynamic>{'color': 0xFFF2B880, 'size': 9, 'name': '黄'},
        ]),
      );
      final migrated = loadChalkPresets();
      expect(migrated.single.note, '黄');
    });

    test('v2 存在时优先于 v1', () {
      kv.write(kChalkPresetsKeyV1,
          '[{"color":4294097024,"size":9,"name":"旧"}]');
      saveChalkPresets(const <ChalkPreset>[
        ChalkPreset(color: ChalkColors.pink, grade: 20),
      ]);
      final loaded = loadChalkPresets();
      expect(loaded, hasLength(1));
      expect(loaded.single.name, '粉20');
    });
  });

  group('外形推导（按档位）', () {
    test('越粗档位越宽越高，且都在合理范围', () {
      const thin = ChalkPreset(color: ChalkColors.cream, grade: 5);
      const thick = ChalkPreset(color: ChalkColors.cream, grade: 100);
      expect(chalkStickWidth(thin), lessThan(chalkStickWidth(thick)));
      expect(chalkStickHeight(thin), lessThan(chalkStickHeight(thick)));
      expect(chalkStickWidth(thin), greaterThanOrEqualTo(5));
      expect(chalkStickWidth(thick), lessThanOrEqualTo(14));
      expect(chalkStickHeight(thick), lessThanOrEqualTo(50));
      expect(chalkStickHeight(thin), greaterThanOrEqualTo(36));
      expect(chalkMiniWidth(thin), greaterThanOrEqualTo(2.8));
      expect(chalkMiniWidth(thick), lessThanOrEqualTo(8.2));
    });

    test('倾角按下标轮换（不排成一条直线）', () {
      expect(chalkStickAngle(0), isNot(chalkStickAngle(1)));
      expect(chalkStickAngle(7), chalkStickAngle(0), reason: '7 个一循环');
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

    test('规整：数量上限 / 档位吸附 / 备注规整 / 颜色不透明', () {
      final out = sanitizeChalkPresets(<ChalkPreset>[
        ChalkPreset(color: Color(0x40FFFFFF), grade: 63, note: '  '),
        ChalkPreset(color: ChalkColors.cream, grade: 999, note: '白'),
        for (var i = 0; i < 15; i++)
          ChalkPreset(color: ChalkColors.cream, grade: 50),
      ]);
      expect(out, hasLength(kChalkPresetMax));
      expect(out.first.color.toARGB32(), 0xFFFFFFFF);
      expect(out.first.grade, 65);
      expect(out.first.note, isNull);
      expect(out[1].grade, 100);
      expect(out[1].note, '白');
    });

    test('粗细说明带档位与画布单位', () {
      const p = ChalkPreset(color: ChalkColors.cream, grade: 50);
      expect(chalkSizeText(p), contains('50 档'));
      expect(chalkSizeText(p), contains('画布单位'));
    });
  });
}
