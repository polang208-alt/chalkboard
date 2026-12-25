import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../app_palette.dart';
import '../chrome/chrome.dart';
import '../controllers/ai_notice.dart';
import '../pressable.dart';

/// AI 操作详情：默认提示只给一句回执，读板内容、清单、告警和诊断信息放这里。
class AiNoticeDetailsSheet extends StatefulWidget {
  final AiNotice notice;

  const AiNoticeDetailsSheet({super.key, required this.notice});

  @override
  State<AiNoticeDetailsSheet> createState() => _AiNoticeDetailsSheetState();
}

class _AiNoticeDetailsSheetState extends State<AiNoticeDetailsSheet> {
  bool _copied = false;

  AppPalette get _p => AppPaletteScope.of(context);

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height - keyboard - 24;
    final n = widget.notice;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: keyboard),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: ChromeSheetSurface(
          color: _p.sheet,
          padding: EdgeInsets.fromLTRB(24, 10, 24, 18 + bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ChromeSheetGrabber(),
              const SizedBox(height: 6),
              SizedBox(
                height: 44,
                child: Row(
                  children: [
                    Expanded(
                      child: Text('AI 操作详情',
                          style: TextStyle(
                              color: _p.label,
                              fontSize: 17,
                              fontWeight: FontWeight.w600)),
                    ),
                    _closeButton(),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(n.title,
                          style: TextStyle(
                              color: _p.label,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              height: 1.35)),
                      if (n.body != null) ...[
                        const SizedBox(height: 6),
                        Text(n.body!,
                            style: TextStyle(
                                color: _p.secondaryLabel,
                                fontSize: 13,
                                height: 1.45)),
                      ],
                      if (n.understanding.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        _sectionTitle('AI 的理解'),
                        const SizedBox(height: 6),
                        Text(n.understanding,
                            style: TextStyle(
                                color: _p.label, fontSize: 13.5, height: 1.5)),
                      ],
                      if (n.readback != null &&
                          n.readback!.trim().isNotEmpty) ...[
                        const SizedBox(height: 18),
                        _sectionTitle('AI 读到的板面'),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: _p.field,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: _p.fieldBorder),
                          ),
                          child: Text(
                            n.readback!,
                            style: TextStyle(
                                color: _p.label, fontSize: 13.5, height: 1.5),
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      _sectionTitle('已完成'),
                      const SizedBox(height: 6),
                      if (n.summaries.isEmpty)
                        _muted('没有新增内容')
                      else
                        for (final s in n.summaries) _bullet(s),
                      const SizedBox(height: 18),
                      _sectionTitle('注意事项'),
                      const SizedBox(height: 6),
                      if (n.warnings.isEmpty)
                        _muted('无')
                      else
                        for (final w in n.warnings) _bullet(w, warning: true),
                      if (n.isError || n.error != null) ...[
                        const SizedBox(height: 18),
                        _sectionTitle('诊断信息'),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: _p.field,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: _p.fieldBorder),
                          ),
                          child: Text(
                            n.diagnosticText,
                            style: TextStyle(
                                color: _p.secondaryLabel,
                                fontSize: 13,
                                height: 1.45),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Semantics(
                            button: true,
                            label: _copied ? '已复制' : '复制诊断信息',
                            child: Pressable(
                              key: const Key('ai-details-copy'),
                              onTap: () async {
                                await Clipboard.setData(
                                    ClipboardData(text: n.diagnosticText));
                                if (mounted) setState(() => _copied = true);
                              },
                              child: SizedBox(
                                height: 44,
                                child: Center(
                                  child: Text(
                                    _copied ? '已复制' : '复制诊断信息',
                                    style: TextStyle(
                                        color: _p.accent,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(String text) => Text(text,
      style: TextStyle(
          color: _p.secondaryLabel,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2));

  Widget _muted(String text) => Text(text,
      style: TextStyle(color: _p.tertiaryLabel, fontSize: 13, height: 1.45));

  Widget _bullet(String text, {bool warning = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  color: warning ? _p.danger : _p.secondaryLabel,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text,
                  style:
                      TextStyle(color: _p.label, fontSize: 13, height: 1.45)),
            ),
          ],
        ),
      );

  Widget _closeButton() {
    return Semantics(
      button: true,
      label: '关闭',
      child: Pressable(
        key: const Key('ai-details-close'),
        onTap: () => Navigator.of(context).pop(),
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
