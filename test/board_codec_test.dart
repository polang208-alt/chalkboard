import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/engine/stroke.dart';
import 'package:chalkboard_mvp/storage/board_codec.dart';
import 'package:chalkboard_mvp/storage/project_record.dart';

/// 随机笔画工厂：所有数值预先量化到 0.001，保证往返后**逐位相等**
///（ codec 的写入口径就是 q3）。
List<Stroke> randomStrokes(int count, [int seed = 42]) {
  final r = Lcg(seed);
  final colors = [
    const ui.Color(0xFFF6F1E4),
    const ui.Color(0xFFEBD65A),
    const ui.Color(0xFFF2AEC0),
    const ui.Color(0xFFA7C6E9),
  ];
  return List.generate(count, (i) {
    final n = 1 + r.nextInt(40);
    final points = List.generate(
        n,
        (j) => StrokePoint(
              ui.Offset(q3gen(r), q3gen(r)),
              q3gen(r),
            ));
    final eraser = r.nextBool();
    return Stroke(
      StrokeStyle(
        color: colors[r.nextInt(colors.length)],
        size: BoardCodec.q3(q3gen(r) * 12 + 1), // 预量化：保证往返逐位相等
        eraser: eraser,
        thinning: q3gen(r),
        streamline: q3gen(r),
        brush: BrushKind.values[r.nextInt(BrushKind.values.length)],
      ),
      points,
      r.nextBool(),
      author: r.nextBool() ? StrokeAuthor.human : StrokeAuthor.ai,
    );
  });
}

double q3gen(Lcg r) => (r.nextDouble() * 2000 - 1000).roundToDouble() / 1000;

/// 简单可复现 LCG（测试专用，不追求分布质量）。
class Lcg {
  int _s;
  Lcg(this._s);
  double nextDouble() {
    _s = (1103515245 * _s + 12345) & 0x7fffffff;
    return _s / 0x7fffffff;
  }

  bool nextBool() => nextDouble() > 0.5;
  int nextInt(int n) => (nextDouble() * n).floor().clamp(0, n - 1);
}

void expectStrokeEq(Stroke a, Stroke b) {
  expect(a.id, b.id, reason: '稳定 id');
  expect(a.style.color.toARGB32(), b.style.color.toARGB32(), reason: '颜色');
  expect(a.style.size, b.style.size, reason: '笔宽');
  expect(a.style.eraser, b.style.eraser, reason: '板擦标记');
  expect(a.style.thinning, b.style.thinning, reason: 'thinning');
  expect(a.style.streamline, b.style.streamline, reason: 'streamline');
  expect(a.style.brush, b.style.brush, reason: '笔刷');
  expect(a.simulatedPressure, b.simulatedPressure, reason: '压感来源');
  expect(a.author, b.author, reason: '作者');
  expect(a.points.length, b.points.length, reason: '点数');
  for (var i = 0; i < a.points.length; i++) {
    expect(a.points[i].pos.dx, b.points[i].pos.dx, reason: '点 $i x');
    expect(a.points[i].pos.dy, b.points[i].pos.dy, reason: '点 $i y');
    expect(a.points[i].pressure, b.points[i].pressure, reason: '点 $i 压力');
  }
}

