import 'dart:ui' as ui;

import '../document/board_document.dart';
import '../engine/stroke.dart';
import 'board_annotations.dart';
import 'board_capture.dart';

/// 板面观察结果：AI 的「眼睛」+ 结构摘要。
///
/// 两个要点（都是踩过的坑）：
/// 1. **截图范围与落笔区域是同一个矩形**（[area]）——以前截图按内容包围盒、
///    落笔却夹到可见视口，两个坐标系不一致，模型可能把东西画到看不见的地方，
///    再被本地静默挪回来。
/// 2. **附结构摘要**：把笔画聚类成簇（包围盒 + 笔数 + 出现顺序）。
///    模型不必只靠视觉猜「这段」是哪几笔。
///    内容簇与截图口径一致：都含用户笔迹与 AI 自己上一轮的笔迹（排除橡皮），
///    摘要里标出哪些簇是「你上一轮画的」；
///    擦除轨迹另列为「已擦除区域」，防止 AI 把用户擦掉的内容又复原。
///
/// 已知限制：擦除轨迹只保留**本次会话最近 32 次**，不写入项目文件；
/// 重启后板面就是最终的干净状态，不会声称"这里曾被擦过"。
class BoardObservation {
  /// 截图（可能为 null：离屏渲染失败/超时）。
  final CapturedBoard? image;

  /// 截图覆盖的世界矩形 = 允许落笔的区域。
  final ui.Rect area;

  /// 结构摘要（坐标为截图像素坐标；无截图时为世界坐标）。
  final String summary;

  /// 机器可读的板面快照：稳定 region id + 笔画 id + 修订号。
  /// AI 请求与后续的 OCR/公式标注都挂在它上面。
  final BoardSnapshot snapshot;

  const BoardObservation({
    required this.image,
    required this.area,
    required this.summary,
    required this.snapshot,
  });

  /// 簇数量上限（超出按面积从大到小截断，并在摘要里说明）。
  static const int maxClusters = 24;

  /// 同一簇的判定间距（世界单位）：笔画包围盒外扩这么多后相交即归为一簇。
  static const double clusterPad = 12.0;

  /// 构造观察结果。[image] 由调用方给（它要负责超时），这里只算结构。
  static BoardObservation build({
    required BoardDocument doc,
    required ui.Rect area,
    CapturedBoard? image,
    int maxClusters = BoardObservation.maxClusters,
    BoardAnnotationCache? annotations,
  }) {
    final clusters = _cluster(doc, area);
    final regions = _regions(clusters);
    return BoardObservation(
      image: image,
      area: area,
      summary: _summary(regions, image, maxClusters, _erasedRects(doc, area)),
      snapshot: BoardSnapshot(
        revision: doc.revision,
        area: area,
        regions: regions,
        image: image,
        annotations: annotations?.snapshot(doc.revision) ?? const {},
      ),
    );
  }

  static List<BoardRegion> _regions(List<_Cluster> clusters) => [
        for (final c in clusters)
          BoardRegion(
            id: _regionId(c.strokeIds),
            rect: c.rect,
            strokeIds: c.strokeIds.toList()..sort(),
            strokeCount: c.count,
            hasAi: c.authors.contains(StrokeAuthor.ai),
            hasHuman: c.authors.contains(StrokeAuthor.human),
            order: c.order,
          ),
      ];

