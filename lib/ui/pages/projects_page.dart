import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../storage/project_record.dart';
import '../chalk_theme.dart';
import '../toast.dart';

/// 我的黑板：导航栏 + 分组列表（黑板 / 新建 / 最近删除），全页 Cupertino 标准组件。
/// 列表配色：沿用黑板主题的卡片色与分隔线，不用系统灰。
const _card = Color(0xFF2C3E33);
const _cardPressed = Color(0xFF3A4F41);
const _separator = Color(0x1FF6F1E4);
const _titleStyle = TextStyle(color: ChalkColors.cream, fontSize: 16);
const _subStyle = TextStyle(color: ChalkColors.secondary, fontSize: 13);
const _footerStyle =
    TextStyle(color: Color(0xFFA4B09D), fontSize: 12, height: 1.5);
final _cardDeco =
    BoxDecoration(color: _card, borderRadius: BorderRadius.circular(12));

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
    if (!mounted) return;
    showChalkToast(context, msg);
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
    return CupertinoPageScaffold(
      backgroundColor: ChalkColors.cabinet,
      navigationBar: CupertinoNavigationBar(
        middle: const Text('我的黑板'),
        leading: CupertinoNavigationBarBackButton(
          previousPageTitle: '画布',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        trailing: hasMenu
            ? CupertinoButton(
                key: const Key('cabinet-menu'),
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 44),
                onPressed: _cabinetMenu,
                child: const Icon(CupertinoIcons.ellipsis,
                    size: 22, color: ChalkColors.cream),
              )
            : null,
      ),
      child: Stack(
        children: [
          _loading
              ? const Center(child: CupertinoActivityIndicator(radius: 14))
              : ListView(
                  // padding 留空：ListView 自己消费导航栏与底部安全区，
                  // 内容滚动时从半透明导航栏下方穿过（iOS 标准行为）。
                  children: [
                    _subtitle(),
                    if (empty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 10, 24, 8),
                        child: _emptyState(),
                      )
                    else
                      _projectSection(),
                    _actionSection(empty: empty),
                    _footerCaption(),
                    const SizedBox(height: 32),
                  ],
                ),
          if (_notice != null)
            Positioned(
              left: 24,
              right: 24,
              bottom: 96,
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
    );
  }

  Widget _subtitle() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      child: Text(
        '${_projects.length} 块黑板 · 此设备',
        style: const TextStyle(
            color: Color(0xFFA4B09D), fontSize: 12, letterSpacing: 0.3),
      ),
    );
  }

  /// 操作分组：新建黑板 + 最近删除（多项目）；web 单项目只给一行说明。
  Widget _actionSection({required bool empty}) {
    if (!widget.multiProject) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(24, 8, 24, 0),
        child: Text('web 预览为单项目模式：内容自动保存在本浏览器。',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0x61FFFFFF), fontSize: 12)),
      );
    }
    return CupertinoListSection.insetGrouped(
      backgroundColor: ChalkColors.cabinet,
      decoration: _cardDeco,
      separatorColor: _separator,
      footer: empty ? const Text('画几笔，写两行。没有标准答案。', style: _footerStyle) : null,
      children: [
        CupertinoListTile(
          key: const Key('new-board'),
          leading: const Icon(CupertinoIcons.add, color: ChalkColors.yellow),
          title: Text(empty ? '新建第一块黑板' : '新建黑板', style: _titleStyle),
          onTap: _newProjectDialog,
          backgroundColor: _card,
          backgroundColorActivated: _cardPressed,
        ),
        if (!empty)
          CupertinoListTile(
            key: const Key('trash-row'),
            leading: const Icon(CupertinoIcons.trash, color: Color(0xFFADB9A5)),
            title: const Text('最近删除', style: _titleStyle),
            additionalInfo: Text(
              _trashCount < 0
                  ? ''
                  : (_trashCount == 0 ? '空' : '$_trashCount 项'),
              style: _subStyle,
            ),
            trailing: const CupertinoListTileChevron(),
            onTap: _openTrash,
            backgroundColor: _card,
            backgroundColorActivated: _cardPressed,
          ),
      ],
    );
  }

  Widget _footerCaption() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(CupertinoIcons.lock, size: 13, color: Color(0xFFA0B098)),
          const SizedBox(width: 5),
          Text(
            widget.multiProject ? '无需账户 · 内容只在这台设备' : '内容只在这个浏览器',
            style: const TextStyle(color: Color(0xFFA0B098), fontSize: 12),
          ),
        ],
      ),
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

  /// 黑板列表：inset grouped + CupertinoListTile（缩略图 / 名称 / 计数 / 当前标记）。
  Widget _projectSection() {
    return CupertinoListSection.insetGrouped(
      backgroundColor: ChalkColors.cabinet,
      decoration: _cardDeco,
      separatorColor: _separator,
      children: [
        for (final m in _projects)
          GestureDetector(
            onLongPress: widget.multiProject ? () => _actionSheet(m) : null,
            child: CupertinoListTile(
              key: ValueKey('project-${m.id}'),
              leading: SizedBox(
                width: 56,
                height: 56,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: _thumb(m.id),
                ),
              ),
              leadingSize: 56,
              title: Text(m.name, style: _titleStyle),
              subtitle: Text('${m.boardCount} 块板 · ${_relTime(m.updatedAt)}',
                  style: _subStyle),
              additionalInfo: m.id == widget.currentId
                  ? const Text('当前', style: _subStyle)
                  : null,
              trailing: widget.multiProject
                  ? CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(44, 44),
                      onPressed: () => _actionSheet(m),
                      child: const Icon(CupertinoIcons.ellipsis,
                          size: 18, color: Color(0xFFA9B69E)),
                    )
                  : null,
              onTap: () => _open(m),
              backgroundColor: _card,
              backgroundColorActivated: _cardPressed,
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
    return CupertinoPageScaffold(
      backgroundColor: ChalkColors.cabinet,
      navigationBar: CupertinoNavigationBar(
        middle: const Text('最近删除'),
        leading: CupertinoNavigationBarBackButton(
          key: const Key('trash-back'),
          previousPageTitle: '我的黑板',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      child: _loading
          ? const Center(child: CupertinoActivityIndicator(radius: 14))
          : _items.isEmpty
              ? Padding(
                  // 居中区域不含导航栏（半透明导航栏下由子组件消费顶部安全区）。
                  padding:
                      EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
                  child: const Center(
                      child: Text('回收站是空的',
                          style:
                              TextStyle(color: Color(0x61FFFFFF), fontSize: 15))),
                )
              : ListView(
                  // padding 留空：自动消费导航栏与底部安全区。
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(24, 12, 24, 0),
                      child: Text('30 天后自动移除 · 可在此恢复',
                          style: TextStyle(
                              color: Color(0xFFA4B09D), fontSize: 12)),
                    ),
                    CupertinoListSection.insetGrouped(
                      backgroundColor: ChalkColors.cabinet,
                      decoration: _cardDeco,
                      separatorColor: _separator,
                      hasLeading: false,
                      children: [for (final t in _items) _tile(t)],
                    ),
                    const SizedBox(height: 32),
                  ],
                ),
    );
  }

  Widget _tile(TrashedProject t) {
    final daysLeft =
        (30 - DateTime.now().difference(t.trashedAt).inDays).clamp(0, 30);
    return CupertinoListTile(
      title: Text(t.meta.name, style: _titleStyle),
      subtitle: Text('$daysLeft 天后自动移除', style: _subStyle),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 10),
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
            padding: const EdgeInsets.symmetric(horizontal: 10),
            minimumSize: const Size(0, 36),
            onPressed: () => _destroyConfirm(t),
            child: const Text('彻底删除',
                style: TextStyle(fontSize: 14, color: Color(0xFFFF8D86))),
          ),
        ],
      ),
      backgroundColor: _card,
      backgroundColorActivated: _cardPressed,
    );
  }
}
