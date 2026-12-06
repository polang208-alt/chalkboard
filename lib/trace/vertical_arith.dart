/// 竖式算术的行规划（纯字符串逻辑，不含笔画/排版）。
///
/// 只处理**非负整数**（BigInt，避免 web 端 53 位精度问题）：
/// - `vadd` / `vsub`：两行操作数 + 横线 + 结果（减法带 `-` 号）；
/// - `vmul`：两行操作数 + 横线 + 各分积（按乘数位左移）+ 横线 + 总和。
///
/// [rows] 从顶到底排列，[ruleAfter] 是"在第 i 行之后画横线"的下标。
/// 排版层负责右对齐、列宽与笔画；本类只保证**行内容与顺序**可单测。
class VerticalArith {
  final List<String> rows;

  /// 在这些行下标之后画横线（0 基，含）。
  final List<int> ruleAfter;

  const VerticalArith._(this.rows, this.ruleAfter);

  static final RegExp _int = RegExp(r'^\d+$');

  /// 不支持（小数/负数/溢出格式）时返回 null，调用方降级为普通文本。
  static VerticalArith? build(
    String op,
    String a,
    String b, {
    void Function(String message)? warn,
  }) {
    if (!_int.hasMatch(a) || !_int.hasMatch(b)) {
      warn?.call('竖式只支持非负整数，已按普通文本排');
      return null;
    }
    final x = BigInt.parse(a);
    final y = BigInt.parse(b);
    switch (op) {
      case 'vadd':
        return VerticalArith._(
          [a, b, (x + y).toString()],
          const [1],
        );
      case 'vsub':
        final d = x - y;
        return VerticalArith._(
          [a, '-$b', d.toString()],
          const [1],
        );
      case 'vmul':
        final product = x * y;
        final digits = b.split('');
        if (digits.length == 1) {
          return VerticalArith._([a, '×$b', product.toString()], const [1]);
        }
        // 多位数乘法：跳过乘数为 0 的位（那一行全是 0，写出来只是噪声）。
        final partials = <String>[];
        for (var i = 0; i < digits.length; i++) {
          final d = int.parse(digits[digits.length - 1 - i]);
          if (d == 0) continue;
          partials.add('${x * BigInt.from(d)}${'0' * i}');
        }
        if (partials.isEmpty) partials.add('0');
        return VerticalArith._(
          [a, '×$b', ...partials, product.toString()],
          [1, 1 + partials.length],
        );
      default:
        return null;
    }
  }
}
