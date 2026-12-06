import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../storage/project_record.dart';
import '../chalk_theme.dart';

/// 项目柜（A · 器物感）：两列黑板缩略图 + 底部完整文字「新建黑板」。
///
/// 全部数据操作经回调注入（home 实现），本页只做 UI 与对话框——
/// 便于 widget 测试，也保持「页面不知道引擎/会话存在」的解耦。
class ProjectsPage extends StatefulWidget {
  final bool multiProject; // web 单项目模式：隐藏新建与长按操作
  final String? currentId;
  final Future<List<ProjectMeta>> Function() loadList;
  final Future<List<TrashedProject>> Function() loadTrash;
  final Future<Uint8List?> Function(String id) readThumb;
  final Future<bool> Function(String id) onOpen;
  final Future<ProjectMeta?> Function(String name, bool infiniteMode) onCreate;
  final Future<ProjectMeta?> Function(String id, String name) onRename;
  final Future<ProjectMeta?> Function(String id) onDuplicate;
  final Future<bool> Function(String id) onTrash;
  final Future<bool> Function(String id) onRestore;
  final Future<bool> Function(String id) onDestroy;
  final VoidCallback? onSettings;

  const ProjectsPage({
    super.key,
    required this.multiProject,
    required this.currentId,
    required this.loadList,
    required this.loadTrash,
    required this.readThumb,
    required this.onOpen,
    required this.onCreate,
    required this.onRename,
    required this.onDuplicate,
    required this.onTrash,
    required this.onRestore,
    required this.onDestroy,
    this.onSettings,
  });

  @override
  State<ProjectsPage> createState() => _ProjectsPageState();
}

class _ProjectsPageState extends State<ProjectsPage> {
  List<ProjectMeta> _projects = [];
  bool _loading = true;
  int _trashCount = -1; // -1 = 未加载
  String? _notice;
  Timer? _noticeTimer;

  @override
  void dispose() {
    _noticeTimer?.cancel();
    super.dispose();
  }

  void _flash(String msg) {
    _noticeTimer?.cancel();
    if (!mounted) return;
    setState(() => _notice = msg);
    _noticeTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final results = await Future.wait([widget.loadList(), widget.loadTrash()]);
    if (!mounted) return;
    setState(() {
      _projects = results[0] as List<ProjectMeta>;
      _trashCount = (results[1] as List<TrashedProject>).length;
      _loading = false;
    });
  }

  Future<void> _open(ProjectMeta m) async {
    if (m.id == widget.currentId) {
      Navigator.of(context).pop(); // 已是当前项目，直接回画布
      return;
    }
    final ok = await widget.onOpen(m.id);
    if (!mounted) return;
    if (ok) {
      HapticFeedback.selectionClick();
      Navigator.of(context).pop();
    } else {
      _toast('打开失败：项目可能已损坏');
    }
  }

  /// 动作表统一奶油白：粉笔黄只用于「新建」与当前选择。
  Widget _creamSheet(BuildContext ctx, Widget child) => CupertinoTheme(
        data: CupertinoTheme.of(ctx).copyWith(primaryColor: ChalkColors.cream),
        child: child,
      );

