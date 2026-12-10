import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';

import '../chalk_theme.dart';
import '../../draw/doodle_router.dart' show DoodleRouter;

/// 「画一张」输入 sheet：一句中文 → 本地类别路由 → 逐笔写到当前板。
/// 全程离线，不发任何请求；重复画是追加，不清空用户已有笔迹。
class DoodleSheet extends StatefulWidget {
  final Future<void> Function(String query, int roll, {required bool replace})
      onDraw;
  final VoidCallback onClose;

  /// 已配置视觉模型时提供「让 AI 排场景」入口；未配置为 null（不出现）。
  final VoidCallback? onAskAi;

  const DoodleSheet({
    super.key,
    required this.onDraw,
    required this.onClose,
    this.onAskAi,
  });

  @override
  State<DoodleSheet> createState() => _DoodleSheetState();
}

class _DoodleSheetState extends State<DoodleSheet> {
  late final TextEditingController _ctrl = TextEditingController(text: '猫');

  /// 每次打开 sheet 用不同的种子起点：同一句反复画才不会再出同一张。
  /// 上限压在一百万以内，保证 web（int 只有 2^53 精度）上 hash 仍有效。
  int _roll = math.Random().nextInt(1 << 20);
  bool _busy = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _draw({required bool close}) async {
    final q = _ctrl.text.trim();
    if (q.isEmpty || _busy) return;
    setState(() => _busy = true);
    if (close) widget.onClose();
    try {
      await widget.onDraw(q, _roll, replace: false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 「换一张」= 撤掉刚画的那张再重抽，不无限叠加。
  Future<void> _reroll() async {
    final q = _ctrl.text.trim();
    if (q.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.onDraw(q, _roll, replace: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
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
                    child: Text('画一张',
                        style: TextStyle(
                            color: ChalkColors.cream,
                            fontSize: 17,
                            fontWeight: FontWeight.w600)),
                  ),
                  _closeButton(),
                ],
              ),
            ),
            const Text(
              '本地手绘库：从 345 类里挑一张，按原始笔顺写成粉笔笔画，'
              '全程离线、不调用模型。只画在当前板上，不会清掉已有笔迹。',
              style: TextStyle(
                  color: Color(0xFFB3C0A9), fontSize: 12, height: 1.7),
            ),
            const SizedBox(height: 12),
            CupertinoTextField(
              controller: _ctrl,
              autofocus: false,
              maxLength: 24,
              placeholder: '想画什么？例如：小猫、房子、山',
              style: const TextStyle(color: ChalkColors.cream, fontSize: 16),
              cursorColor: ChalkColors.yellow,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF1E3025),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: const Color(0x33F6F1E4)),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in DoodleRouter.suggestions) _chip(s),
              ],
            ),
            const SizedBox(height: 16),
            _primaryButton(),
            const SizedBox(height: 4),
            _rerollButton(),
            if (widget.onAskAi != null) ...[
              const SizedBox(height: 2),
              _aiButton(),
            ],
            const SizedBox(height: 2),
            const Text(
              '「换一张」替换刚画的那张；每次打开都会换一批样本，不会老是同一张。',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFF8FA08A), fontSize: 11.5),
            ),
          ],
        ),
      ),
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

  Widget _primaryButton() {
    return Semantics(
      button: true,
      label: '画到当前板',
      child: GestureDetector(
        key: const Key('doodle-draw'),
        behavior: HitTestBehavior.opaque,
        onTap: _busy ? null : () => _draw(close: true),
        child: Container(
          height: 52,
          decoration: BoxDecoration(
            color: ChalkColors.yellow,
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: const Text('画到当前板',
              style: TextStyle(
                  color: Color(0xFF25372D),
                  fontSize: 17,
                  fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }

  Widget _rerollButton() {
    return Semantics(
      button: true,
      label: '换一张',
      child: GestureDetector(
        key: const Key('doodle-reroll'),
        behavior: HitTestBehavior.opaque,
        onTap: _busy
            ? null
            : () {
                _roll++;
                unawaited(_reroll());
              },
        child: const SizedBox(
          height: 44,
          child: Center(
            child: Text('换一张',
                style: TextStyle(color: Color(0xFFD4DFC7), fontSize: 15)),
          ),
        ),
      ),
    );
  }

  Widget _aiButton() {
    return Semantics(
      button: true,
      label: '让 AI 排场景',
      child: GestureDetector(
        key: const Key('doodle-ask-ai'),
        behavior: HitTestBehavior.opaque,
        onTap: _busy ? null : widget.onAskAi,
        child: const SizedBox(
          height: 44,
          child: Center(
            child: Text('让 AI 排场景（会看板面截图）',
                style: TextStyle(color: Color(0xFF9FD8E8), fontSize: 14.5)),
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
