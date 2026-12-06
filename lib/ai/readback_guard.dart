import 'intent_plan.dart';

/// 数学读板加固：决定是否需要**逐字符重读**。
///
/// 现有 zoom 重读只解决“区域太小看不清”；这里补的是语义一致性：
/// 用户明显在问算式，但模型 readback 里只有数字、没有运算符/未知数
/// （典型失败：把 `3x+6=28` 读成“两个 2，2+2=4”），就必须再读一次。
bool needsStrictMathReadback({
  required IntentPlan plan,
  required String userText,
}) {
  if (!plan.goal.needsReadback) return false;
  final rb = plan.readback;
  if (rb == null || rb.trim().isEmpty) return false;

  final text = '$userText $rb';
  final mathCue = RegExp(r'[0-9]').hasMatch(text) &&
      (RegExp(r'[+\-×÷=]|等于|多少|算|解|竖式|\bx\b|\by\b|\?')
          .hasMatch(text));
  if (!mathCue) return false;

  // readback 里没有任何运算符/未知数：大概率把式子读成了几个孤立数字。
  final hasOp = RegExp(r'[+\-×÷=xXyY?]').hasMatch(rb);
  if (!hasOp) return true;

  // “两个 2”“两个数字”这类描述，是在数个数而不是在转写。
  if (RegExp(r'两个\s*[0-9]|两个数字|两个数').hasMatch(rb)) return true;
  return false;
}

/// 追加到局部放大重读的 user 文本里，要求逐字符转写。
String strictReadbackSuffix() =>
    '\n（先逐字符读这一块：数字、字母、运算符 + - × ÷ = x y ? 都要保留；'
    '看不清的字符写 ?，不要猜成另一个数字。）';
