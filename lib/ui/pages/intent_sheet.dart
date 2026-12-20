import 'package:cupertino_ui/cupertino_ui.dart';

import '../../ai/ai_board_mode.dart';
import '../../ai/visual_lesson_transport.dart' show visualLessonExample;
import '../app_palette.dart';
import '../chrome/chrome.dart';

/// 共用对话入口。发送前显示模式与作用范围，只有「当前板」会读取和修改现有笔迹。
class IntentSheet extends StatefulWidget {
  final bool modelReady;
  final String? modelHost;
  final String initialText;
  final AiBoardMode initialMode;
  final Future<void> Function(String text, AiBoardMode mode) onSubmit;

  final VoidCallback onClose;
  final VoidCallback? onOpenSettings;
  final Future<void> Function()? onOpenSample;
  final Future<void> Function()? onOpenDoodle;

  const IntentSheet({
    super.key,
    required this.modelReady,
    required this.modelHost,
    required this.onSubmit,
    required this.onClose,
    this.initialText = '',
    this.initialMode = AiBoardMode.auto,
    this.onOpenSettings,
    this.onOpenSample,
    this.onOpenDoodle,
  });

  @override
  State<IntentSheet> createState() => _IntentSheetState();
}

class _IntentSheetState extends State<IntentSheet> {
  AppPalette get _p => AppPaletteScope.of(context);

  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initialText);
  late AiBoardMode _selected = widget.initialMode;
  bool _submitting = false;

  AiBoardMode? get _mode =>
      _selected == AiBoardMode.auto ? guessAiBoardMode(_ctrl.text) : _selected;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final q = _ctrl.text.trim();
    final mode = _mode;
    if (_submitting ||
        !widget.modelReady ||
        mode == null ||
        (q.isEmpty && mode != AiBoardMode.edit)) {
      return;
    }
    await _handoff(() => widget.onSubmit(q, mode));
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
          padding: EdgeInsets.fromLTRB(24, 10, 24, 18 + bottom),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const ChromeSheetGrabber(),
                const SizedBox(height: 6),
                SizedBox(
                  height: 44,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('AI 对话',
                            style: TextStyle(
                                color: _p.label,
                                fontSize: 17,
                                fontWeight: FontWeight.w600)),
                      ),
                      _closeButton(),
                    ],
                  ),
                ),
                if (!widget.modelReady) ...[
                  Text(
                    '需要先在设置里配置模型。画图和图解只发送文字；操作当前板需要支持图片的模型。也可以先看离线样例。',
                    style: TextStyle(
                        color: _p.secondaryLabel, fontSize: 12, height: 1.7),
                  ),
                  const SizedBox(height: 14),
                  _secondaryButton('去设置', widget.onOpenSettings),
                ] else ...[
                  CupertinoTextField(
                    key: const Key('intent-input'),
                    controller: _ctrl,
                    autofocus: false,
                    maxLength: 240,
                    placeholder: '画只猫、图解一道题，或整理当前板',
                    style: TextStyle(color: _p.label, fontSize: 16),
                    cursorColor: _p.accent,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 12),
                    decoration: BoxDecoration(
                      color: _p.field,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: _p.fieldBorder),
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _submit(),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final option in AiBoardMode.values)
                        _modeChip(option),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _scopeLine(mode),
                  const SizedBox(height: 8),
                  _primaryButton(
                    mode == AiBoardMode.edit && _ctrl.text.trim().isEmpty
                        ? '智能完善当前板'
                        : '交给 AI',
                    !_submitting &&
                            mode != null &&
                            (_ctrl.text.trim().isNotEmpty ||
                                mode == AiBoardMode.edit)
                        ? _submit
                        : null,
                  ),
                  if (_ctrl.text.trim().isEmpty &&
                      _selected == AiBoardMode.auto)
                    Wrap(children: [
                      _secondaryButton('试试画猫', () => _fill('画一只猫')),
                      _secondaryButton(
                          '试试分数图解', () => _fill(visualLessonExample)),
                    ]),
                  const SizedBox(height: 6),
                ],
                Wrap(alignment: WrapAlignment.center, spacing: 12, children: [
                  if (widget.onOpenSample case final sample?)
                    _secondaryButton('离线板书样例', () => _handoff(sample)),
                  if (widget.onOpenDoodle case final doodle?)
                    _secondaryButton('离线涂鸦', () => _handoff(doodle)),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _fill(String text) => setState(() => _ctrl.text = text);

  Widget _scopeLine(AiBoardMode? mode) {
    final host = widget.modelHost;
    final target = host == null || host.isEmpty ? '已配置端点' : host;
    final text = switch (mode) {
      AiBoardMode.draw => '画图 · 临时板｜只发送文字到 $target，不改原板。',
      AiBoardMode.explain => '图解 · 临时板｜只发送文字到 $target，不改原板。',
      AiBoardMode.edit => '当前板｜会发送板面截图和相关上下文到 $target，落笔后可用工具坞撤销。',
      _ => _ctrl.text.trim().isEmpty
          ? '输入后显示任务类型和发送范围。'
          : '还不确定要怎么处理。请选择模式，或把对象和需求补充完整。',
    };
    return Text(
      text,
      key: const Key('intent-scope'),
      style: TextStyle(color: _p.secondaryLabel, fontSize: 11.5, height: 1.6),
    );
  }

  Widget _modeChip(AiBoardMode mode) {
    final selected = mode == _selected;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        key: ValueKey('intent-mode-${mode.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _selected = mode),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          width: 70,
          decoration: BoxDecoration(
            color: selected ? _p.accentWash : _p.chip,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _p.chipBorder),
          ),
          child:
              Text(mode.label, style: TextStyle(color: _p.label, fontSize: 13)),
        ),
      ),
    );
  }

  Widget _primaryButton(String label, VoidCallback? onTap) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: GestureDetector(
        key: const Key('intent-primary-交给 AI'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 52,
          decoration: BoxDecoration(
            color: onTap == null ? _p.accent.withValues(alpha: 0.4) : _p.accent,
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: Text(label,
              style: TextStyle(
                  color: _p.onAccent,
                  fontSize: 17,
                  fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }

  Widget _secondaryButton(String label, VoidCallback? onTap) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: GestureDetector(
        key: Key('intent-secondary-$label'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Center(
            child: Text(label,
                style: TextStyle(
                    color: onTap == null ? _p.tertiaryLabel : _p.accent,
                    fontSize: 15)),
          ),
        ),
      ),
    );
  }

  Widget _closeButton() {
    return Semantics(
      button: true,
      label: '关闭',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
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
              child: Icon(CupertinoIcons.xmark, size: 16, color: _p.icon),
            ),
          ),
        ),
      ),
    );
  }
}