  /// FNV-1a over sorted stroke ids：同一组成员 → 同一 id（跨重启稳定）。
  static String _regionId(Iterable<String> ids) {
    final sorted = ids.toList()..sort();
    var h = 0x811c9dc5;
    for (final id in sorted) {
      for (final c in id.codeUnits) {
        h ^= c;
        h = (h * 0x01000193) & 0xffffffff;
      }
      h ^= 0x1f;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return 'r-${h.toRadixString(16).padLeft(8, '0')}';
  }

  /// 擦除区域：把最近的手势轨迹合并成若干块（重叠即并），最多 8 块。
  static List<ui.Rect> _erasedRects(BoardDocument doc, ui.Rect area,
      {int max = 8}) {
    final rects = <ui.Rect>[];
    for (final t in doc.eraseTrails.reversed) {
      if (t.points.isEmpty) continue;
      // 笔直擦除的包围盒可能是零宽/零高：按橡皮半径外扩后才算"擦到的区域"。
      final b =
          BoardDocument.strokeBounds(t).inflate(t.style.size / 2 + 1);
      if (!b.overlaps(area)) continue;
      var hit = false;
      for (var i = 0; i < rects.length; i++) {
        if (rects[i].inflate(t.style.size).overlaps(b)) {
          rects[i] = rects[i].expandToInclude(b);
          hit = true;
          break;
        }
      }
      if (!hit) rects.add(b);
      if (rects.length >= max) break;
    }
    // 合并后可能产生新的重叠，再跑一轮收敛。
    var merged = true;
    while (merged) {
      merged = false;
      for (var i = 0; i < rects.length; i++) {
        for (var j = i + 1; j < rects.length; j++) {
          if (rects[i].overlaps(rects[j])) {
            rects[i] = rects[i].expandToInclude(rects[j]);
            rects.removeAt(j);
            merged = true;
            break;
          }
        }
        if (merged) break;
      }
    }
    return rects;
  }

  static List<_Cluster> _cluster(BoardDocument doc, ui.Rect area) {
    final clusters = <_Cluster>[];
    for (final s in doc.strokesIn(area)) {
      if (s.style.eraser) continue;
      if (s.points.length < 2) continue;
      final b = BoardDocument.strokeBounds(s);
      final padded = b.inflate(clusterPad);
      _Cluster? hit;
      for (final c in clusters) {
        if (c.rect.inflate(clusterPad).overlaps(padded)) {
          hit = c;
          break;
        }
      }
      if (hit == null) {
        clusters.add(_Cluster(b, 1, {s.author}, clusters.length, {s.id}));
      } else {
        hit.rect = hit.rect.expandToInclude(b);
        hit.count++;
        hit.authors.add(s.author);
        hit.strokeIds.add(s.id);
      }
    }
    // 链式合并：簇之间也可能因后续笔画而相交。
    var merged = true;
    while (merged) {
      merged = false;
      outer:
      for (var i = 0; i < clusters.length; i++) {
        for (var j = i + 1; j < clusters.length; j++) {
          final a = clusters[i], b = clusters[j];
          if (a.rect.inflate(clusterPad).overlaps(b.rect.inflate(clusterPad))) {
            a.rect = a.rect.expandToInclude(b.rect);
            a.count += b.count;
            a.authors.addAll(b.authors);
            a.strokeIds.addAll(b.strokeIds);
            a.order = a.order < b.order ? a.order : b.order;
            clusters.removeAt(j);
            merged = true;
            break outer;
          }
        }
      }
    }
    clusters.sort((a, b) => a.order.compareTo(b.order));
    return clusters;
  }

  static String _summary(
    List<BoardRegion> regions,
    CapturedBoard? img,
    int maxClusters,
    List<ui.Rect> erased,
  ) {
    // 夹到截图范围内：笔画包围盒可能略超出区域，模型拿到负坐标没有意义。
    final imgBounds = img == null
        ? null
        : ui.Rect.fromLTWH(0, 0, img.pxW.toDouble(), img.pxH.toDouble());
    ui.Rect px(ui.Rect r) {
      if (img == null) return r;
      final mapped =
          ui.Rect.fromPoints(img.toPx(r.topLeft), img.toPx(r.bottomRight));
      final b = imgBounds!;
      return ui.Rect.fromLTRB(
        mapped.left.clamp(b.left, b.right),
        mapped.top.clamp(b.top, b.bottom),
        mapped.right.clamp(b.left, b.right),
        mapped.bottom.clamp(b.top, b.bottom),
      );
    }

    String fmt(ui.Rect r) {
      final p = px(r);
      return '[${p.left.round()},${p.top.round()},'
          '${p.width.round()},${p.height.round()}]';
    }

    final b = StringBuffer();
    if (regions.isEmpty) {
      b.write('板面结构：这块区域是空的（没有已有笔迹）。');
    } else {
      final shown = regions.length <= maxClusters
          ? regions
          : ([...regions]..sort((a, b) {
                  final aa = a.rect.width * a.rect.height;
                  final bb = b.rect.width * b.rect.height;
                  return bb.compareTo(aa);
                }))
              .take(maxClusters)
              .toList();
      b
        ..writeln('板面结构（坐标为${img == null ? '世界' : '截图像素'}坐标，'
            '[x,y,宽,高]；按书写先后排序）：');
      var i = 1;
      for (final c in shown) {
        final who = c.hasAi
            ? (c.hasHuman ? '用户 + 你上一轮画的' : '你上一轮画的')
            : '用户';
        b.writeln(
            '- 内容簇 $i（${c.id}）：${fmt(c.rect)}，${c.strokeCount} 笔（$who）');
        i++;
      }
      if (regions.length > maxClusters) {
        b.writeln('- …另有 ${regions.length - maxClusters} 个较小的簇未列出');
      }
    }
    if (erased.isNotEmpty) {
      b.writeln('用户已擦除的区域（不要主动复原这里的内容，除非用户明确要求重写）：');
      for (final r in erased) {
        b.writeln('- ${fmt(r)}');
      }
    }
    return b.toString().trimRight();
  }
}

/// 一块语义区域：由笔画簇派生，id 只随**成员笔画 id 集合**变化。
///
/// 这是 v2 的关键：区域不是临时 UI 概念，而是后续 OCR、公式识别、AI 引用
/// 都能挂靠的稳定身份。rect 只是快照，真实来源是 [strokeIds]。
class BoardRegion {
  final String id;
  final ui.Rect rect;
  final List<String> strokeIds;
  final int strokeCount;
  final bool hasAi;