  void _toast(String msg) {
    showCupertinoDialog(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        content: Text(msg),
        actions: [
          CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.pop(ctx),
              child: const Text('好')),
        ],
      ),
    );
  }

  Future<void> _newProjectDialog() async {
    final result = await showCupertinoDialog<(String, bool)>(
      context: context,
      builder: (_) => const _NewProjectDialog(),
    );
    if (result == null) return;
    final (name, infinite) = result;
    if (name.isEmpty) return;
    final m = await widget.onCreate(name, infinite);
    if (!mounted) return;
    if (m == null) {
      _toast('创建失败，请重试');
      return;
    }
    HapticFeedback.selectionClick();
    Navigator.of(context).pop(); // 回画布开始创作
  }

  Future<void> _renameDialog(ProjectMeta m) async {
    final name = await showCupertinoDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initialName: m.name),
    );
    if (name == null) return;
    if (name.isEmpty) {
      _flash('名称不能为空');
      return;
    }
    if (name == m.name) {
      _flash('名称未改变');
      return;
    }
    final updated = await widget.onRename(m.id, name);
    if (!mounted) return;
    if (updated != null) {
      HapticFeedback.selectionClick();
      _flash('已重命名为「${updated.name}」');
      await _reload();
    } else {
      _toast('重命名失败');
    }
  }

  Future<void> _actionSheet(ProjectMeta m) async {
    final action = await showCupertinoModalPopup<String>(
      context: context,
      builder: (ctx) => _creamSheet(
        ctx,
        CupertinoActionSheet(
          message: Text(m.name,
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          actions: [
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(ctx, 'open'),
              child: const Text('打开'),
            ),
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(ctx, 'rename'),
              child: const Text('重命名'),
            ),
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(ctx, 'duplicate'),
              child: const Text('复制副本'),
            ),
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.pop(ctx, 'trash'),
              child: const Text('移入最近删除'),
            ),
          ],
          cancelButton: CupertinoActionSheetAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'open':
        await _open(m);
      case 'rename':
        // 先让动作表退出动画结束再 push 重命名 dialog；否则 web 上会叠
        // 一个正在退场的透明路由，对话框可见但不可点。
        await Future<void>.delayed(const Duration(milliseconds: 420));
        if (mounted) await _renameDialog(m);
      case 'duplicate':
        final ok = await widget.onDuplicate(m.id) != null;
        if (!mounted) return;
        if (ok) {
          HapticFeedback.selectionClick();
          await _reload();
        } else {
          _toast('复制失败');
        }
      case 'trash':
        final ok = await widget.onTrash(m.id);
        if (!mounted) return;
        if (ok) {
          HapticFeedback.mediumImpact();
          await _reload();
        } else {
          _toast('删除失败');
        }
    }
  }

  Future<void> _cabinetMenu() async {
    final action = await showCupertinoModalPopup<String>(
      context: context,
      builder: (ctx) => _creamSheet(
        ctx,
        CupertinoActionSheet(
          title: const Text('黑板柜'),
          actions: [
            if (widget.multiProject)
              CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(ctx, 'trash'),
                child: const Text('最近删除'),
              ),
            if (widget.onSettings != null)
              CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(ctx, 'settings'),
                child: const Text('设置'),
              ),
          ],
          cancelButton: CupertinoActionSheetAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'trash':
        await _openTrash();
      case 'settings':
        widget.onSettings?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasMenu = widget.multiProject || widget.onSettings != null;
    final empty = !_loading && _projects.isEmpty;
    return CupertinoTheme(
      data: CupertinoTheme.of(context).copyWith(
        primaryColor: ChalkColors.cream,
        barBackgroundColor: ChalkColors.cabinet,
      ),
      child: CupertinoPageScaffold(
        backgroundColor: ChalkColors.cabinet,
        child: Stack(
          children: [
            SafeArea(
              bottom: false,
              child: Column(
                children: [
                  _header(hasMenu),
                  Expanded(
                    child: _loading
                        ? const Center(
                            child: CupertinoActivityIndicator(radius: 14))
                        : empty
                            ? _emptyScroll()
                            : CustomScrollView(
                                slivers: [
                                  SliverPadding(
                                    padding: const EdgeInsets.fromLTRB(
                                        24, 10, 24, 0),
                                    sliver: SliverGrid(
                                      gridDelegate:
                                          const SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: 2,
                                        mainAxisSpacing: 18,
                                        crossAxisSpacing: 16,
                                        mainAxisExtent: 158,
                                      ),
                                      delegate: SliverChildBuilderDelegate(
                                        (_, i) => _card(_projects[i]),
                                        childCount: _projects.length,
                                      ),
                                    ),
                                  ),
                                  const SliverToBoxAdapter(
                                      child: SizedBox(height: 210)),
                                ],
                              ),
                  ),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _bottomBar(empty: empty),
            ),
            if (_notice != null)
              Positioned(
                left: 24,
                right: 24,
                bottom: 176,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      key: const Key('project-notice'),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xF226362B),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0x33F6F1E4)),
                        boxShadow: const [
                          BoxShadow(
                              color: Color(0x40000000),
                              blurRadius: 14,
                              offset: Offset(0, 5)),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(CupertinoIcons.check_mark_circled,
                              size: 15, color: ChalkColors.cyan),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(_notice!,
                                style: const TextStyle(
                                    color: ChalkColors.cream, fontSize: 13)),
                          ),
                        ],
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

  Widget _header(bool hasMenu) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                _headerButton(
                  icon: CupertinoIcons.chevron_back,
                  label: '返回画布',
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                const Spacer(),
                if (hasMenu)
                  _headerButton(
                    key: const Key('cabinet-menu'),
                    icon: CupertinoIcons.ellipsis,
                    label: '黑板柜选项',
                    onTap: _cabinetMenu,
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 2),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('我的黑板',
                style: TextStyle(
                    color: ChalkColors.cream,
                    fontSize: 28,
                    fontWeight: FontWeight.w400,
                    letterSpacing: -0.4)),
          ),
        ),
        const SizedBox(height: 6),
        _subtitle(),
        const SizedBox(height: 2),
      ],
    );
  }

  Widget _headerButton({
    Key? key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, size: 20, color: ChalkColors.cream),
        ),
      ),
    );
  }

  Widget _subtitle() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 0),
      child: Text(
        '${_projects.length} 块黑板 · 此设备',
        style: const TextStyle(
            color: Color(0xFFA4B09D), fontSize: 12, letterSpacing: 0.3),
      ),
    );
  }

  Widget _bottomBar({required bool empty}) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x0026382F), ChalkColors.cabinet, ChalkColors.cabinet],
          stops: [0, 0.2, 1],
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.multiProject) ...[
                if (!empty) ...[
                  _trashRow(),
                  const SizedBox(height: 8),
                ] else ...[
                  const Text('画几笔，写两行。没有标准答案。',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: Color(0xFF8FA08A), fontSize: 12.5)),
                  const SizedBox(height: 10),
                ],
                _newButton(empty: empty),
                const SizedBox(height: 10),
              ] else ...[
                const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: Text('web 预览为单项目模式：内容自动保存在本浏览器。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0x61FFFFFF), fontSize: 12)),
                ),
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(CupertinoIcons.lock,
                      size: 13, color: Color(0xFFA0B098)),
                  const SizedBox(width: 5),
                  Text(
                    widget.multiProject ? '无需账户 · 内容只在这台设备' : '内容只在这个浏览器',
                    style:
                        const TextStyle(color: Color(0xFFA0B098), fontSize: 12),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _trashRow() {
    return Semantics(
      button: true,
      label: '最近删除，${_trashCount < 0 ? '' : '$_trashCount 项'}',
      child: GestureDetector(
        key: const Key('trash-row'),
        behavior: HitTestBehavior.opaque,
        onTap: _openTrash,
        child: Container(
          height: 44,
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: Color(0x1FF6F1E4))),
          ),
          child: Row(
            children: [
              const Icon(CupertinoIcons.trash,
                  size: 17, color: Color(0xFFADB9A5)),
              const SizedBox(width: 8),
              const Text('最近删除',
                  style: TextStyle(color: Color(0xFFADB9A5), fontSize: 12)),
              const Spacer(),
              Text(
                _trashCount < 0
                    ? ''
                    : (_trashCount == 0 ? '空' : '$_trashCount 项'),
                style: const TextStyle(color: Color(0xFF9CAD97), fontSize: 12),
              ),
              const SizedBox(width: 4),
              const Icon(CupertinoIcons.chevron_right,
                  size: 12, color: Color(0xFF9CAD97)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _newButton({required bool empty}) {
    final label = empty ? '新建第一块黑板' : '新建黑板';
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        key: const Key('new-board'),
        behavior: HitTestBehavior.opaque,
        onTap: _newProjectDialog,
        child: Container(
          height: 52,
          decoration: BoxDecoration(
            color: ChalkColors.yellow,
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(CupertinoIcons.add,
                  size: 20, color: Color(0xFF2A3D2F)),
              const SizedBox(width: 8),
              Text(label,
                  style: const TextStyle(
                      color: Color(0xFF2A3D2F),
                      fontSize: 17,
                      fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emptyScroll() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 10, 24, 220),
      child: _emptyState(),
    );
  }

  Widget _emptyState() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('给想法，留一点空白',
            style: TextStyle(
                color: Color(0xFF93A38D), fontSize: 12, letterSpacing: 3)),
        const SizedBox(height: 22),
        const _EmptyArt(),
        const SizedBox(height: 34),
        const Text('第一笔，从这里开始',
            textAlign: TextAlign.center,
            style: TextStyle(
                color: ChalkColors.cream,
                fontSize: 28,
                fontWeight: FontWeight.w500,
                letterSpacing: -0.8)),
        const SizedBox(height: 14),
        const Text('不必登录，不赶时间。\n一块黑板，留给你的想法。',
            textAlign: TextAlign.center,
            style:
                TextStyle(color: Color(0xFFB1BEA7), fontSize: 15, height: 1.9)),
      ],
    );
  }

  Future<void> _openTrash() async {
    await Navigator.of(context).push(CupertinoPageRoute(
      builder: (_) => TrashPage(
        loadTrash: widget.loadTrash,
        onRestore: widget.onRestore,
        onDestroy: widget.onDestroy,
      ),
    ));
    await _reload();
  }

  Widget _card(ProjectMeta m) {
    final isCurrent = m.id == widget.currentId;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: GestureDetector(
            key: ValueKey('project-${m.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => _open(m),
            onLongPress: widget.multiProject ? () => _actionSheet(m) : null,
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF1B2620),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: isCurrent
                      ? const Color(0x80F6F1E4)
                      : const Color(0x20C0CBB5),
                  width: isCurrent ? 1.2 : 1,
                ),
                boxShadow: const [
                  BoxShadow(
                      color: Color(0x10142419),
                      blurRadius: 4,
                      offset: Offset(0, 2)),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _thumb(m.id),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 2),
        SizedBox(
          height: 44,
          child: Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _open(m),
                  onLongPress:
                      widget.multiProject ? () => _actionSheet(m) : null,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(m.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: ChalkColors.cream,
                              fontSize: 15,
                              fontWeight: FontWeight.w500)),
                      const SizedBox(height: 2),
                      Text('${m.boardCount} 块板 · ${_relTime(m.updatedAt)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Color(0xFF9CAD97), fontSize: 12)),
                    ],
                  ),
                ),
              ),
              if (widget.multiProject)
                Semantics(
                  button: true,
                  label: '${m.name} 的更多操作',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _actionSheet(m),
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(CupertinoIcons.ellipsis,
                          size: 17, color: Color(0xFFA9B69E)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _thumb(String id) {
    return FutureBuilder<Uint8List?>(
      future: widget.readThumb(id),
      builder: (_, snap) {
        final data = snap.data;
        if (data != null) {
          return Image.memory(data, fit: BoxFit.cover, gaplessPlayback: true);
        }
        return const _EmptyThumb();
      },
    );
  }
}

/// 空板缩略图：不放大号图标，只留一笔很淡的粉笔痕。
class _EmptyThumb extends StatelessWidget {
  const _EmptyThumb();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(color: Color(0xFF1B2620)),
      child: CustomPaint(painter: _EmptyThumbPainter()),
    );
  }
}

class _EmptyThumbPainter extends CustomPainter {
  const _EmptyThumbPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final ghost = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..color = const Color(0x2EF6F1E4);
    final path = Path()
      ..moveTo(w * 0.30, h * 0.55)
      ..lineTo(w * 0.52, h * 0.36);
    canvas.drawPath(path, ghost);

    // 空板上躺着一支粉笔：比一个「图片加载失败」图标更像一块待写的黑板。
    canvas.save();
    canvas.translate(w * 0.62, h * 0.74);
    canvas.rotate(-0.12);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH(0, 0, w * 0.18, 4.2), const Radius.circular(1.4)),
      Paint()..color = const Color(0x45F6F1E4),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}


/// 名字输入框：由对话框自己持有 controller，路由退出动画结束才 dispose。
class _NameField extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;

  const _NameField(
      {required this.controller, this.onSubmitted, this.onChanged});

  @override
  Widget build(BuildContext context) {
    return CupertinoTextField(
      controller: controller,
      autofocus: true,
      maxLength: 30,
      placeholder: '黑板名称',
      style: const TextStyle(color: ChalkColors.cream, fontSize: 17),
      cursorColor: ChalkColors.yellow,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF1E3025),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: const Color(0x3DF6F1E4)),
      ),
      onSubmitted: onSubmitted,
      onChanged: onChanged,
    );
  }
}

