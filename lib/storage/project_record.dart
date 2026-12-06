import 'dart:ui' as ui;

import '../engine/stroke.dart';

/// 项目元信息（index.json 条目 / 列表页数据源）。
///
/// 轻量：列表页只读它，永不触碰正文（project.json）。
class ProjectMeta {
  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int boardCount;
  final int strokeCount;

  const ProjectMeta({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    required this.boardCount,
    required this.strokeCount,
  });

  ProjectMeta copyWith({
    String? name,
    DateTime? updatedAt,
    int? boardCount,
    int? strokeCount,
  }) =>
      ProjectMeta(
        id: id,
        name: name ?? this.name,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        boardCount: boardCount ?? this.boardCount,
        strokeCount: strokeCount ?? this.strokeCount,
      );

  @override
  String toString() => 'ProjectMeta($id "$name" b=$boardCount s=$strokeCount)';
}

/// 单块板的数据（板组模式）。世界坐标笔画列表 = BoardDocument 的全部事实，
/// 不含视口/缓存（那些由引擎按屏幕现算）。
class BoardData {
  final List<Stroke> strokes;

  /// 该板保存时的文档修订号（v2 起；v1 数据为 0）。
  final int revision;

  const BoardData(this.strokes, {this.revision = 0});
}

/// 无限画布数据：同一 BoardDocument 口径的笔画 + 相机状态。
class InfiniteData {
  final List<Stroke> strokes;
  final ui.Offset pan;
  final double scale;
  final int revision;

  const InfiniteData(this.strokes, this.pan, this.scale, {this.revision = 0});
}

/// 完整项目（project.json 的内存形态）。
class ProjectRecord {
  final ProjectMeta meta;
  final List<BoardData> boards;
  final InfiniteData? infinite;

  /// 板组模式当前停在第几块（视图态；重启回到上次位置）。
  final int page;

  /// 这块黑板偏好的模式：null = 旧记录（沿用全局偏好），
  /// true = 无限画布，false = 板组。模式是文档语义，不是全局开关。
  final bool? infiniteMode;

  const ProjectRecord({
    required this.meta,
    required this.boards,
    this.infinite,
    this.page = 0,
    this.infiniteMode,
  });

  int get totalStrokes =>
      boards.fold<int>(0, (n, b) => n + b.strokes.length) +
      (infinite?.strokes.length ?? 0);

  ProjectRecord copyWith({
    String? name,
    DateTime? updatedAt,
    List<BoardData>? boards,
    InfiniteData? infinite,
    bool dropInfinite = false,
    int? page,
    bool? infiniteMode,
  }) =>
      ProjectRecord(
        meta: meta.copyWith(name: name, updatedAt: updatedAt),
        boards: boards ?? this.boards,
        infinite: dropInfinite ? null : (infinite ?? this.infinite),
        page: page ?? this.page,
        infiniteMode: infiniteMode ?? this.infiniteMode,
      );
}

/// 回收站条目（.trash/index.json）：元信息 + 进站时间（30 天过期）。
class TrashedProject {
  final ProjectMeta meta;
  final DateTime trashedAt;
  const TrashedProject(this.meta, this.trashedAt);
}
