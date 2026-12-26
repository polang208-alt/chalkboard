import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../storage/project_record.dart';
import '../app_palette.dart';
import '../board_tone.dart';
import '../chalk_theme.dart';
import '../chrome/chrome.dart';
import '../pressable.dart';
import '../readable_width.dart';

/// 我的黑板：导航栏 + 分组列表（黑板 / 新建 / 最近删除），全页 Cupertino 标准组件。
/// 列表配色：跟统一色板（随外观 / 强调色变），只有板面缩略图与线稿保持黑板色。
TextStyle _titleStyle(AppPalette p) => TextStyle(color: p.label, fontSize: 16);
TextStyle _subStyle(AppPalette p) =>
    TextStyle(color: p.secondaryLabel, fontSize: 13);
TextStyle _footerStyle(AppPalette p) =>
    TextStyle(color: p.tertiaryLabel, fontSize: 13, height: 1.5);
BoxDecoration _cardDeco(AppPalette p) =>
    BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(12));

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

  /// 缩略图读取 future 缓存：FutureBuilder 的 future 每次 build 新建的话，
  /// 任何一次 setState 都会重新读盘并闪一下空占位。按项目 id 缓存，
  /// 列表刷新（_reload）时失效重读。
  final Map<String, Future<Uint8List?>> _thumbFutures = {};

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
    try {
      final results = await Future.wait([widget.loadList(), widget.loadTrash()]);
      if (!mounted) return;
      setState(() {
        _projects = results[0] as List<ProjectMeta>;
        _trashCount = (results[1] as List<TrashedProject>).length;
        _loading = false;
        _thumbFutures.clear(); // 刷新列表时重读缩略图（可能已被更新）
      });
    } catch (e) {
      // 磁盘异常不能让页面永远停在 loading，也不能变成未捕获异步异常。
      debugPrint('[projects] 列表加载失败: $e');
      if (!mounted) return;
      setState(() => _loading = false);
      _toast('项目列表加载失败，请稍后重试');
    }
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

  void _toast(String msg) {
    if (!mounted) return;
    showChromeToast(context, msg);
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

  /// 项目卡片的菜单项：长按卡片与点「更多」共用同一份。
  /// 不放「打开」：点整行本身就是打开，菜单里再放一遍是重复入口。
  List<ChromeMenuItem> _projectMenu(ProjectMeta m) => [
        ChromeMenuItem(title: '重命名', onSelected: () => _renameFromMenu(m)),
        ChromeMenuItem(title: '复制副本', onSelected: () => _duplicate(m)),
        ChromeMenuItem(
          title: '移入最近删除',
          destructive: true,
          onSelected: () => _trash(m),
        ),
      ];

  Future<void> _renameFromMenu(ProjectMeta m) async {
    // 先让菜单退场动画结束再 push 重命名 dialog；否则 web 上会叠
    // 一个正在退场的透明路由，对话框可见但不可点。
    await Future<void>.delayed(const Duration(milliseconds: 420));
    if (mounted) await _renameDialog(m);
  }

  Future<void> _duplicate(ProjectMeta m) async {
    final ok = await widget.onDuplicate(m.id) != null;
    if (!mounted) return;
    if (ok) {
      HapticFeedback.selectionClick();
      await _reload();
    } else {
      _toast('复制失败');
    }
  }

  Future<void> _trash(ProjectMeta m) async {
    final ok = await widget.onTrash(m.id);
    if (!mounted) return;
    if (ok) {
      HapticFeedback.mediumImpact();
      await _reload();
    } else {
      _toast('删除失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPaletteScope.of(context);
    final empty = !_loading && _projects.isEmpty;
    // 导航栏不放菜单：「最近删除」在下方列表里，「设置」只在画布的「更多」里。
    return ChromePage(
      title: '我的黑板',
      backLabel: '画布',
      onBack: () => Navigator.of(context).maybePop(),
      child: Stack(
        children: [
          _loading
              ? const Center(child: CupertinoActivityIndicator(radius: 14))
              : ListView(
                  // padding 留空：ListView 自己消费导航栏与底部安全区，
                  // 内容滚动时从半透明导航栏下方穿过（iOS 标准行为）。
                  children: [
                    ReadableWidth(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _subtitle(),
                          if (empty)
                            Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(24, 10, 24, 8),
                              child: _emptyState(),
                            )
                          else
                            _projectSection(),
                          _actionSection(empty: empty),
                          _footerCaption(),
                          const SizedBox(height: 32),
                        ],
                      ),
                    ),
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
                      color: p.card,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: p.separator),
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
                        Icon(CupertinoIcons.check_mark_circled,
                            size: 15, color: p.accent),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(_notice!,
                              style: TextStyle(color: p.label, fontSize: 13)),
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
    final p = AppPaletteScope.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      child: Text(
        '${_projects.length} 块黑板 · 此设备',
        style: TextStyle(
            color: p.tertiaryLabel, fontSize: 13, letterSpacing: 0.3),
      ),
    );
  }

  /// 操作分组：新建黑板 + 最近删除（多项目）；web 单项目只给一行说明。
  Widget _actionSection({required bool empty}) {
    final p = AppPaletteScope.of(context);
    if (!widget.multiProject) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
        child: Text('web 预览为单项目模式：内容自动保存在本浏览器。',
            textAlign: TextAlign.center,
            style: TextStyle(color: p.tertiaryLabel, fontSize: 12)),
      );
    }
    return CupertinoListSection.insetGrouped(
      backgroundColor: p.page,
      decoration: _cardDeco(p),
      separatorColor: p.separator,
      footer: empty
          ? Text('画几笔，写两行。没有标准答案。', style: _footerStyle(p))
          : null,
      children: [
        CupertinoListTile(
          key: const Key('new-board'),
          leading: Icon(CupertinoIcons.add, color: p.accent),
          title: Text(empty ? '新建第一块黑板' : '新建黑板', style: _titleStyle(p)),
          onTap: _newProjectDialog,
          backgroundColor: p.card,
          backgroundColorActivated: p.cardPressed,
        ),
        if (!empty)
          CupertinoListTile(
            key: const Key('trash-row'),
            leading: Icon(CupertinoIcons.trash, color: p.icon),
            title: Text('最近删除', style: _titleStyle(p)),
            additionalInfo: Text(
              _trashCount < 0
                  ? ''
                  : (_trashCount == 0 ? '空' : '$_trashCount 项'),
              style: _subStyle(p),
            ),
            trailing: const CupertinoListTileChevron(),
            onTap: _openTrash,
            backgroundColor: p.card,
            backgroundColorActivated: p.cardPressed,
          ),
      ],
    );
  }

  Widget _footerCaption() {
    final p = AppPaletteScope.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(CupertinoIcons.lock, size: 13, color: p.tertiaryLabel),
          const SizedBox(width: 5),
          Text(
            widget.multiProject ? '无需账户 · 内容只在这台设备' : '内容只在这个浏览器',
            style: TextStyle(color: p.tertiaryLabel, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _emptyState() {
    final p = AppPaletteScope.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('给想法，留一点空白',
            style: TextStyle(
                color: p.tertiaryLabel, fontSize: 12, letterSpacing: 3)),
        const SizedBox(height: 22),
        const _EmptyArt(),
        const SizedBox(height: 34),
        Text('第一笔，从这里开始',
            textAlign: TextAlign.center,
            style: TextStyle(
                color: p.label,
                fontSize: 28,
                fontWeight: FontWeight.w500,
                letterSpacing: -0.8)),
        const SizedBox(height: 14),
        Text('不必登录，不赶时间。\n一块黑板，留给你的想法。',
            textAlign: TextAlign.center,
            style:
                TextStyle(color: p.secondaryLabel, fontSize: 15, height: 1.9)),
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
    final p = AppPaletteScope.of(context);
    return CupertinoListSection.insetGrouped(
      backgroundColor: p.page,
      decoration: _cardDeco(p),
      separatorColor: p.separator,
      children: [
        for (final m in _projects)
          ChromeContextMenu(
            title: m.name,
            items: widget.multiProject ? _projectMenu(m) : const [],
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
              title: Text(m.name, style: _titleStyle(p)),
              subtitle: Text('${m.boardCount} 块板 · ${_relTime(m.updatedAt)}',
                  style: _subStyle(p)),
              additionalInfo: m.id == widget.currentId
                  ? Text('当前', style: _subStyle(p))
                  : null,
              trailing: widget.multiProject
                  ? ChromeMenuAnchor(
                      title: m.name,
                      items: _projectMenu(m),
                      child: SizedBox.square(
                        dimension: 44,
                        child: Center(
                          child: Icon(CupertinoIcons.ellipsis,
                              size: 18, color: p.icon),
                        ),
                      ),
                    )
                  : null,
              onTap: () => _open(m),
              backgroundColor: p.card,
              backgroundColorActivated: p.cardPressed,
            ),
          ),
      ],
    );
  }

  Widget _thumb(String id) {
    final future = _thumbFutures.putIfAbsent(id, () => widget.readThumb(id));
    return FutureBuilder<Uint8List?>(
      future: future,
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
    return DecoratedBox(
      decoration: BoxDecoration(color: boardTone.value.base),
      child: const CustomPaint(painter: _EmptyThumbPainter()),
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
    final p = AppPaletteScope.of(context);
    return CupertinoTextField(
      controller: controller,
      autofocus: true,
      maxLength: 30,
      placeholder: '黑板名称',
      style: TextStyle(color: p.label, fontSize: 17),
      cursorColor: p.accent,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: p.field,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: p.fieldBorder),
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
    final p = AppPaletteScope.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: '$title，$subtitle',
      child: Pressable(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? p.accentWash : p.chip,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: selected ? p.accent : p.chipBorder,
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
                color: selected ? p.accent : p.tertiaryLabel,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            color: p.label,
                            fontSize: 14,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w400)),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style: TextStyle(
                            color: p.secondaryLabel, fontSize: 12)),
                  ],
                ),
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
    final p = AppPaletteScope.of(context);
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
                      style: TextStyle(color: p.danger, fontSize: 13)),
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
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '模式只属于这块黑板。',
                style: TextStyle(
                    color: p.secondaryLabel, fontSize: 12, height: 1.5),
              ),
            ),
          ],
        ),
      ),
      actions: [
        CupertinoDialogAction(
            onPressed: () => Navigator.pop(context), child: const Text('取消')),
        CupertinoDialogAction(
            isDefaultAction: true, onPressed: _submit, child: const Text('新建')),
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
    final p = AppPaletteScope.of(context);
    return CupertinoAlertDialog(
      title: const Text('重命名黑板'),
      content: SingleChildScrollView(
        key: const Key('rename-dialog-scroll'),
        child: Padding(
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
                        style: TextStyle(color: p.danger, fontSize: 13)),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        CupertinoDialogAction(
            onPressed: () => Navigator.pop(context), child: const Text('取消')),
        CupertinoDialogAction(
            isDefaultAction: true, onPressed: _submit, child: const Text('存储')),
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

/// 空状态：一小块黑板上的粉笔线稿 + 两支粉笔（线稿是板面色，浅色下也看得清）。
class _EmptyArt extends StatelessWidget {
  const _EmptyArt();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 280,
      height: 232,
      decoration: BoxDecoration(
        color: boardTone.value.base,
        borderRadius: BorderRadius.circular(14),
      ),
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
    final ok = await showChromeAlert(
      context,
      title: '彻底删除？',
      message: '「${t.meta.name}」将被永久删除，无法恢复。',
      actions: const [
        ChromeAlertAction(title: '取消', style: ChromeAlertActionStyle.cancel),
        ChromeAlertAction(
            title: '删除', style: ChromeAlertActionStyle.destructive),
      ],
    );
    if (ok != 1) return;
    if (await widget.onDestroy(t.meta.id)) {
      HapticFeedback.mediumImpact();
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPaletteScope.of(context);
    return ChromePage(
      title: '最近删除',
      backLabel: '我的黑板',
      backKey: const Key('trash-back'),
      onBack: () => Navigator.of(context).maybePop(),
      child: _loading
          ? const Center(child: CupertinoActivityIndicator(radius: 14))
          : _items.isEmpty
              ? Padding(
                  // 居中区域不含导航栏（半透明导航栏下由子组件消费顶部安全区）。
                  padding:
                      EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
                  child: Center(
                      child: Text('回收站是空的',
                          style: TextStyle(
                              color: p.tertiaryLabel, fontSize: 15))),
                )
              : ListView(
                  // padding 留空：自动消费导航栏与底部安全区。
                  children: [
                    ReadableWidth(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                            child: Text('30 天后自动移除 · 可在此恢复',
                                style: TextStyle(
                                    color: p.tertiaryLabel, fontSize: 12)),
                          ),
                          CupertinoListSection.insetGrouped(
                            backgroundColor: p.page,
                            decoration: _cardDeco(p),
                            separatorColor: p.separator,
                            hasLeading: false,
                            children: [for (final t in _items) _tile(t, p)],
                          ),
                          const SizedBox(height: 32),
                        ],
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _tile(TrashedProject t, AppPalette p) {
    final daysLeft =
        (30 - DateTime.now().difference(t.trashedAt).inDays).clamp(0, 30);
    return CupertinoListTile(
      title: Text(t.meta.name, style: _titleStyle(p)),
      subtitle: Text('$daysLeft 天后自动移除', style: _subStyle(p)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            minimumSize: const Size(0, 44),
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
            minimumSize: const Size(0, 44),
            onPressed: () => _destroyConfirm(t),
            child: Text('彻底删除',
                style: TextStyle(fontSize: 14, color: p.danger)),
          ),
        ],
      ),
      backgroundColor: p.card,
      backgroundColorActivated: p.cardPressed,
    );
  }
}