class _ModeOption extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  const _ModeOption({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '$title，$subtitle',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? const Color(0x1AEBD65A) : const Color(0x0DF6F1E4),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color:
                  selected ? const Color(0x99EBD65A) : const Color(0x26F6F1E4),
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected
                    ? CupertinoIcons.check_mark_circled_solid
                    : CupertinoIcons.circle,
                size: 18,
                color: selected ? ChalkColors.yellow : ChalkColors.muted,
              ),
              const SizedBox(width: 10),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          color: selected
                              ? ChalkColors.cream
                              : const Color(0xFFD7DDCE),
                          fontSize: 14,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w400)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: const TextStyle(
                          color: Color(0xFF9CAD97), fontSize: 11.5)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewProjectDialog extends StatefulWidget {
  const _NewProjectDialog();

  @override
  State<_NewProjectDialog> createState() => _NewProjectDialogState();
}

class _NewProjectDialogState extends State<_NewProjectDialog> {
  late final TextEditingController _ctrl;
  bool _infinite = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _ctrl = TextEditingController(text: '黑板 ${now.month}月${now.day}日');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _ctrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '名称不能为空');
      return;
    }
    Navigator.pop(context, (name, _infinite));
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoAlertDialog(
      title: const Text('新建黑板'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            _NameField(
              controller: _ctrl,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(_error!,
                      style: const TextStyle(
                          color: ChalkColors.danger, fontSize: 12)),
                ),
              ),
            const SizedBox(height: 12),
            _ModeOption(
              title: '板组',
              subtitle: '多块黑板，左右翻页',
              selected: !_infinite,
              onTap: () => setState(() => _infinite = false),
            ),
            const SizedBox(height: 8),
            _ModeOption(
              title: '无限画布',
              subtitle: '一块无限延伸的黑板',
              selected: _infinite,
              onTap: () => setState(() => _infinite = true),
            ),
            const SizedBox(height: 6),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '模式只属于这块黑板。',
                style: TextStyle(
                    color: Color(0xFF9CAD97), fontSize: 11.5, height: 1.5),
              ),
            ),
          ],
        ),
      ),
      actions: [
        CupertinoDialogAction(
            onPressed: () => Navigator.pop(context), child: const Text('取消')),
        CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: _submit,
            child: const Text('新建')),
      ],
    );
  }
}

