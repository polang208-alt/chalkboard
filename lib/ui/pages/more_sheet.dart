import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../chalk_theme.dart';

/// 「更多」任务 sheet：一个路由内完成菜单与清空确认。
///
/// 之前用 action sheet + 再 push 一个确认 dialog；在 web 上两个 modal
/// 路由叠在一起时，对话框会可见但不可点击（控制台还会抛框架异常）。
/// 现在清空确认是同一个 sheet 的第二个状态，不再叠路由。
class MoreSheet extends StatefulWidget {
  final String title;
  final bool paged;
  final int page;
  final bool canClear;
  final bool showBench;
  final VoidCallback onShare;
  final VoidCallback onTrace;
  final VoidCallback onDoodle;
  final VoidCallback onSettings;
  final VoidCallback onBench;
  final VoidCallback onClear;
  final VoidCallback onClose;

  const MoreSheet({
    super.key,
    required this.title,
    required this.paged,
    required this.page,
    required this.canClear,
    required this.showBench,
    required this.onShare,
    required this.onTrace,
    required this.onDoodle,
    required this.onSettings,
    required this.onBench,
    required this.onClear,
    required this.onClose,
  });

  @override
  State<MoreSheet> createState() => _MoreSheetState();
}

class _MoreSheetState extends State<MoreSheet> {
  bool _confirmingClear = false;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height - 88,
      ),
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
                  Expanded(
                    child: Text(
                      _confirmingClear
                          ? (widget.paged
                              ? '清空第 ${widget.page + 1} 块黑板？'
                              : '清空无限画布？')
                          : '黑板操作',
                      style: const TextStyle(
                          color: ChalkColors.cream,
                          fontSize: 17,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  _closeButton(),
                ],
              ),
            ),
            const SizedBox(height: 2),
            if (_confirmingClear) ..._confirmBody() else ..._menuBody(),
          ],
        ),
      ),
    );
  }

  List<Widget> _menuBody() {
    return [
      Text(widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Color(0xFFA4B49C), fontSize: 12)),
      const SizedBox(height: 12),
      _row(CupertinoIcons.share, '分享当前板', widget.onShare),
      _row(CupertinoIcons.photo, '照片描摹', widget.onTrace),
      _row(CupertinoIcons.paintbrush, '画一张涂鸦', widget.onDoodle),
      _row(CupertinoIcons.gear, '设置', widget.onSettings),
      if (widget.showBench)
        _row(CupertinoIcons.bolt_fill, '渲染基准', widget.onBench),
      if (widget.canClear)
        _row(CupertinoIcons.trash, '清空当前板',
            () => setState(() => _confirmingClear = true),
            danger: true),
      const SizedBox(height: 4),
      const Text('分享、描摹、涂鸦与清空只作用于当前黑板。',
          textAlign: TextAlign.center,
          style: TextStyle(color: Color(0xFF8FA08A), fontSize: 11.5)),
    ];
  }

  List<Widget> _confirmBody() {
    final label = widget.paged ? '第 ${widget.page + 1} 块黑板' : '无限画布';
    return [
      Text(
        widget.paged
            ? '$label上的所有笔迹都会被移除，其他黑板不受影响。\n此操作不可撤销。'
            : '$label上的所有笔迹都会被移除。\n此操作不可撤销。',
        style: const TextStyle(
            color: Color(0xFFB3C0A9), fontSize: 13, height: 1.7),
      ),
      const SizedBox(height: 16),
      _dangerButton(),
      const SizedBox(height: 4),
      Semantics(
        button: true,
        label: '取消清空',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _confirmingClear = false),
          child: const SizedBox(
            height: 44,
            child: Center(
              child: Text('取消',
                  style: TextStyle(color: Color(0xFFD4DFC7), fontSize: 15)),
            ),
          ),
        ),
      ),
      const SizedBox(height: 2),
      const Text('清空会同时清空撤销栈。',
          textAlign: TextAlign.center,
          style: TextStyle(color: Color(0xFF8FA08A), fontSize: 11.5)),
    ];
  }

  Widget _row(IconData icon, String label, VoidCallback onTap,
      {bool danger = false}) {
    final color = danger ? ChalkColors.danger : ChalkColors.cream;
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 52,
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Color(0x1FF6F1E4))),
          ),
          child: Row(
            children: [
              Icon(icon,
                  size: 20, color: danger ? color : const Color(0xFFC2CEB6)),
              const SizedBox(width: 12),
              Expanded(
                child:
                    Text(label, style: TextStyle(color: color, fontSize: 15)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dangerButton() {
    return Semantics(
      button: true,
      label: '确认清空',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          widget.onClear();
          widget.onClose();
        },
        child: Container(
          height: 52,
          decoration: BoxDecoration(
            color: const Color(0x1AFF8D86),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0x80FF8D86)),
          ),
          alignment: Alignment.center,
          child: const Text('清空当前板',
              style: TextStyle(
                  color: ChalkColors.danger,
                  fontSize: 17,
                  fontWeight: FontWeight.w600)),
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