void main() {
  test('笔画往返：全字段逐位无损（含量化坐标/压感）', () {
    for (final s in randomStrokes(60)) {
      final back = BoardCodec.strokeFromJson(BoardCodec.strokeToJson(s));
      expectStrokeEq(s, back);
    }
  });

  test('边界：空点列 / 单点 / 板擦 / AI 作者', () {
    final empty = Stroke(
        const StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7, eraser: true),
        [],
        false,
        author: StrokeAuthor.ai);
    expectStrokeEq(
        empty, BoardCodec.strokeFromJson(BoardCodec.strokeToJson(empty)));

    final single = Stroke(
        const StrokeStyle(color: ui.Color(0xFFA7C6E9), size: 4.5),
        [const StrokePoint(ui.Offset(3.25, -8.125), 0.5)],
        true);
    expectStrokeEq(
        single, BoardCodec.strokeFromJson(BoardCodec.strokeToJson(single)));
  });

  test('pts 长度非 3 的倍数 → FormatException（损坏检测）', () {
    expect(
      () => BoardCodec.strokeFromJson(const <String, dynamic>{
        'c': 0xFFF6F1E4,
        'w': 7.0,
        'e': false,
        't': 0.65,
        's': 0.5,
        'p': true,
        'a': 'human',
        'pts': [1.0, 2.0],
      }),
      throwsFormatException,
    );
  });

  test('完整项目往返：板组 + 无限画布 + 相机', () {
    final boards = [
      BoardData(randomStrokes(12), revision: 17),
      BoardData(randomStrokes(3), revision: 4),
      const BoardData([]),
    ];
    final inf = InfiniteData(
        randomStrokes(30, 7), const ui.Offset(-123.456, 789.012), 0.375,
        revision: 9);
    final meta = ProjectMeta(
        id: 'pabc_0001',
        name: '测试项目',
        createdAt: DateTime.fromMillisecondsSinceEpoch(1732800000000),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(1732809999000),
        boardCount: 3,
        strokeCount: 45);
    final rec = ProjectRecord(
        meta: meta, boards: boards, infinite: inf, page: 2, infiniteMode: true);

    final back = BoardCodec.recordFromJson(BoardCodec.recordToJson(rec));
    expect(back.meta.id, meta.id);
    expect(back.page, 2);
    expect(back.infiniteMode, isTrue);
    expect(back.meta.name, meta.name);
    expect(back.meta.createdAt, meta.createdAt);
    expect(back.meta.updatedAt, meta.updatedAt);
    expect(back.boards.length, 3);
    expect(back.infinite, isNotNull);
    expect(back.infinite!.pan.dx, inf.pan.dx);
    expect(back.infinite!.pan.dy, inf.pan.dy);
    expect(back.infinite!.scale, inf.scale);
    expect(back.infinite!.revision, 9);
    expect(back.boards[0].revision, 17);
    expect(back.boards[1].revision, 4);
    for (var i = 0; i < boards.length; i++) {
      expect(back.boards[i].strokes.length, boards[i].strokes.length);
      for (var j = 0; j < boards[i].strokes.length; j++) {
        expectStrokeEq(boards[i].strokes[j], back.boards[i].strokes[j]);
      }
    }
    for (var j = 0; j < inf.strokes.length; j++) {
      expectStrokeEq(inf.strokes[j], back.infinite!.strokes[j]);
    }
  });

  test('无无限画布（null）往返', () {
    final rec = ProjectRecord(
        meta: ProjectMeta(
            id: 'x',
            name: 'n',
            createdAt: DateTime.fromMillisecondsSinceEpoch(1),
            updatedAt: DateTime.fromMillisecondsSinceEpoch(2),
            boardCount: 1,
            strokeCount: 0),
        boards: [const BoardData([])]);
    final back = BoardCodec.recordFromJson(BoardCodec.recordToJson(rec));
    expect(back.infinite, isNull);
    expect(back.boards.length, 1);
    expect(back.page, 0); // 缺省页码
    expect(back.infiniteMode, isNull); // 旧记录：交给全局偏好兜底
  });

  test('meta 计数由正文推导（不信索引副本）', () {
    final rec = ProjectRecord(
        meta: ProjectMeta(
            id: 'x',
            name: 'n',
            createdAt: DateTime.fromMillisecondsSinceEpoch(1),
            updatedAt: DateTime.fromMillisecondsSinceEpoch(2),
            boardCount: 0,
            strokeCount: 999), // 故意写错
        boards: [BoardData(randomStrokes(5)), BoardData(randomStrokes(4))],
        infinite: InfiniteData(randomStrokes(6, 9), ui.Offset.zero, 1.0));
    final back = BoardCodec.recordFromJson(BoardCodec.recordToJson(rec));
    expect(back.meta.boardCount, 2);
    expect(back.meta.strokeCount, 15);
  });

  test('量化口径：任意输入误差 ≤0.001，-0.0 归一化', () {
    expect(BoardCodec.q3(12.34567), 12.346);
    expect(BoardCodec.q3(-0.0000001), 0.0);
    expect(BoardCodec.q3(-0.0004), 0.0); // 就近归零
    expect(BoardCodec.q3(double.nan), 0.0);
    expect(BoardCodec.q3(double.infinity), 0.0);
    final s = Stroke(const StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7),
        [const StrokePoint(ui.Offset(0.1234567, -9.87654321), 0.5555)], true);
    final back = BoardCodec.strokeFromJson(BoardCodec.strokeToJson(s));
    expect((back.points[0].pos.dx - 0.1234567).abs(), lessThan(0.0011));
    expect((back.points[0].pos.dy - -9.87654321).abs(), lessThan(0.0011));
    expect((back.points[0].pressure - 0.5555).abs(), lessThan(0.0006));
  });

  test('fmt 版本守卫：未知版本抛 FormatException', () {
    expect(
      () => BoardCodec.recordFromJson(const <String, dynamic>{
        'fmt': 99,
        'id': 'x',
        'name': 'n',
        'createdAt': 1,
        'updatedAt': 1,
        'boards': [],
      }),
      throwsFormatException,
    );
  });

  test('v1 旧数据无损读入：补稳定 id，revision 归零，下次写 v2', () {
    final v1 = <String, dynamic>{
      'fmt': 1,
      'id': 'legacy',
      'name': '旧项目',
      'createdAt': 1732800000000,
      'updatedAt': 1732800000000,
      'boards': [
        {
          'strokes': [
            {
              'c': 0xFFF6F1E4,
              'w': 7.0,
              'e': false,
              't': 0.65,
              's': 0.5,
              'p': true,
              'a': 'human',
              'pts': [1.0, 2.0, 0.5, 3.0, 4.0, 0.5],
            },
          ],
        },
      ],
    };
    final rec = BoardCodec.recordFromJson(v1);
    final stroke = rec.boards.single.strokes.single;
    expect(stroke.id, isNotEmpty);
    expect(rec.boards.single.revision, 0);

    final v2 = BoardCodec.recordToJson(rec);
    expect(v2['fmt'], BoardCodec.fmt);
    final board = (v2['boards'] as List).single as Map<String, dynamic>;
    expect(board['rev'], 0);
    final s = (board['strokes'] as List).single as Map<String, dynamic>;
    expect(s['id'], stroke.id);
  });

  group('笔刷字段', () {
    test('经典粉笔不落盘（保持旧文件体积）；粉笔感落盘并往返', () {
      final classic = Stroke(
          const StrokeStyle(color: ui.Color(0xFFF6F1E4), size: 7),
          [const StrokePoint(ui.Offset(1, 2), 0.5)],
          true);
      expect(BoardCodec.strokeToJson(classic).containsKey('b'), isFalse);

      final dry = Stroke(
          const StrokeStyle(
              color: ui.Color(0xFFF6F1E4), size: 7, brush: BrushKind.chalkDry),
          [const StrokePoint(ui.Offset(1, 2), 0.5)],
          true);
      final j = BoardCodec.strokeToJson(dry);
      expect(j['b'], 'chalk_dry');
      expect(BoardCodec.strokeFromJson(j).style.brush, BrushKind.chalkDry);
    });

    test('旧数据没有 b 字段 → 经典粉笔（历史项目观感不变）', () {
      final s = BoardCodec.strokeFromJson(const <String, dynamic>{
        'c': 0xFFF6F1E4,
        'w': 7.0,
        'e': false,
        't': 0.65,
        's': 0.5,
        'p': true,
        'a': 'human',
        'pts': [1.0, 2.0, 0.5],
      });
      expect(s.style.brush, BrushKind.chalk);
    });

    test('未知 / 坏 b 值 → 经典粉笔（不抛异常）', () {
      for (final raw in <Object?>[null, 'pencil', 42, <String>['x']]) {
        final s = BoardCodec.strokeFromJson(<String, dynamic>{
          'c': 0xFFF6F1E4,
          'w': 7.0,
          'b': raw,
          'pts': [1.0, 2.0, 0.5],
        });
        expect(s.style.brush, BrushKind.chalk, reason: 'raw=$raw');
      }
    });
  });

  group('坐标边界防护', () {
    Map<String, dynamic> strokeJson(List<double> pts) => <String, dynamic>{
          'c': 0xFFF6F1E4,
          'w': 7.0,
          'e': false,
          'p': true,
          'a': 'human',
          'pts': pts,
        };

    test('越界 / 非有限坐标 → FormatException（防止空间网格键爆炸）', () {
      expect(() => BoardCodec.strokeFromJson(strokeJson([1e12, 0.0, 0.5])),
          throwsFormatException);
      expect(() => BoardCodec.strokeFromJson(strokeJson([0.0, -2e5, 0.5])),
          throwsFormatException);
      expect(
          () => BoardCodec.strokeFromJson(strokeJson([double.nan, 0.0, 0.5])),
          throwsFormatException);
      expect(
          () => BoardCodec.strokeFromJson(
              strokeJson([0.0, 0.0, double.infinity])),
          throwsFormatException);
      // 正常范围仍可解析
      expect(BoardCodec.strokeFromJson(strokeJson([-1e4, 1e4, 0.5])).points,
          hasLength(1));
    });

    test('docFromJson 跳过单条坏笔画，不影响同板其它笔画', () {
      final good = strokeJson([0.0, 0.0, 0.5, 10.0, 10.0, 0.5]);
      final bad = strokeJson([1e12, 0.0, 0.5, 1e12, 1.0, 0.5]);
      final list = BoardCodec.docFromJson(<String, dynamic>{
        'strokes': [good, bad],
      });
      expect(list, hasLength(1));
    });
  });
}
