import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;
import 'package:chalkboard_mvp/ui/chalk_presets.dart';
import 'package:chalkboard_mvp/ui/chalk_slider.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';

Future<void> _pumpHome(WidgetTester tester,
    {double width = 390, double height = 844}) async {
  saveStudioMode(StudioMode.paged);
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  // key 随宽度变：同一测试里多次 _pumpHome 时强制重建 State，
  // 否则粉笔盒的「已展开」状态会沿用，再点一次就变成收起。
  await tester.pumpWidget(
      CupertinoApp(key: ValueKey('home-$width'), home: const ChalkboardHome()));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
}

Future<void> _openTray(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('dock-chalk')));
  await tester.pumpAndSettle();
}

/// 当前粉笔盒里的粉笔支数（chalk-0 … chalk-11）。
int _chalkCount(WidgetTester tester) {
  var n = 0;
  for (var i = 0; i < kChalkPresetMax; i++) {
    if (tester.any(find.byKey(ValueKey('chalk-$i')))) n++;
  }
  return n;
}

/// 落盘的预设（没有记录时为空列表）。
List<dynamic> _stored() {
  final raw = kv.read(kChalkPresetsKey);
  if (raw == null || raw.isEmpty) return const <dynamic>[];
  return jsonDecode(raw) as List<dynamic>;
}