  /// 簇里是否也有用户笔迹（hasAi 且 hasHuman = 用户与 AI 的笔迹混在一起）。
  final bool hasHuman;
  final int order;

  const BoardRegion({
    required this.id,
    required this.rect,
    required this.strokeIds,
    required this.strokeCount,
    required this.hasAi,
    this.hasHuman = true,
    required this.order,
  });
}

/// 板面快照：AI 请求、语义缓存、未来的增量识别共用这一份结构。
class BoardSnapshot {
  final int revision;
  final ui.Rect area;
  final List<BoardRegion> regions;
  final CapturedBoard? image;

  /// 当前 revision 的区域标注（OCR/公式/分类），按 region id 索引。
  final Map<String, RegionAnnotation> annotations;

  const BoardSnapshot({
    required this.revision,
    required this.area,
    required this.regions,
    this.image,
    this.annotations = const {},
  });

  /// 与 [r] 交集最大的区域（没有交集返回 null）。
  BoardRegion? regionAt(ui.Rect r) {
    BoardRegion? best;
    var bestArea = 0.0;
    for (final region in regions) {
      final hit = region.rect.intersect(r);
      if (hit.width <= 0 || hit.height <= 0) continue;
      final a = hit.width * hit.height;
      if (a > bestArea) {
        bestArea = a;
        best = region;
      }
    }
    return best;
  }

  /// 给 prompt 用的一行摘要（没有标注返回空串）。
  String get annotationSummary {
    if (annotations.isEmpty) return '';
    // 只输出当前快照里真实存在的区域：缓存跨板/跨项目保留时，
    // 旧区域的标注不能混进这一块的 prompt。
    final ids = {for (final r in regions) r.id};
    final parts = <String>[];
    for (final e in annotations.entries) {
      if (!ids.contains(e.key)) continue;
      final a = e.value;
      final v = a.latex ?? a.text;
      if (v == null || v.trim().isEmpty) continue;
      parts.add('${e.key}=${v.trim()}');
    }
    return parts.join('；');
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'rev': revision,
        'area': [area.left, area.top, area.width, area.height],
        'regions': [
          for (final r in regions)
            {
              'id': r.id,
              'rect': [r.rect.left, r.rect.top, r.rect.width, r.rect.height],
              'strokes': r.strokeIds,
              'author': r.hasAi ? (r.hasHuman ? 'mixed' : 'ai') : 'human',
              if (annotations[r.id] != null)
                'annotation': annotations[r.id]!.latex ??
                    annotations[r.id]!.text,
            },
        ],
      };
}

class _Cluster {
  ui.Rect rect;
  int count;
  final Set<StrokeAuthor> authors;
  int order;
  final Set<String> strokeIds;
  _Cluster(this.rect, this.count, this.authors, this.order, this.strokeIds);
}
