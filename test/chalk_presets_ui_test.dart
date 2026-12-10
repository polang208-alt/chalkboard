import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;
import 'package:chalkboard_mvp/ui/chalk_presets.dart';
import 'package:chalkboard_mvp/ui/home.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';

Future<void> _pumpHome(WidgetTester tester) async {
  saveStudioMode(StudioMode.paged);
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const CupertinoApp(home: ChalkboardHome()));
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
  setUp(() => kv.write(kChalkPresetsKey, ''));

  group('粉笔盒预设（UI）', () {
    testWidgets('默认 7 支 + 添加按钮，工具坞显示当前粉笔', (tester) async {
      await _pumpHome(tester);
      expect(find.text('白 · 中'), findsOneWidget);

      await _openTray(tester);
      expect(_chalkCount(tester), 7);
      expect(find.byKey(const Key('chalk-add')), findsOneWidget);
    });

    testWidgets('长按编辑：换色后名称按颜色自动生成并落盘', (tester) async {
      await _pumpHome(tester);
      await _openTray(tester);

      await tester.longPress(find.byKey(const ValueKey('chalk-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chalk-name-input')), findsOneWidget);

      // 第 6 个色板是橙色 0xFFF2B880
      await tester.tap(find.byKey(const ValueKey('chalk-swatch-5')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('chalk-save')));
      await tester.pumpAndSettle();

      expect(find.text('#F2B880'), findsOneWidget, reason: '名称按颜色自动生成');
      final stored = _stored();
      expect(stored, hasLength(7));
      expect((stored[1] as Map)['color'], 0xFFF2B880);
      expect((stored[1] as Map).containsKey('name'), isFalse,
          reason: '自动名称不落盘');
    });

    testWidgets('新增一支：粉笔盒变 8 支并落盘', (tester) async {
      await _pumpHome(tester);
      await _openTray(tester);

      await tester.tap(find.byKey(const Key('chalk-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chalk-swatch-6'))); // 红
      await tester.pump();
      await tester.tap(find.byKey(const Key('chalk-save')));
      await tester.pumpAndSettle();

      expect(_stored(), hasLength(8));
      expect(find.text('#F08A84'), findsOneWidget, reason: '新粉笔成为当前粉笔');

      await _openTray(tester);
      expect(_chalkCount(tester), 8);
    });

    testWidgets('删除需要二次确认，删完落盘', (tester) async {
      await _pumpHome(tester);
      await _openTray(tester);

      await tester.longPress(find.byKey(const ValueKey('chalk-0')));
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
          <String, dynamic>{'color': 0xFFF2B880, 'size': 9, 'name': '橙 · 粗'},
        ]),
      );
      await _pumpHome(tester);
      expect(find.text('橙 · 粗'), findsOneWidget);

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
      await tester.tap(find.byKey(const Key('chalk-delete')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('chalk-delete')));
      await tester.pumpAndSettle();
      expect(_stored(), hasLength(6));

      await _openTray(tester);
      await tester.longPress(find.byKey(const ValueKey('chalk-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chalk-reset-defaults')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('chalk-reset-defaults')));
      await tester.pumpAndSettle();

      expect(_stored(), hasLength(7));
      expect(find.text('白 · 中'), findsOneWidget);
      await _openTray(tester);
      expect(_chalkCount(tester), 7);
    });

    testWidgets('满 12 支时不再显示添加按钮', (tester) async {
      kv.write(
        kChalkPresetsKey,
        jsonEncode([
          for (var i = 0; i < kChalkPresetMax; i++)
            <String, dynamic>{'color': 0xFFF6F1E4, 'size': 3 + i.toDouble()},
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
          <String, dynamic>{'color': 0xFFF2B880, 'size': 9, 'name': '橙 · 粗'},
          <String, dynamic>{'color': 0xFFA7C6E9, 'size': 5},
        ]),
      );
      await _pumpHome(tester);

      // 默认选中第 2 支（白 · 中那一格），所以工具坞显示第二支的自动名称。
      expect(find.text('#A7C6E9'), findsOneWidget);
      await _openTray(tester);
      expect(_chalkCount(tester), 2);
    });
  });
}
