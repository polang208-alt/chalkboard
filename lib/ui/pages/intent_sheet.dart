import 'package:cupertino_ui/cupertino_ui.dart';

import '../chalk_theme.dart';

/// 「让 AI 接过画笔」输入 sheet。
///
/// 交互只有一步：填需求 → 交给 AI → **弹窗关闭**，AI 自己看板面、规划、落笔。
/// 不再有「卡片 + 落笔」二次确认——撤销入口本来就在（「撤销 AI 修改」），
/// 多一次点击只是把用户留在弹窗里干等。过程与结果都走顶部状态条：
/// 规划中可点状态条取消，落笔有进度，写完显示 AI 自报的理解与告警。
class IntentSheet extends StatefulWidget {
  final bool modelReady;
  final String? modelHost;
  final String initialText;

  /// 提交：调用方接手全流程（规划 + 落笔），sheet 立即关闭。
  final void Function(String text) onSubmit;

  final VoidCallback onClose;
  final VoidCallback? onOpenSettings;

  const IntentSheet({
    super.key,
    required this.modelReady,
    required this.modelHost,
    required this.onSubmit,
    required this.onClose,
    this.initialText = '',
    this.onOpenSettings,
  });

  @override
  State<IntentSheet> createState() => _IntentSheetState();
}

class _IntentSheetState extends State<IntentSheet> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final q = _ctrl.text.trim();
    if (q.isEmpty) return;
    widget.onSubmit(q);
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    // showCupertinoModalPopup 不会自己避开键盘：整体抬到键盘上方，
    // 并限制高度，让内部 SingleChildScrollView 接管（小屏/横屏也可用）。
    final maxHeight =
        MediaQuery.sizeOf(context).height - keyboard - 24;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: keyboard),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Container(
      decoration: const BoxDecoration(
        color: ChalkColors.sheet,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [
          BoxShadow(
              color: Color(0x30101E17), blurRadius: 32, offset: Offset(0, -8)),
        ],
      ),
      padding: EdgeInsets.fromLTRB(24, 10, 24, 18 + bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: Container(
                width: 32,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0x9980917A),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 44,
              child: Row(
                children: [
                  const Expanded(
                    child: Text('让 AI 接过画笔',
                        style: TextStyle(
                            color: ChalkColors.cream,
                            fontSize: 17,
                            fontWeight: FontWeight.w600)),
                  ),
                  _closeButton(),
                ],
              ),
            ),
            if (!widget.modelReady) ...[
              const Text(
                '需要先在设置里配置视觉模型（端点由你自己填）。'
                '没有模型时 AI 不会替你写画——想直接画现成物体，用「画一张涂鸦」。',
                style: TextStyle(
                    color: Color(0xFFB3C0A9), fontSize: 12, height: 1.7),
              ),
              const SizedBox(height: 14),
              _secondaryButton('去设置', widget.onOpenSettings),
            ] else ...[
              _privacyLine(),
              const SizedBox(height: 10),
              CupertinoTextField(
                key: const Key('intent-input'),
                controller: _ctrl,
                autofocus: false,
                maxLength: 60,
                placeholder: '想让它做什么？例如：把这段续写下去 / 画只猫在右上角',
                style: const TextStyle(color: ChalkColors.cream, fontSize: 16),
                cursorColor: ChalkColors.yellow,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E3025),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: const Color(0x33F6F1E4)),
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in const [
                    '画只小猫在右上角',
                    '把这段续写下去',
                    '帮我把重点框出来',
                    '在下面画一座房子',
                  ])
                    _chip(s),
                ],
              ),
              const SizedBox(height: 14),
              _primaryButton('交给 AI', _submit),
              const SizedBox(height: 6),
              const Text(
                '提交后弹窗关闭，AI 直接落笔；不满意就在 AI 菜单里撤销。',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF8FA08A), fontSize: 11.5),
              ),
            ],
          ],
        ),
      ),
        ),
      ),
    );
  }

  Widget _privacyLine() {
    final host = widget.modelHost;
    return Text(
      host == null || host.isEmpty
          ? 'AI 会看当前板面截图，只在你配置的端点与模型之间往返；'
              '失败只落本地规则，不会换别的服务再试。'
          : 'AI 会把当前板面截图发到你配置的端点 $host；'
              '失败只落本地规则，不会换别的服务再试。',
      style: const TextStyle(
          color: Color(0xFF8FA08A), fontSize: 11.5, height: 1.6),
    );
  }

  Widget _chip(String text) {
    return Semantics(
      button: true,
      label: text,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _ctrl.text = text),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0x0DF6F1E4),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0x26F6F1E4)),
          ),
          child: Text(text,
              style: const TextStyle(color: Color(0xFFD7DDCE), fontSize: 13)),
        ),
      ),
    );
  }

  Widget _primaryButton(String label, VoidCallback? onTap) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        key: Key('intent-primary-$label'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 52,
          decoration: BoxDecoration(
            color: onTap == null ? const Color(0x66EBD65A) : ChalkColors.yellow,
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: Text(label,
              style: const TextStyle(
                  color: Color(0xFF25372D),
                  fontSize: 17,
                  fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }

  Widget _secondaryButton(String label, VoidCallback? onTap) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        key: Key('intent-secondary-$label'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Center(
            child: Text(label,
                style: TextStyle(
                    color: onTap == null
                        ? const Color(0x668FA08A)
                        : const Color(0xFFD4DFC7),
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
              decoration: const BoxDecoration(
                color: Color(0x0FF6F1E4),
                shape: BoxShape.circle,
              ),
              child: const Icon(CupertinoIcons.xmark,
                  size: 16, color: Color(0xFFCAD4C0)),
            ),
          ),
        ),
      ),
    );
  }
}
