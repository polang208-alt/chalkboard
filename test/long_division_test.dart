import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/long_division.dart';

void main() {
  test('288 ÷ 12：商/被除数/分步积与余数，带落下的下一位', () {
    final p = LongDivisionPlan.build('288', '12')!;
    expect(p.bracketCol, 3);
    expect(p.divisorStartCol, 0);
    expect(p.divisor, '12');
    expect(p.cols, 7);

    String row(int i) => '${p.rows[i].text}@${p.rows[i].startCol}';
    expect(row(0), '24@5'); // 商
    expect(row(1), '288@4'); // 被除数
    expect(row(2), '24@4'); // 第一步积
    expect(row(3), '48@5'); // 余 4 + 落下 8
    expect(row(4), '48@5');
    expect(row(5), '0@6');

    expect(p.rules.map((r) => '${r.afterRow}:${r.startCol}-${r.endCol}'),
        ['2:4-6', '4:5-6']);
  });

  test('100 ÷ 7：商 14 余 2', () {
    final p = LongDivisionPlan.build('100', '7')!;
    expect(p.rows[0].text, '14');
    expect(p.rows[0].startCol, 4);
    expect(p.rows.last.text, '2');
    expect(p.rows.last.startCol, 5);
  });

  test('整除：最后余数行是 0', () {
    final p = LongDivisionPlan.build('12', '12')!;
    expect(p.rows[0].text, '1');
    expect(p.rows.last.text, '0');
  });

  test('被除数小于除数 / 除数为 0 / 小数：降级并告警', () {
    var warnings = <String>[];
    expect(LongDivisionPlan.build('3', '12', warn: warnings.add), isNull);
    expect(LongDivisionPlan.build('12', '0', warn: warnings.add), isNull);
    expect(LongDivisionPlan.build('12.5', '2', warn: warnings.add), isNull);
    expect(warnings.length, 3);
  });

  test('商里出现 0 时不生成空白步骤', () {
    // 102 ÷ 30 = 3 余 12；商的个位是 0，不应该画 0×30 的产品行。
    final p = LongDivisionPlan.build('102', '30')!;
    expect(p.rows[0].text, '3');
    expect(p.rules.length, 1);
  });
}