class _RenameDialog extends StatefulWidget {
  final String initialName;

  const _RenameDialog({required this.initialName});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _ctrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _ctrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '名称不能为空');
      return;
    }
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoAlertDialog(
      title: const Text('重命名黑板'),
      content: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _NameField(
              controller: _ctrl,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(_error!,
                      style: const TextStyle(
                          color: ChalkColors.danger, fontSize: 12)),
                ),
              ),
          ],
        ),
      ),
      actions: [
        CupertinoDialogAction(
            onPressed: () => Navigator.pop(context), child: const Text('取消')),
        CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: _submit,
            child: const Text('存储')),
      ],
    );
  }
}

String _relTime(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return '刚刚';
  if (d.inHours < 1) return '${d.inMinutes} 分钟前';
  if (d.inDays < 1) return '${d.inHours} 小时前';
  if (d.inDays < 30) return '${d.inDays} 天前';
  return '${t.month}月${t.day}日';
}

/// 空状态：直接画在柜面上的粉笔线稿（不是一块深色卡片）+ 两支粉笔。
class _EmptyArt extends StatelessWidget {
  const _EmptyArt();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 280,
      height: 232,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          const Positioned.fill(
            child: CustomPaint(painter: _EmptySketchPainter()),
          ),
          Positioned(
            right: 8,
            bottom: 26,
            child: Transform.rotate(
              angle: 0.3,
              child: Container(
                width: 54,
                height: 10,
                decoration: BoxDecoration(
                  color: ChalkColors.cream,
                  borderRadius: BorderRadius.circular(2),
                  boxShadow: const [
                    BoxShadow(
                        color: Color(0x40122018),
                        blurRadius: 3,
                        offset: Offset(0, 3)),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 10,
            bottom: 12,
            child: Transform.rotate(
              angle: -0.18,
              child: Container(
                width: 42,
                height: 8,
                decoration: BoxDecoration(
                  color: ChalkColors.yellow,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptySketchPainter extends CustomPainter {
  const _EmptySketchPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const frame = Rect.fromLTWH(28, 4, 224, 164);
    canvas.drawRRect(
      RRect.fromRectAndRadius(frame, const Radius.circular(10)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = const Color(0x66F6F1E4),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(31, 7, 218, 158), const Radius.circular(8)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = const Color(0x1FF6F1E4),
    );
    canvas.save();
    canvas.translate(frame.left, frame.top);
    const _EmptyPlantPainter().paint(canvas, const Size(224, 164));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _EmptyPlantPainter extends CustomPainter {
  const _EmptyPlantPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final cream = Paint()
      ..color = const Color(0xCCF6F1E4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round;
    final green = Paint()
      ..color = ChalkColors.green
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round;
    final greenFill = Paint()..color = const Color(0x22A5D6A8);
    final pink = Paint()
      ..color = ChalkColors.pink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    final yellow = Paint()
      ..color = ChalkColors.yellow
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    // 花盆
    final pot = Path()
      ..moveTo(w * 0.39, h * 0.66)
      ..lineTo(w * 0.61, h * 0.66)
      ..lineTo(w * 0.56, h * 0.90)
      ..lineTo(w * 0.44, h * 0.90)
      ..close();
    canvas.drawPath(pot, Paint()..color = const Color(0x18F2AEC0));
    canvas.drawPath(pot, pink);
    canvas.drawLine(
        Offset(w * 0.37, h * 0.66), Offset(w * 0.63, h * 0.66), pink);
    canvas.drawLine(
        Offset(w * 0.43, h * 0.71),
        Offset(w * 0.57, h * 0.71),
        Paint()
          ..color = const Color(0x55F6F1E4)
          ..strokeWidth = 1.4);

    // 茎
    canvas.drawPath(
      Path()
        ..moveTo(w * 0.50, h * 0.66)
        ..quadraticBezierTo(w * 0.47, h * 0.48, w * 0.50, h * 0.30),
      cream,
    );

    // 三片叶子
    Path leaf(
        double x1, double y1, double cx, double cy, double x2, double y2) {
      return Path()
        ..moveTo(w * x1, h * y1)
        ..quadraticBezierTo(w * cx, h * cy, w * x2, h * y2)
        ..quadraticBezierTo(w * (cx + 0.01), h * (cy + 0.08), w * x1, h * y1)
        ..close();
    }

    final leafL = leaf(0.50, 0.54, 0.36, 0.44, 0.42, 0.34);
    final leafR = leaf(0.50, 0.48, 0.63, 0.38, 0.57, 0.27);
    final leafT = leaf(0.50, 0.36, 0.44, 0.24, 0.50, 0.20);
    for (final l in [leafL, leafR, leafT]) {
      canvas.drawPath(l, greenFill);
      canvas.drawPath(l, green);
    }

    // 太阳
    final sun = Offset(w * 0.80, h * 0.22);
    canvas.drawCircle(sun, 6.5, yellow);
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4;
      canvas.drawLine(
        sun + Offset(math.cos(a), math.sin(a)) * 9,
        sun + Offset(math.cos(a), math.sin(a)) * 13,
        yellow,
      );
    }

    // 小星
    final star = Offset(w * 0.22, h * 0.30);
    canvas.drawLine(
        star - const Offset(5, 0), star + const Offset(5, 0), yellow);
    canvas.drawLine(
        star - const Offset(0, 5), star + const Offset(0, 5), yellow);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 回收站子页：恢复 / 彻底删除（红色 + 确认）。
class TrashPage extends StatefulWidget {
  final Future<List<TrashedProject>> Function() loadTrash;
  final Future<bool> Function(String id) onRestore;
  final Future<bool> Function(String id) onDestroy;

  const TrashPage({
    super.key,
    required this.loadTrash,
    required this.onRestore,
    required this.onDestroy,
  });

  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  List<TrashedProject> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final items = await widget.loadTrash();
    if (mounted) {
      setState(() {
        _items = items;
        _loading = false;
      });
    }
  }

  Future<void> _destroyConfirm(TrashedProject t) async {
    final ok = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('彻底删除？'),
        content: Text('「${t.meta.name}」将被永久删除，无法恢复。'),
        actions: [
          CupertinoDialogAction(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    if (await widget.onDestroy(t.meta.id)) {
      HapticFeedback.mediumImpact();
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoTheme(
      data: CupertinoTheme.of(context).copyWith(
        primaryColor: ChalkColors.cream,
        barBackgroundColor: ChalkColors.cabinet,
      ),
      child: CupertinoPageScaffold(
        backgroundColor: ChalkColors.cabinet,
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _header(),
              Expanded(
                child: _loading
                    ? const Center(child: CupertinoActivityIndicator(radius: 14))
                    : _items.isEmpty
                        ? const Center(
                            child: Text('回收站是空的',
                                style: TextStyle(
                                    color: Color(0x61FFFFFF), fontSize: 15)))
                        : ListView(
                            padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
                            children: [
                              for (final t in _items) _tile(t),
                            ],
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Semantics(
                  button: true,
                  label: '返回黑板柜',
                  child: GestureDetector(
                    key: const Key('trash-back'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).maybePop(),
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(CupertinoIcons.chevron_back,
                          size: 19, color: ChalkColors.cream),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 2),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('最近删除',
                style: TextStyle(
                    color: ChalkColors.cream,
                    fontSize: 28,
                    fontWeight: FontWeight.w400,
                    letterSpacing: -0.4)),
          ),
        ),
        const SizedBox(height: 6),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: Text('30 天后自动移除 · 可在此恢复',
              style: TextStyle(color: Color(0xFFA4B09D), fontSize: 12)),
        ),
        const SizedBox(height: 2),
      ],
    );
  }

  Widget _tile(TrashedProject t) {
    final daysLeft =
        (30 - DateTime.now().difference(t.trashedAt).inDays).clamp(0, 30);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: const Color(0xFF26362B),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0x24F6F1E4)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t.meta.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Color(0xB3F6F1E4),
                        fontSize: 15,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text('$daysLeft 天后自动移除',
                    style: const TextStyle(
                        color: Color(0x61FFFFFF), fontSize: 12)),
              ],
            ),
          ),
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            minimumSize: const Size(0, 36),
            onPressed: () async {
              if (await widget.onRestore(t.meta.id)) {
                HapticFeedback.selectionClick();
                await _reload();
              }
            },
            child: const Text('恢复', style: TextStyle(fontSize: 14)),
          ),
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            minimumSize: const Size(0, 36),
            onPressed: () => _destroyConfirm(t),
            child: const Text('彻底删除',
                style: TextStyle(fontSize: 14, color: Color(0xFFFF8D86))),
          ),
        ],
      ),
    );
  }
}
