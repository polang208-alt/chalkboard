/// 长除法（竖式除法）的行规划：纯字符串/列号，不含笔画。
///
/// 只支持**正整数**，且被除数 ≥ 除数（否则退化为普通文本）。
/// 输出按行给出文本与起始列，排版层负责字宽与横线：
///
/// ```text
///       2 4
///    ┌───────
/// 1 2 ) 2 8 8
///       2 4
///       ─────
///         4 8
///         4 8
///         ─────
///           0
/// ```
///
/// 约定：列号 0..m-1 是除数，[bracketCol] 是竖线所在列，被除数从
/// [dividendStartCol] 开始；每一步的余数行会**带上落下的下一位**，
/// 与课本写法一致。
class LongDivisionPlan {
  final int cols;
  final List<LdRow> rows;

  /// 在第 [LdRule.afterRow] 行之后画横线，列范围 [startCol, endCol]。
  final List<LdRule> rules;

  final int bracketCol;
  final int quotientRow;
  final int dividendRow;
  final int divisorStartCol;
  final String divisor;

  const LongDivisionPlan({
    required this.cols,
    required this.rows,
    required this.rules,
    required this.bracketCol,
    required this.quotientRow,
    required this.dividendRow,
    required this.divisorStartCol,
    required this.divisor,
  });

  static final RegExp _int = RegExp(r'^\d+$');

  static LongDivisionPlan? build(
    String a,
    String b, {
    void Function(String message)? warn,
  }) {
    if (!_int.hasMatch(a) || !_int.hasMatch(b)) {
      warn?.call('长除法只支持非负整数，已按普通文本排');
      return null;
    }
    final dividend = BigInt.parse(a);
    final divisor = BigInt.parse(b);
    if (divisor == BigInt.zero) {
      warn?.call('长除法的除数不能为 0，已按普通文本排');
      return null;
    }
    if (dividend < divisor) {
      warn?.call('被除数小于除数，长除法已按普通文本排');
      return null;
    }

    final digits = a.split('').map(int.parse).toList();
    final m = b.length;
    final bracket = m + 1;
    final dividendStart = bracket + 1;
    final cols = dividendStart + digits.length;

    final rows = <LdRow>[];
    final rules = <LdRule>[];
    rows.add(const LdRow('', 0, LdRowKind.quotient)); // 占位，稍后回填
    rows.add(LdRow(a, dividendStart, LdRowKind.dividend));

    final quotientDigits = <int>[];
    var quotientStart = -1;
    var cur = BigInt.zero;
    var started = false;

    for (var i = 0; i < digits.length; i++) {
      cur = cur * BigInt.from(10) + BigInt.from(digits[i]);
      final q = (cur ~/ divisor).toInt();
      final rem = cur % divisor;
      final col = dividendStart + i;

      if (q > 0 || started) {
        if (!started) {
          started = true;
          quotientStart = col;
        }
        quotientDigits.add(q);

        if (q > 0) {
          final product = (divisor * BigInt.from(q)).toString();
          final productStart = col - (product.length - 1);
          rows.add(LdRow(product, productStart, LdRowKind.product));

          final remText = rem.toString();
          final next = i + 1 < digits.length ? digits[i + 1].toString() : '';
          final restText = '$remText$next';
          final restStart = col - (remText.length - 1);
          rows.add(LdRow(restText, restStart, LdRowKind.remainder));

          rules.add(LdRule(
            rows.length - 2, // 产品行之后
            productStart,
            restStart + restText.length - 1,
          ));
        }
      }
      cur = rem;
    }

    rows[0] = LdRow(quotientDigits.join(), quotientStart, LdRowKind.quotient);

    return LongDivisionPlan(
      cols: cols,
      rows: rows,
      rules: rules,
      bracketCol: bracket,
      quotientRow: 0,
      dividendRow: 1,
      divisorStartCol: 0,
      divisor: b,
    );
  }
}

enum LdRowKind { quotient, dividend, product, remainder }

class LdRow {
  final String text;
  final int startCol;
  final LdRowKind kind;
  const LdRow(this.text, this.startCol, this.kind);
}

class LdRule {
  final int afterRow;
  final int startCol;
  final int endCol;
  const LdRule(this.afterRow, this.startCol, this.endCol);
}
