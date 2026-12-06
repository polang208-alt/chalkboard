import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/vertical_arith.dart';

void main() {
  test('竖式加法：右对齐两行 + 一格结果', () {
    final va = VerticalArith.build('vadd', '99', '1')!;
    expect(va.rows, ['99', '1', '100']);
    expect(va.ruleAfter, [1]);
  });

  test('竖式减法：带减号；结果为负也照实写', () {
    expect(VerticalArith.build('vsub', '100', '45')!.rows,
        ['100', '-45', '55']);
    expect(VerticalArith.build('vsub', '5', '8')!.rows, ['5', '-8', '-3']);
  });

  test('竖式乘法：分积按位左移，跳过乘数为 0 的位', () {
    final va = VerticalArith.build('vmul', '123', '45')!;
    expect(va.rows, ['123', '×45', '615', '4920', '5535']);
    expect(va.ruleAfter, [1, 3]);

    expect(VerticalArith.build('vmul', '100', '405')!.rows,
        ['100', '×405', '500', '40000', '40500']);
  });

  test('一位数乘法只有一条横线', () {
    final va = VerticalArith.build('vmul', '99', '9')!;
    expect(va.rows, ['99', '×9', '891']);
    expect(va.ruleAfter, [1]);
  });

  test('乘数为 0：保留一行 0，不生成空竖式', () {
    expect(VerticalArith.build('vmul', '7', '0')!.rows, ['7', '×0', '0']);
    expect(VerticalArith.build('vmul', '7', '00')!.rows, ['7', '×00', '0', '0']);
  });

  test('小数与负数输入降级（返回 null + 告警）', () {
    var warned = 0;
    expect(
        VerticalArith.build('vadd', '1.5', '2',
            warn: (_) => warned++),
        isNull);
    expect(VerticalArith.build('vmul', '-3', '2'), isNull);
    expect(warned, 1);
  });

  test('大整数用 BigInt，不丢精度', () {
    final va = VerticalArith.build('vmul', '99999999999', '99999999999')!;
    expect(va.rows.last, '9999999999800000000001');
  });
}
