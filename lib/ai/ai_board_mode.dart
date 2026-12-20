/// 路由只决定任务和数据范围，不联网，也不替用户猜不明确的修改目标。
enum AiBoardMode {
  auto('自动'),
  draw('画图'),
  explain('图解'),
  edit('当前板');

  const AiBoardMode(this.label);
  final String label;

  static AiBoardMode fromName(Object? name) =>
      values.firstWhere((mode) => mode.name == name, orElse: () => auto);
}

final _edit = RegExp(r'续写|纠错|整理|美化|完善|标注|框出|圈出|划线|下划线|移到|重排|写');
final _editLead = RegExp(r'^(?:(?:请|帮我|给我)\s*)*(?:续写|纠错|整理|美化|完善|写)');
final _boardRef =
    RegExp(r'当前板|这[块张页]板|板上|这段|这一步|这道题|这个图|我画的|这里|右上角|右下角|左上角|左下角|在[上下]面');
final _explain = RegExp(r'讲解|解释|讲清楚|讲明白|用图讲|图解|为什么|为何|怎么推导|如何推导|证明');
final _draw = RegExp(r'^(?:(?:请|帮我|给我)\s*)*(?:画|绘制|素描|勾勒)');

AiBoardMode? guessAiBoardMode(String input) {
  final text = input.trim();
  if (text.isEmpty) return null;
  final refersToBoard = _boardRef.hasMatch(text);
  final explains = _explain.hasMatch(text);
  if (explains) return refersToBoard ? null : AiBoardMode.explain;
  if (_draw.hasMatch(text)) {
    return refersToBoard ? AiBoardMode.edit : AiBoardMode.draw;
  }
  if (_editLead.hasMatch(text) ||
      (refersToBoard && _edit.hasMatch(text)) ||
      RegExp(r'^(?:帮我)?把重点(?:框出|圈出)').hasMatch(text)) {
    return AiBoardMode.edit;
  }
  // “这个为什么”“房子”等没有说清任务，不推断为可以向外发送原黑板。
  return null;
}
