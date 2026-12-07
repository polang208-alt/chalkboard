import 'board_observation.dart';

/// 挂在区域上的识别/理解结果（OCR、公式、图形分类……）。
class RegionAnnotation {
  final String? text;
  final String? latex;
  final String? kind; // text / math / drawing
  final String source; // local_ocr / vlm / human
  final double? confidence;

  const RegionAnnotation({
    this.text,
    this.latex,
    this.kind,
    required this.source,
    this.confidence,
  });
}

/// 区域标注缓存：按 (revision, region.id) 生效。
///
/// 文档一改，上一版区域的标注立刻失效——避免把“上一笔位置”的 OCR 结果
/// 贴到新区域上。缓存只保存当前 revision 的标注，内存占用有界。
class BoardAnnotationCache {
  int _revision = -1;
  final Map<String, RegionAnnotation> _byRegion = {};

  /// 切到新 revision：不同则清空旧标注。
  void beginRevision(int revision) {
    if (revision == _revision) return;
    _revision = revision;
    _byRegion.clear();
  }

  RegionAnnotation? operator [](BoardRegion region) => _byRegion[region.id];

  void put(BoardRegion region, RegionAnnotation annotation) {
    _byRegion[region.id] = annotation;
  }

  Map<String, RegionAnnotation> snapshot(int revision) {
    beginRevision(revision);
    return Map<String, RegionAnnotation>.unmodifiable(_byRegion);
  }

  void clear() {
    _byRegion.clear();
    _revision = -1;
  }
}
