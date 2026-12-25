import 'dart:async' show Timer;

import 'package:cupertino_ui/cupertino_ui.dart';

import '../../ai/ai_board_mode.dart';
import '../../ai/visual_lesson_transport.dart' show visualLessonExample;
import '../app_palette.dart';
import '../chrome/chrome.dart';
import '../pressable.dart';
import '../readable_width.dart';

/// AI 对话面板（聊天式）：问候 + 快捷建议 + 类型分段 + 一行发送范围 + 输入框。
///
/// 三种类型都落在**当前板**上，区别只在发送范围：画图 / 图解只发文字，
/// 只有「当前板」会发送板面截图与相关上下文。意图不明确时不发送。
///
/// 类型停在「自动」时，可由路由端点预判（[onPreflight]）：预判有结论就按它显示
/// 发送范围，用户随时可以手动改；提交时把面板上显示的范围原样交给调用方。
class IntentSheet extends StatefulWidget {
  const IntentSheet({
    super.key,
    required this.modelReady,
    required this.modelHost,
    required this.onSubmit,
    required this.onClose,
    this.initialText = '',
    this.initialMode = AiBoardMode.auto,
    this.onOpenSettings,
    this.onPreflight,
  });

  final bool modelReady;
  final String? modelHost;
  final String initialText;
  final AiBoardMode initialMode;

  /// 提交：调用方接手全流程（规划 / 落笔），面板随后关闭。
  ///
  /// [explicit]：用户手动选过类型（false = 仍是「自动」，类型来自预判）。
  /// [needsBoard]：面板上显示的发送范围是否包含板面（只有「自动」+ 预判说
  /// 不涉及板上内容时才是 false）——调用方照此发送，不另行改判。
  final Future<void> Function(String text, AiBoardMode mode,
      {required bool explicit, required bool needsBoard}) onSubmit;

  /// 预判（可选）：输入停顿后问一次路由端点，回复
  /// `{'mode': 'draw'|'explain'|'edit'|null, 'needsBoard': bool}`；null = 没结论
  /// （未配置 / 失败 / 拿不准），此时按本地规则显示。
  final Future<Map<String, Object?>?> Function(String text)? onPreflight;

  final VoidCallback onClose;
  final VoidCallback? onOpenSettings;

  @override
  State<IntentSheet> createState() => _IntentSheetState();
}

