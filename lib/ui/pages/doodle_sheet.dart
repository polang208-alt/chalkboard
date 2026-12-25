import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';

import '../app_palette.dart';
import '../chrome/chrome.dart';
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
  AppPalette get _p => AppPaletteScope.of(context);

  late final TextEditingController _ctrl = TextEditingController(text: '猫');

  /// 每次打开 sheet 用不同的种子起点：同一句反复画才不会再出同一张。
  /// 上限压在一百万以内，保证 web（int 只有 2^53 精度）上 hash 仍有效。
  int _roll = math.Random().nextInt(1 << 20);
  bool _busy = false;

  /// 本轮已经画过一张（「换一张」落过笔），以及当时画上去的那句话。
  /// 文字没改时主按钮只是「完成」：再点只收起面板，不会追加第二张
  /// ——用户以为是在确认刚画的那张。改了文字就照常再画一句新的。
  bool _drewThisRound = false;
  String _drawnQuery = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _draw({required bool close}) async {
    final q = _ctrl.text.trim();
    if (q.isEmpty || _busy) return;
    setState(() => _busy = true);
    // 先把落笔交出去再关面板：原生面板里请求要趁面板还开着发出去。
    final drawn = widget.onDraw(q, _roll, replace: false);
    if (close) widget.onClose();
    try {
      await drawn;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 「换一张」= 撤掉刚画的那张再重抽，不无限叠加。
  Future<void> _reroll() async {
    final q = _ctrl.text.trim();
    if (q.isEmpty || _busy) return;
    // 落笔交出去就算本轮画过一张：面板不关，之后主按钮只负责收起。
    setState(() {
      _busy = true;
      _drewThisRound = true;
      _drawnQuery = q;
    });
    try {
      await widget.onDraw(q, _roll, replace: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return ChromeSheetSurface(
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
                    child: Text('画一张',
                        style: TextStyle(
                            color: _p.label,
                            fontSize: 17,
                            fontWeight: FontWeight.w600)),
                  ),
                  _closeButton(),
                ],
              ),
            ),
            Text(
              '本地手绘库：从 345 类里挑一张，按原始笔顺写成粉笔笔画，'
              '全程离线、不调用模型。只画在当前板上，不会清掉已有笔迹。',
              style: TextStyle(
                  color: _p.secondaryLabel, fontSize: 13, height: 1.7),
            ),
            const SizedBox(height: 12),
            CupertinoTextField(
              controller: _ctrl,
              autofocus: false,
              maxLength: 24,
              placeholder: '想画什么？例如：小猫、房子、山',
              style: TextStyle(color: _p.label, fontSize: 16),
              cursorColor: _p.accent,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              // 主按钮的文案跟着文字走（「完成」/「画到当前板」）。
              onChanged: (_) => setState(() {}),
              decoration: BoxDecoration(
                color: _p.field,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: _p.fieldBorder),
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
            Text(
              '「换一张」替换刚画的那张；每次打开都会换一批样本，不会老是同一张。',
              textAlign: TextAlign.center,
              style: TextStyle(color: _p.tertiaryLabel, fontSize: 12),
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
            color: _p.chip,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _p.chipBorder),
          ),
          child: Text(text, style: TextStyle(color: _p.label, fontSize: 13)),
        ),
      ),
    );
  }

  Widget _primaryButton() {
    // 刚画的那句还没改：主按钮只收起面板，不再追加一张。
    final done = _drewThisRound && _ctrl.text.trim() == _drawnQuery;
    final label = done ? '完成' : '画到当前板';
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        key: const Key('doodle-draw'),
        behavior: HitTestBehavior.opaque,
        onTap: _busy ? null : (done ? widget.onClose : () => _draw(close: true)),
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: _busy ? _p.accentFill.withValues(alpha: 0.4) : _p.accentFill,
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: Text(label,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: _p.onAccent,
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
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Center(
              child: Text('换一张',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: _busy ? _p.tertiaryLabel : _p.accent,
                      fontSize: 15)),
            ),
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
        child: SizedBox(
          height: 44,
          child: Center(
            child: Text('让 AI 排场景（会看板面截图）',
                style: TextStyle(
                    color: _busy ? _p.tertiaryLabel : _p.ai, fontSize: 14.5)),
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
