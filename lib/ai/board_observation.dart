import 'dart:ui' as ui;

import '../document/board_document.dart';
import '../engine/stroke.dart';
import 'board_capture.dart';

/// 板面观察结果：AI 的「眼睛」+ 结构摘要。
///
/// 两个要点（都是踩过的坑）：
/// 1. **截图范围与落笔区域是同一个矩形**（[area]）——以前截图按内容包围盒、
///    落笔却夹到可见视口，两个坐标系不一致，模型可能把东西画到看不见的地方，
///    再被本地静默挪回来。
/// 2. **附结构摘要**：把笔画聚类成簇（包围盒 + 笔数 + 出现顺序）。
///    模型不必只靠视觉猜「这段」是哪几笔。
///    摘要与截图口径一致：**都只含用户笔迹**（排除橡皮与 AI 自己的笔迹）。
///
/// 已知限制：**擦除痕迹无法标注**——`BoardDocument.endStroke` 对橡皮直接
/// `_applyErase` 后返回 null，文档里不保留橡皮笔画，也就没有擦除历史可查。
/// 要支持得改文档（新增擦除记录）并动持久化编解码，不在本次范围内。
class BoardObservation {
  /// 截图（可能为 null：离屏渲染失败/超时）。
  final CapturedBoard? image;

  /// 截图覆盖的世界矩形 = 允许落笔的区域。
  final ui.Rect area;

  /// 结构摘要（坐标为截图像素坐标；无截图时为世界坐标）。
  final String summary;

  const BoardObservation({
    required this.image,
    required this.area,
    required this.summary,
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
  }) {
    final clusters = _cluster(doc, area);
    return BoardObservation(
      image: image,
      area: area,
      summary: _summary(clusters, image, maxClusters),
    );
  }

  static List<_Cluster> _cluster(BoardDocument doc, ui.Rect area) {
    final clusters = <_Cluster>[];
    for (final s in doc.strokesIn(area)) {
      if (s.style.eraser) continue;
      // 与截图保持一致：截图排除 AI 笔迹（防自指），摘要也必须排除。
      // 否则模型会看到「这里有 AI 写的簇」但图里没有，只能开始猜。
      if (s.author == StrokeAuthor.ai) continue;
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
        clusters.add(_Cluster(b, 1, {s.author}, clusters.length));
      } else {
        hit.rect = hit.rect.expandToInclude(b);
        hit.count++;
        hit.authors.add(s.author);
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
    List<_Cluster> clusters,
    CapturedBoard? img,
    int maxClusters,
  ) {
    if (clusters.isEmpty) {
      return '板面结构：这块区域是空的（没有已有笔迹）。';
    }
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

    final shown = clusters.length <= maxClusters
        ? clusters
        : ([...clusters]..sort((a, b) {
                final aa = a.rect.width * a.rect.height;
                final bb = b.rect.width * b.rect.height;
                return bb.compareTo(aa);
              }))
            .take(maxClusters)
            .toList();
    final b = StringBuffer()
      ..writeln('板面结构（坐标为${img == null ? '世界' : '截图像素'}坐标，'
          '[x,y,宽,高]；按书写先后排序）：');
    var i = 1;
    for (final c in shown) {
      final who = c.authors.contains(StrokeAuthor.ai) ? 'AI' : '用户';
      b.writeln('- 内容簇 $i：${fmt(c.rect)}，${c.count} 笔（$who）');
      i++;
    }
    if (clusters.length > maxClusters) {
      b.writeln('- …另有 ${clusters.length - maxClusters} 个较小的簇未列出');
    }
    return b.toString().trimRight();
  }
}

class _Cluster {
  ui.Rect rect;
  int count;
  final Set<StrokeAuthor> authors;
  int order;
  _Cluster(this.rect, this.count, this.authors, this.order);
}