class _IntentSheetState extends State<IntentSheet> {
  AppPalette get _p => AppPaletteScope.of(context);

  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initialText);
  late AiBoardMode _selected = widget.initialMode;
  bool _submitting = false;

  // 路由端点的预判：只在「自动」下参与；没配 / 失败 / 拿不准时保持 null。
  AiBoardMode? _remoteMode;
  bool _remoteNeedsBoard = true;
  Timer? _preflightTimer;
  int _preflightSeq = 0;

  /// 手动选择 > 预判（置信度够） > 本地规则。
  AiBoardMode? get _mode {
    if (_selected != AiBoardMode.auto) return _selected;
    return _remoteMode ?? guessAiBoardMode(_ctrl.text);
  }

  bool get _explicit => _selected != AiBoardMode.auto;

  /// 发送范围是否包含板面：手动选「当前板」一定发；自动时听预判的（没结论就发）。
  bool get _needsBoard => _explicit || _remoteNeedsBoard;

  bool get _canSend =>
      !_submitting &&
      widget.modelReady &&
      _mode != null &&
      _ctrl.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (_ctrl.text.trim().isNotEmpty) _schedulePreflight();
  }

  @override
  void dispose() {
    _preflightTimer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final mode = _mode;
    if (!_canSend || mode == null) return;
    _preflightTimer?.cancel();
    _preflightSeq++; // 在途的预判结果不再采纳：提交以此刻显示的范围为准
    final text = _ctrl.text.trim();
    final explicit = _explicit;
    final needsBoard = _needsBoard;
    await _handoff(() => widget.onSubmit(text, mode,
        explicit: explicit, needsBoard: needsBoard));
  }

  /// 「完善当前板」：面板里的显式动作，与长按 AI 钮是同一件事。
  Future<void> _enhance() async {
    if (_submitting || !widget.modelReady) return;
    await _handoff(() => widget.onSubmit('', AiBoardMode.edit,
        explicit: true, needsBoard: true));
  }

  Future<void> _handoff(Future<void> Function() action) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      await action();
      if (mounted) widget.onClose();
    } catch (_) {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _fill(String text, AiBoardMode mode) {
    setState(() {
      _ctrl.text = text;
      _selected = mode;
    });
    _schedulePreflight();
  }

  /// 文字变了：旧预判作废，停顿 400ms 后按新文字再问一次。
  void _onTextChanged() {
    setState(() {
      _remoteMode = null;
      _remoteNeedsBoard = true;
    });
    _schedulePreflight();
  }

  void _selectMode(AiBoardMode mode) {
    setState(() {
      _selected = mode;
      _remoteMode = null;
      _remoteNeedsBoard = true;
    });
    _schedulePreflight();
  }

  void _schedulePreflight() {
    _preflightTimer?.cancel();
    final seq = ++_preflightSeq;
    final preflight = widget.onPreflight;
    if (preflight == null || _explicit) return;
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    _preflightTimer = Timer(
        const Duration(milliseconds: 400), () => _preflight(seq, preflight, text));
  }

  Future<void> _preflight(
    int seq,
    Future<Map<String, Object?>?> Function(String) preflight,
    String text,
  ) async {
    if (!mounted || seq != _preflightSeq) return;
    Map<String, Object?>? res;
    try {
      res = await preflight(text);
    } catch (_) {
      res = null;
    }
    // 期间文字或类型又变了：这份结论已经过期，丢掉。
    if (!mounted || seq != _preflightSeq || _ctrl.text.trim() != text) return;
    setState(() {
      _remoteMode = _remoteModeOf(res?['mode']);
      _remoteNeedsBoard = res?['needsBoard'] as bool? ?? true;
    });
  }

  static AiBoardMode? _remoteModeOf(Object? name) {
    for (final m in AiBoardMode.values) {
      if (m.name == name && m != AiBoardMode.auto) return m;
    }
    return null; // unclear / 不认识的取值
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    // showCupertinoModalPopup 不会自己避开键盘：整体抬到键盘上方，
    // 并限制高度，让内部 SingleChildScrollView 接管（小屏/横屏也可用）。
    final maxHeight = (MediaQuery.sizeOf(context).height - keyboard - 24)
        .clamp(0.0, double.infinity)
        .toDouble();
    final mode = _mode;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: keyboard),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: ChromeSheetSurface(
          color: _p.sheet,
          padding: EdgeInsets.fromLTRB(20, 10, 20, 14 + bottom),
          child: ReadableWidth(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ChromeSheetGrabber(),
                  const SizedBox(height: 8),
                  _header(),
                  const SizedBox(height: 14),
                  _greeting(),
                  const SizedBox(height: 14),
                  if (widget.modelReady) ...[
                    _suggestions(),
                    const SizedBox(height: 14),
                    _modeBar(),
                    const SizedBox(height: 8),
                    _scopeLine(mode),
                    const SizedBox(height: 14),
                    _composer(),
                  ] else
                    _textButton('去设置', widget.onOpenSettings,
                        key: 'intent-secondary-去设置'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        children: [
          Icon(CupertinoIcons.sparkles, size: 20, color: _p.ai),
          const SizedBox(width: 8),
          Expanded(
            child: Text('AI 对话',
                style: TextStyle(
                    color: _p.label,
                    fontSize: 17,
                    fontWeight: FontWeight.w600)),
          ),
          Semantics(
            button: true,
            label: '关闭',
            child: Pressable(
              key: const Key('intent-close'),
              onTap: widget.onClose,
              child: SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: _p.iconButton,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(CupertinoIcons.xmark, size: 15, color: _p.icon),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _greeting() {
    final text = widget.modelReady
        ? '你好！有什么可以帮你的吗？'
        : '需要先在设置里配置模型。画图和图解只发送文字；操作当前板需要支持图片的模型。';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _BotAvatar(color: _p.ai),
        const SizedBox(width: 10),
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: _p.chip,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(text,
                style:
                    TextStyle(color: _p.label, fontSize: 15, height: 1.4)),
          ),
        ),
      ],
    );
  }

  Widget _suggestions() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _p.chip.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('你可以试试：',
              style: TextStyle(
                  color: _p.label,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 8,
            children: [
              _suggestion(
                '完善当前板',
                CupertinoIcons.sparkles,
                'intent-suggest-enhance',
                _enhance,
              ),
              _suggestion(
                '画一只猫',
                CupertinoIcons.pencil,
                'intent-suggest-draw',
                () => _fill('画一只猫', AiBoardMode.draw),
              ),
              _suggestion(
                '图解分数',
                CupertinoIcons.sum,
                'intent-suggest-explain',
                () => _fill(visualLessonExample, AiBoardMode.explain),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _suggestion(
    String label,
    IconData icon,
    String key,
    VoidCallback onTap,
  ) {
    return Semantics(
      button: true,
      label: label,
      child: Pressable(
        key: Key(key),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: _p.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _p.chipBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: _p.ai),
              const SizedBox(width: 4),
              Flexible(
                child: ExcludeSemantics(
                  child: Text(label,
                      style: TextStyle(color: _p.label, fontSize: 13.5)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 类型分段：自己画（两端后端一致，测试可按 key 点选）。
  Widget _modeBar() {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: _p.track,
        borderRadius: BorderRadius.circular(11),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final m in AiBoardMode.values)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: m == _selected,
                  label: '${m.label}${m == _selected ? '，已选中' : ''}'
                      '${m == AiBoardMode.auto && m == _selected && _mode != null && _mode != AiBoardMode.auto ? '，当前识别为${_mode!.label}' : ''}',
                  child: Pressable(
                    key: ValueKey('intent-mode-${m.name}'),
                    onTap: () => _selectMode(m),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 7),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color:
                            m == _selected ? _p.thumb : const Color(0x00000000),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: ExcludeSemantics(
                        child: Text(
                          m.label,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: m == _selected
                                ? _p.label
                                : _p.secondaryLabel,
                            fontSize: 13.5,
                            fontWeight: m == _selected
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _scopeLine(AiBoardMode? mode) {
    final host = widget.modelHost;
    final target = host == null || host.isEmpty ? '已配置端点' : host;
    final text = switch (mode) {
      AiBoardMode.draw => '画图｜只发送文字到 $target，画在当前板，可撤销。',
      AiBoardMode.explain => '图解｜只发送文字到 $target，画在当前板，可撤销。',
      AiBoardMode.edit => _needsBoard
          ? '当前板｜会发送板面截图和相关上下文到 $target，落笔后可用工具坞撤销。'
          : '当前板｜只发送这句话到 $target（不涉及板上内容，不发送截图），'
              '落笔后可用工具坞撤销。',
      _ => _ctrl.text.trim().isEmpty
          ? '输入后显示任务类型和发送范围。'
          : '还不确定要怎么处理。请选择类型，或把对象和需求补充完整。',
    };
    return Text(
      text,
      key: const Key('intent-scope'),
      style: TextStyle(color: _p.secondaryLabel, fontSize: 13, height: 1.5),
    );
  }

  Widget _composer() {
    final enabled = _canSend;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
      decoration: BoxDecoration(
        color: _p.field,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: _p.fieldBorder),
      ),
      child: Row(
        // 多行时发送钮贴底，不跟着第一行文字跑。
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: CupertinoTextField(
              key: const Key('intent-input'),
              controller: _ctrl,
              autofocus: true,
              maxLength: 240,
              // 多行输入：随文字长高，最多 5 行，再多就在框内滚动。
              minLines: 1,
              maxLines: 5,
              keyboardType: TextInputType.multiline,
              placeholder: '输入你的问题…',
              placeholderStyle:
                  TextStyle(color: _p.tertiaryLabel, fontSize: 15),
              style: TextStyle(color: _p.label, fontSize: 15, height: 1.35),
              cursorColor: _p.accent,
              decoration: const BoxDecoration(),
              padding: const EdgeInsets.symmetric(vertical: 10),
              // 回车换行；发送用右侧按钮（多行输入没有「回车即发送」）。
              textInputAction: TextInputAction.newline,
              onChanged: (_) => _onTextChanged(),
            ),
          ),
          const SizedBox(width: 6),
          Semantics(
            button: true,
            enabled: enabled,
            label: '发送',
            child: Pressable(
              key: const Key('intent-send'),
              onTap: enabled ? _submit : null,
              child: SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: enabled
                          ? _p.accentFill
                          : _p.accentFill.withValues(alpha: 0.35),
                    ),
                    child: Icon(CupertinoIcons.arrow_up,
                        size: 18, color: _p.onAccent),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _textButton(String label, VoidCallback? onTap, {String? key}) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: Pressable(
        key: key == null ? null : Key(key),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Center(
              child: Text(label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: onTap == null ? _p.tertiaryLabel : _p.accent,
                      fontSize: 15)),
            ),
          ),
        ),
      ),
    );
  }
}

/// 助手头像：AI 身份色圆底 + 白色机器人脸（纯几何，不依赖图标字体）。
class _BotAvatar extends StatelessWidget {
  const _BotAvatar({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color, color.withValues(alpha: 0.72)],
        ),
      ),
      child: CustomPaint(painter: _BotFacePainter(color)),
    );
  }
}

class _BotFacePainter extends CustomPainter {
  const _BotFacePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final white = Paint()..color = const Color(0xFFFFFFFF);
    final ink = Paint()..color = color;
    final cx = size.width / 2;
    final cy = size.height / 2;
    // 天线
    canvas.drawLine(Offset(cx, cy - 12), Offset(cx, cy - 8), white);
    canvas.drawCircle(Offset(cx, cy - 12.5), 1.6, white);
    // 头
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(cx, cy + 1), width: 19, height: 15),
        const Radius.circular(4.5),
      ),
      white,
    );
    // 眼睛
    canvas.drawCircle(Offset(cx - 4.2, cy), 1.9, ink);
    canvas.drawCircle(Offset(cx + 4.2, cy), 1.9, ink);
  }

  @override
  bool shouldRepaint(covariant _BotFacePainter oldDelegate) =>
      oldDelegate.color != color;
}
