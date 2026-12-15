import 'intent_plan.dart';

/// 一轮 AI 操作的摘要：给下一轮请求当上下文。
///
/// 用户接着说「再改一下」「大一点」时，模型需要知道上一轮用户说了什么、
/// 做了什么、结果如何——否则只能把新话当全新请求。
class IntentTurn {
  /// 用户这一轮说的话（长按「智能完善」时为空串）。
  final String userText;
  final IntentGoal goal;
  final String understanding;
  final List<String> summary;
  final List<String> warnings;
  final bool fromLocal;

  const IntentTurn({
    required this.userText,
    required this.goal,
    required this.understanding,
    this.summary = const [],
    this.warnings = const [],
    this.fromLocal = false,
  });

  /// 一行摘要（送进 prompt）。
  String get promptLine {
    final who = userText.trim().isEmpty
        ? '（长按智能完善）'
        : '「${_clip(userText, 40)}」';
    final what = summary.isEmpty ? '（未落笔）' : summary.join('；');
    final local = fromLocal ? '（本地规则）' : '';
    return '$who → ${goal.label}$local：${_clip(what, 90)}';
  }
}

/// 会话历史：只保留最近 [maxTurns] 轮，内存态（不写盘，切换项目清空）。
class IntentHistory {
  static const int maxTurns = 3;

  final List<IntentTurn> _turns = [];

  List<IntentTurn> get turns => List.unmodifiable(_turns);

  void add(IntentTurn turn) {
    _turns.add(turn);
    while (_turns.length > maxTurns) {
      _turns.removeAt(0);
    }
  }

  void clear() => _turns.clear();

  /// 送进 prompt 的多行摘要（无历史返回空串）。
  String get promptText {
    if (_turns.isEmpty) return '';
    final b = StringBuffer();
    for (var i = 0; i < _turns.length; i++) {
      b.writeln('${i + 1}. ${_turns[i].promptLine}');
    }
    return b.toString().trimRight();
  }
}

String _clip(String s, int max) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > max ? '${t.substring(0, max)}…' : t;
}
