import 'dart:typed_data' show Uint8List;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../storage/project_record.dart';

/// 项目列表页（iOS 风格）：大标题导航 + 下拉刷新 + 缩略图卡 + 长按动作表。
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
  final Future<ProjectMeta?> Function(String name) onCreate;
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
    final now = DateTime.now();
    final defaultName = '黑板 ${now.month}月${now.day}日';
    final ctrl = TextEditingController(text: defaultName);
    final name = await showCupertinoDialog<String>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('新建项目'),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: CupertinoTextField(
            controller: ctrl,
            autofocus: true,
            maxLength: 30,
            placeholder: '项目名称',
            onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
          ),
        ),
        actions: [
          CupertinoDialogAction(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消')),
          CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('新建')),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty) return;
    final m = await widget.onCreate(name);
    if (!mounted) return;
    if (m == null) {
      _toast('创建失败，请重试');
      return;
    }
    HapticFeedback.selectionClick();
    Navigator.of(context).pop(); // 回画布开始创作
  }

  Future<void> _renameDialog(ProjectMeta m) async {
    final ctrl = TextEditingController(text: m.name);
    final name = await showCupertinoDialog<String>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('重命名项目'),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: CupertinoTextField(
            controller: ctrl,
            autofocus: true,
            maxLength: 30,
            onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
          ),
        ),
        actions: [
          CupertinoDialogAction(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消')),
          CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('存储')),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty || name == m.name) return;
    final ok = await widget.onRename(m.id, name) != null;
    if (ok) {
      HapticFeedback.selectionClick();
      await _reload();
    } else {
      _toast('重命名失败');
    }
  }

  Future<void> _actionSheet(ProjectMeta m) async {
    final action = await showCupertinoModalPopup<String>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        message: Text(m.name,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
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
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'open':
        await _open(m);
      case 'rename':
        await _renameDialog(m);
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

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: const Color(0xFF1B2620),
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            largeTitle: const Text('项目'),
            trailing: widget.multiProject
                ? CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(44, 44),
                    onPressed: _newProjectDialog,
                    child: const Icon(CupertinoIcons.add, size: 26),
                  )
                : null,
          ),
          if (widget.multiProject)
            CupertinoSliverRefreshControl(onRefresh: _reload),
          if (_loading)
            const SliverFillRemaining(
              child: Center(
                child: CupertinoActivityIndicator(radius: 14),
              ),
            )
          else if (_projects.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _emptyState(),
            )
          else ...[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              sliver: SliverList.builder(
                itemCount: _projects.length,
                itemBuilder: (_, i) => _tile(_projects[i]),
              ),
            ),
            if (!widget.multiProject) _webHint(),
            if (widget.multiProject) _trashEntry(),
          ],
        ],
      ),
    );
  }

  Widget _emptyState() => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(CupertinoIcons.doc_text, size: 56,
                color: Color(0x52FFFFFF)),
            const SizedBox(height: 14),
            const Text('还没有项目',
                style: TextStyle(
                    color: Color(0xB3F6F1E4),
                    fontSize: 18,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            const Text('轻点右上角 + 新建一块黑板',
                style: TextStyle(color: Color(0x61FFFFFF), fontSize: 13)),
          ],
        ),
      );

  Widget _webHint() => const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: Text('web 预览为单项目模式：内容自动保存在本浏览器。',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0x61FFFFFF), fontSize: 12)),
        ),
      );

  Widget _trashEntry() => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _openTrash,
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xF01F1E1B),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: const Color(0x2EFFFFFF)),
              ),
              child: Row(
                children: [
                  const Icon(CupertinoIcons.trash, color: Color(0x8AFFFFFF),
                      size: 20),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text('最近删除',
                        style: TextStyle(
                            color: Color(0xB3F6F1E4),
                            fontSize: 15,
                            fontWeight: FontWeight.w500)),
                  ),
                  Text(
                      _trashCount < 0
                          ? ''
                          : (_trashCount == 0 ? '空' : '$_trashCount 项'),
                      style: const TextStyle(
                          color: Color(0x61FFFFFF), fontSize: 13)),
                  const SizedBox(width: 6),
                  const Icon(CupertinoIcons.chevron_right,
                      color: Color(0x3DFFFFFF), size: 16),
                ],
              ),
            ),
          ),
        ),
      );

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

  Widget _tile(ProjectMeta m) {
    final isCurrent = m.id == widget.currentId;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _open(m),
      onLongPress: widget.multiProject ? () => _actionSheet(m) : null,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xF01F1E1B),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
              color: isCurrent
                  ? const Color(0x66EBD65A)
                  : const Color(0x2EFFFFFF)),
        ),
        child: Row(
          children: [
            _thumb(m.id),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(m.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Color(0xFFF6F1E4),
                              fontSize: 16,
                              fontWeight: FontWeight.w600)),
                    ),
                    if (isCurrent) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0x33EBD65A),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: const Text('当前',
                            style: TextStyle(
                                color: Color(0xFFEBD65A), fontSize: 10)),
                      ),
                    ],
                  ]),
                  const SizedBox(height: 4),
                  Text(
                      '${m.boardCount} 块板 · ${m.strokeCount} 笔 · ${_relTime(m.updatedAt)}',
                      style: const TextStyle(
                          color: Color(0x61FFFFFF), fontSize: 12.5)),
                ],
              ),
            ),
            const Icon(CupertinoIcons.chevron_right,
                color: Color(0x3DFFFFFF), size: 18),
          ],
        ),
      ),
    );
  }

  Widget _thumb(String id) {
    return FutureBuilder<Uint8List?>(
      future: widget.readThumb(id),
      builder: (_, snap) {
        final data = snap.data;
        if (data != null) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: Image.memory(data,
                width: 48, height: 48, fit: BoxFit.cover, gaplessPlayback: true),
          );
        }
        return Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: const Color(0xFF26382F),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: const Color(0x2EFFFFFF)),
          ),
          child: const Icon(CupertinoIcons.pen, color: Color(0x3DFFFFFF),
              size: 20),
        );
      },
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
      backgroundColor: const Color(0xFF1B2620),
      navigationBar: const CupertinoNavigationBar(
        middle: Text('最近删除'),
      ),
      child: SafeArea(
        child: _loading
            ? const Center(child: CupertinoActivityIndicator(radius: 14))
            : _items.isEmpty
                ? const Center(
                    child: Text('回收站是空的',
                        style:
                            TextStyle(color: Color(0x61FFFFFF), fontSize: 15)))
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    children: [
                      for (final t in _items) _tile(t),
                    ],
                  ),
      ),
    );
  }

  Widget _tile(TrashedProject t) {
    final daysLeft = (30 - DateTime.now().difference(t.trashedAt).inDays)
        .clamp(0, 30);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: const Color(0xF01F1E1B),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0x2EFFFFFF)),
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
                Text('${daysLeft} 天后自动移除',
                    style:
                        const TextStyle(color: Color(0x61FFFFFF), fontSize: 12)),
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
                style: TextStyle(
                    fontSize: 14, color: Color(0xFFFF6B6B))),
          ),
        ],
      ),
    );
  }
}
