import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/intent_layout.dart';

void main() {
  const area = ui.Rect.fromLTWH(0, 0, 400, 600);

  bool hits(ui.Rect a, ui.Rect b) => a.inflate(1).overlaps(b.inflate(1));

  test('空板：想画在哪就画在哪（不乱挪）', () {
    final want = const ui.Rect.fromLTWH(150, 250, 100, 100);
    final r =
        IntentLayout.placeAll(desired: [want], area: area, occupied: const []);
    expect(r.hasOverlap, isFalse);
    expect(r.rects.first, want);
  });

  test('已有用户笔迹：新内容被推到不压它的位置', () {
    const user = ui.Rect.fromLTWH(150, 250, 100, 100);
    final want = const ui.Rect.fromLTWH(150, 250, 100, 100); // 正好叠在用户画上
    final r = IntentLayout.placeAll(
        desired: [want], area: area, occupied: const [user]);
    expect(r.hasOverlap, isFalse);
    expect(hits(r.rects.first, user), isFalse);
    expect(area.contains(r.rects.first.center), isTrue);
  });

  test('第二次 AI 绘画：避开第一次 AI 的笔迹', () {
    const first = ui.Rect.fromLTWH(40, 60, 160, 160);
    final want = const ui.Rect.fromLTWH(60, 80, 160, 160);
    final r = IntentLayout.placeAll(
        desired: [want], area: area, occupied: const [first]);
    expect(r.hasOverlap, isFalse);
    expect(hits(r.rects.first, first), isFalse);
  });

  test('同批多个元素互不重叠', () {
    final r = IntentLayout.placeAll(
      desired: const [
        ui.Rect.fromLTWH(0, 0, 150, 150),
        ui.Rect.fromLTWH(0, 0, 150, 150),
        ui.Rect.fromLTWH(0, 0, 150, 150),
      ],
      area: area,
      occupied: const [],
    );
    expect(r.hasOverlap, isFalse);
    expect(hits(r.rects[0], r.rects[1]), isFalse);
    expect(hits(r.rects[0], r.rects[2]), isFalse);
    expect(hits(r.rects[1], r.rects[2]), isFalse);
  });

  test('放不下：缩小后仍不压；实在不行才标记重叠（不静默叠）', () {
    // 几乎铺满的占用：只能缩小或标记重叠。
    final full = [
      for (var y = 0; y < 600; y += 100)
        for (var x = 0; x < 400; x += 100)
          ui.Rect.fromLTWH(x.toDouble(), y.toDouble(), 100, 100),
    ];
    final r = IntentLayout.placeAll(
      desired: const [ui.Rect.fromLTWH(100, 100, 300, 300)],
      area: area,
      occupied: full,
    );
    // 缩小档生效：结果不大于原尺寸。
    expect(r.rects.first.width, lessThanOrEqualTo(300));
    expect(r.rects.first.height, lessThanOrEqualTo(300));
    // 无论是否仍有重叠，都必须如实标记。
    expect(r.overlapped.length, 1);
  });

  test('结果始终在可落笔区域内', () {
    final r = IntentLayout.placeAll(
      desired: const [ui.Rect.fromLTWH(-200, -200, 500, 900)],
      area: area,
      occupied: const [ui.Rect.fromLTWH(0, 0, 50, 50)],
    );
    final got = r.rects.first;
    expect(got.left, greaterThanOrEqualTo(area.left - 0.01));
    expect(got.top, greaterThanOrEqualTo(area.top - 0.01));
    expect(got.right, lessThanOrEqualTo(area.right + 0.01));
    expect(got.bottom, lessThanOrEqualTo(area.bottom + 0.01));
  });

  test('多元素：整体平移到空位，保持元素间的相对位置', () {
    const occupied = [ui.Rect.fromLTWH(0, 0, 200, 600)]; // 左侧一整条被占
    const a = ui.Rect.fromLTWH(40, 100, 60, 60);
    const b = ui.Rect.fromLTWH(120, 260, 80, 80);
    final r = IntentLayout.placeAll(
        desired: const [a, b], area: area, occupied: occupied);
    expect(r.hasOverlap, isFalse);
    expect(hits(r.rects[0], occupied.first), isFalse);
    expect(hits(r.rects[1], occupied.first), isFalse);
    // 相对位移保持不变（整体平移，而不是各自被推到不同的空位）。
    final before = b.center - a.center;
    final after = r.rects[1].center - r.rects[0].center;
    expect((after - before).distance, lessThan(0.01));
    // 输入顺序不变。
    expect(area.contains(r.rects[0].center), isTrue);
    expect(area.contains(r.rects[1].center), isTrue);
  });

  test('多元素：整体放不下时回退逐个放置，仍互不重叠', () {
    // 右侧被占一大块，两个元素整体放不进剩下的空位 → 回退逐个。
    const occupied = [ui.Rect.fromLTWH(200, 0, 200, 600)];
    const a = ui.Rect.fromLTWH(10, 10, 150, 150);
    const b = ui.Rect.fromLTWH(30, 300, 150, 150);
    final r = IntentLayout.placeAll(
        desired: const [a, b], area: area, occupied: occupied);
    expect(r.hasOverlap, isFalse);
    expect(hits(r.rects[0], r.rects[1]), isFalse);
    expect(hits(r.rects[0], occupied.first), isFalse);
    expect(hits(r.rects[1], occupied.first), isFalse);
  });

  test('确定性：同输入必得同结果', () {
    final a = IntentLayout.placeAll(
      desired: const [ui.Rect.fromLTWH(10, 10, 120, 120)],
      area: area,
      occupied: const [ui.Rect.fromLTWH(0, 0, 80, 80)],
    );
    final b = IntentLayout.placeAll(
      desired: const [ui.Rect.fromLTWH(10, 10, 120, 120)],
      area: area,
      occupied: const [ui.Rect.fromLTWH(0, 0, 80, 80)],
    );
    expect(a.rects, b.rects);
    expect(a.overlapped, b.overlapped);
  });

  test('空输入不崩', () {
    final r = IntentLayout.placeAll(
        desired: const [], area: area, occupied: const []);
    expect(r.rects, isEmpty);
    expect(r.hasOverlap, isFalse);
  });
}