void main() {
  setUp(() {
    kv.write(kChalkPresetsKey, '');
    kv.write(kChalkPresetsKeyV1, '');
  });

  group('粉笔盒预设（UI）', () {
    testWidgets('默认 7 支 + 添加按钮，工具坞显示推导名', (tester) async {
      await _pumpHome(tester);
      expect(find.text('白50'), findsOneWidget);

      await _openTray(tester);
      expect(_chalkCount(tester), 7);
      expect(find.byKey(const Key('chalk-add')), findsOneWidget);
    });

    testWidgets('长按编辑：换色后名字跟着变并落盘', (tester) async {
      await _pumpHome(tester);
      await _openTray(tester);

      await tester.longPress(find.byKey(const ValueKey('chalk-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chalk-derived-name')), findsOneWidget);
      expect(find.text('白 · 50 档'), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.check_mark), findsOneWidget,
          reason: '选中色块应有对勾，白色也能看出来');

      // 第 6 个色板是橙色 0xFFF2B880；命中区 44pt，点圆点边缘也命中。
      final swatch = find.byKey(const ValueKey('chalk-swatch-5'));
      expect(tester.getSize(swatch).width, greaterThanOrEqualTo(44));
      expect(tester.getSize(swatch).height, greaterThanOrEqualTo(44));
      final swatchRect = tester.getRect(swatch);
      await tester.tapAt(swatchRect.bottomRight - const Offset(2, 2));
      await tester.pump();
      expect(find.text('浅橙 · 50 档'), findsOneWidget);
      await tester.tap(find.byKey(const Key('chalk-close')));
      await tester.pumpAndSettle();

      expect(find.text('浅橙50'), findsOneWidget, reason: '名字按颜色+档位推导');
      final stored = _stored();
      expect(stored, hasLength(7));
      expect((stored[1] as Map)['color'], 0xFFF2B880);
      expect((stored[1] as Map)['grade'], 50);
      expect((stored[1] as Map).containsKey('note'), isFalse, reason: '推导名不落盘');
    });

    testWidgets('备注名优先于推导名', (tester) async {
      await _pumpHome(tester);
      await _openTray(tester);
      await tester.longPress(find.byKey(const ValueKey('chalk-1')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('chalk-note-input')), '标题笔');
      await tester.pump();
      await tester.tap(find.byKey(const Key('chalk-close')));
      await tester.pumpAndSettle();

      expect(find.text('标题笔'), findsOneWidget);
      expect((_stored()[1] as Map)['note'], '标题笔');
    });

    testWidgets('编辑器里选「粉笔感」并保存 → 落盘 brush 字段，名字不变', (tester) async {
      await _pumpHome(tester);
      await _openTray(tester);
      await tester.longPress(find.byKey(const ValueKey('chalk-1')));
      await tester.pumpAndSettle();

      final dry = find.byKey(const ValueKey('chalk-brush-chalk_dry'));
      await tester.ensureVisible(dry);
      await tester.pumpAndSettle();
      await tester.tap(dry);
      await tester.pump();
      await tester.tap(find.byKey(const Key('chalk-close')));
      await tester.pumpAndSettle();

      expect((_stored()[1] as Map)['brush'], 'chalk_dry');
      expect(find.text('白50'), findsOneWidget, reason: '笔刷不进推导名');
    });

    testWidgets('新增一支：粉笔盒变 8 支并落盘', (tester) async {
      await _pumpHome(tester);
      await _openTray(tester);

      await tester.tap(find.byKey(const Key('chalk-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chalk-swatch-6'))); // 红
      await tester.pump();
      await tester.tap(find.byKey(const Key('chalk-close')));
      await tester.pumpAndSettle();

      expect(_stored(), hasLength(8));
      expect(find.text('浅红50'), findsOneWidget, reason: '新粉笔成为当前粉笔');

      await _openTray(tester);
      expect(_chalkCount(tester), 8);
    });

    testWidgets('新增后连续自动保存只新增一支，不会重复 append', (tester) async {
      await _pumpHome(tester);
      await _openTray(tester);
      await tester.tap(find.byKey(const Key('chalk-add')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('chalk-swatch-6')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(_stored(), hasLength(8), reason: '第一次改动新增一支');

      await tester.tap(find.byKey(const ValueKey('chalk-swatch-5')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(_stored(), hasLength(8), reason: '后续改动更新同一支');

      await tester.tap(find.byKey(const Key('chalk-close')));
      await tester.pumpAndSettle();
      expect(_stored(), hasLength(8));
    });

    testWidgets('删除需要二次确认，删完落盘', (tester) async {
      await _pumpHome(tester);
      await _openTray(tester);

      await tester.longPress(find.byKey(const ValueKey('chalk-0')));
      await tester.pumpAndSettle();
      expect(find.byIcon(CupertinoIcons.trash), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('chalk-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chalk-delete')));
      await tester.pump();
      expect(_stored(), isEmpty, reason: '第一次点击只是确认提示');
      await tester.tap(find.byKey(const Key('chalk-delete')));
      await tester.pumpAndSettle();

      expect(_stored(), hasLength(6));
      await _openTray(tester);
      expect(_chalkCount(tester), 6);
    });

    testWidgets('只剩一支时不能删除', (tester) async {
      kv.write(
        kChalkPresetsKey,
        jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{'color': 0xFFF2B880, 'grade': 60},
        ]),
      );
      await _pumpHome(tester);
      expect(find.text('浅橙60'), findsOneWidget);

      await _openTray(tester);
      expect(_chalkCount(tester), 1);
      await tester.longPress(find.byKey(const ValueKey('chalk-0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chalk-delete')), findsNothing);
    });

    testWidgets('恢复默认 7 支（sheet 内二次确认）', (tester) async {
      await _pumpHome(tester);
      await _openTray(tester);
      await tester.longPress(find.byKey(const ValueKey('chalk-0')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('chalk-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chalk-delete')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('chalk-delete')));
      await tester.pumpAndSettle();
      expect(_stored(), hasLength(6));

      await _openTray(tester);
      await tester.longPress(find.byKey(const ValueKey('chalk-0')));
      await tester.pumpAndSettle();
      expect(
          find.byIcon(CupertinoIcons.arrow_counterclockwise), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('chalk-reset-defaults')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chalk-reset-defaults')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('chalk-reset-defaults')));
      await tester.pumpAndSettle();

      expect(_stored(), hasLength(7));
      expect(find.text('白50'), findsOneWidget);
      await _openTray(tester);
      expect(_chalkCount(tester), 7);
    });

    testWidgets('「添加」按钮在 375/390 宽下完整可见', (tester) async {
      for (final w in <double>[375, 390]) {
        await _pumpHome(tester, width: w);
        await _openTray(tester);
        final tray = tester.getRect(find.byKey(const ValueKey('chalk-tray')));
        final add = tester.getRect(find.byKey(const Key('chalk-add')));
        expect(add.left, greaterThanOrEqualTo(tray.left),
            reason: '宽 $w：「添加」左侧被裁');
        expect(add.right, lessThanOrEqualTo(tray.right),
            reason: '宽 $w：「添加」右侧被裁');
      }
    });

    testWidgets('满 12 支时不再显示添加按钮', (tester) async {
      kv.write(
        kChalkPresetsKey,
        jsonEncode(<Map<String, dynamic>>[
          for (var i = 0; i < kChalkPresetMax; i++)
            <String, dynamic>{'color': 0xFFF6F1E4, 'grade': 5 + 5 * i},
        ]),
      );
      await _pumpHome(tester);
      await _openTray(tester);
      expect(_chalkCount(tester), kChalkPresetMax);
      expect(find.byKey(const Key('chalk-add')), findsNothing);
    });

    testWidgets('持久化：重启后预设仍在', (tester) async {
      kv.write(
        kChalkPresetsKey,
        jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{'color': 0xFFF2B880, 'grade': 60},
          <String, dynamic>{'color': 0xFFA7C6E9, 'grade': 40},
        ]),
      );
      await _pumpHome(tester);

      // 默认选中第 2 支，所以工具坞显示第二支的推导名。
      expect(find.text('浅蓝40'), findsOneWidget);
      await _openTray(tester);
      expect(_chalkCount(tester), 2);
    });

    testWidgets('v1 数据自动迁移：预置自动名换成推导名', (tester) async {
      kv.write(
        kChalkPresetsKeyV1,
        jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{
            'color': 0xFFF6F1E4,
            'size': 7,
            'name': '白 · 中', // 颜色+粗细+名字全中预置 → 自动名，迁移后丢弃
          },
        ]),
      );
      await _pumpHome(tester);

      expect(find.text('白50'), findsOneWidget, reason: '7.0 → 50 档 + 推导名');
      expect(kv.read(kChalkPresetsKey), isNotEmpty, reason: '迁移结果落盘');
    });

    testWidgets('v1 迁移：用户自己填的十六进制名保留为备注名', (tester) async {
      kv.write(
        kChalkPresetsKeyV1,
        jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{
            'color': 0xFFF2B880,
            'size': 9,
            'name': '#F2B880', // v1 从不落盘 #RRGGBB → 这是用户填的
          },
        ]),
      );
      await _pumpHome(tester);

      expect(find.text('#F2B880'), findsOneWidget);
    });

    testWidgets('工具坞：长名字缩放显示而不是被省略号截断', (tester) async {
      kv.write(
        kChalkPresetsKey,
        jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{'color': 0xFF9ACD32, 'grade': 95}, // 浅黄绿95
        ]),
      );
      await _pumpHome(tester);

      expect(find.text('浅黄绿95'), findsOneWidget, reason: '整名完整渲染');
      final chip = tester.getRect(find.byKey(const Key('dock-chalk')));
      final label = tester.getRect(find.text('浅黄绿95'));
      expect(label.right, lessThanOrEqualTo(chip.right + 0.5),
          reason: '标签缩放后完整落在 chip 内，没有被截断');
    });

    testWidgets('二次确认：armed 后改备注名会解除，再点一次不会删', (tester) async {
      await _pumpHome(tester);
      await _openTray(tester);
      await tester.longPress(find.byKey(const ValueKey('chalk-0')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('chalk-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chalk-delete')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('chalk-note-input')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('chalk-note-input')), '临时');
      await tester.pump();
      // 自动保存把备注名写入，但不会把这一支删掉。
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.byKey(const Key('chalk-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chalk-delete')));
      await tester.pumpAndSettle();

      expect(_stored(), hasLength(7), reason: '改过备注名后确认已解除，这一下只是重新进入确认，不会删除');
      expect((_stored()[0] as Map)['note'], '临时');
      expect(find.byKey(const Key('chalk-close')), findsOneWidget,
          reason: 'sheet 仍然开着');
      await tester.tap(find.byKey(const Key('chalk-close')));
      await tester.pumpAndSettle();
    });

    testWidgets('小屏编辑 sheet：备注名在首屏，危险操作可滚动到达', (tester) async {
      await _pumpHome(tester, width: 390, height: 780);
      await _openTray(tester);
      await tester.longPress(find.byKey(const ValueKey('chalk-0')));
      await tester.pumpAndSettle();

      final note = find.byKey(const Key('chalk-note-input'));
      expect(note, findsOneWidget);
      final noteRect = tester.getRect(note);
      expect(noteRect.top, greaterThanOrEqualTo(0));
      expect(noteRect.bottom, lessThanOrEqualTo(780));

      await tester.ensureVisible(find.byKey(const Key('chalk-delete')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('chalk-delete')), findsOneWidget);
    });

    testWidgets('笔刷标题与选项在同一行', (tester) async {
      await _pumpHome(tester);
      await _openTray(tester);
      await tester.longPress(find.byKey(const ValueKey('chalk-0')));
      await tester.pumpAndSettle();

      final dry = find.byKey(const ValueKey('chalk-brush-chalk_dry'));
      await tester.ensureVisible(dry);
      await tester.pumpAndSettle();
      final title = tester.getRect(find.text('笔刷'));
      final brush = tester.getRect(dry);
      expect((title.center.dy - brush.center.dy).abs(), lessThan(12),
          reason: '笔刷标题与分段选项应处于同一行');
      expect(brush.left, greaterThan(title.right));
    });

    testWidgets('饱和度拖到 0 再拖回：色相保留（不会变成红/粉）', (tester) async {
      kv.write(
        kChalkPresetsKey,
        jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{'color': 0xFFA7C6E9, 'grade': 50}, // 浅蓝50
        ]),
      );
      await _pumpHome(tester);
      await _openTray(tester);
      await tester.longPress(find.byKey(const ValueKey('chalk-0')));
      await tester.pumpAndSettle();

      // 直接驱动饱和度滑条回调，避免手势拖拽的坐标误差。
      final sat = find.byKey(const Key('chalk-sat-slider'));
      tester.widget<ChalkSlider>(sat).onChanged!(0.0);
      await tester.pump();
      tester.widget<ChalkSlider>(sat).onChanged!(1.0);
      await tester.pump();

      final name =
          tester.widget<Text>(find.byKey(const Key('chalk-derived-name'))).data;
      expect(name, isNotNull);
      expect(name!.contains('蓝'), isTrue, reason: '色相应保留为蓝，实际是 $name');
    });
  });
}
