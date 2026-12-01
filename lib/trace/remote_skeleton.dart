import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import '../ai/stroke_library.dart' show AiStrokeSpec;

const skeletonEndpoint =
    'https://11440-agqzalb5v5ai32yxwd3vojbwme.instabox.tech/skeleton';

/// 远程骨架化结果（世界坐标笔画）。
class RemoteSkeleton {
  final List<AiStrokeSpec> strokes;
  final double skew;
  RemoteSkeleton(this.strokes, this.skew);
}

/// POST 图片 → 服务端管线（OpenCV 自适应/彩墨/去横线 + skeletonize + 追踪）
/// → 世界坐标笔画（fit 进 maxW×maxH，中心 anchor）。
/// [origW]/[origH] 为解码后原图尺寸（服务端内部会缩放，坐标已折算回原图）。
/// 失败返回 null（调用方降级到本地骨架化）。
Future<RemoteSkeleton?> fetchRemoteSkeleton(
  Uint8List imgBytes, {
  required ui.Offset anchor,
  required double maxW,
  required double maxH,
  required double gScale,
  required int origW,
  required int origH,
  int maxSide = 1024,
}) async {
  try {
    final b64 = base64Encode(imgBytes);
    final resp = await http
        .post(Uri.parse(skeletonEndpoint),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'image': b64, 'max_side': maxSide}))
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) return null;
    final obj = jsonDecode(resp.body) as Map<String, dynamic>;
    final rawStrokes = obj['strokes'] as List?;
    if (rawStrokes == null) return null;
    final imgW = (obj['w'] as num).toDouble();
    final imgH = (obj['h'] as num).toDouble();
    final skew = (obj['skew'] as num).toDouble();
    // 服务端图 → 原图 坐标系数
    final sx = origW / imgW;
    final sy = origH / imgH;
    final out = <AiStrokeSpec>[];
    for (final s in rawStrokes) {
      final ptsJson = (s['points'] as List)
          .map((p) => ui.Offset((p[0] as num).toDouble() * sx,
              (p[1] as num).toDouble() * sy))
          .toList();
      final width = (s['width'] as num).toDouble();
      if (ptsJson.length < 2) continue;
      // 原图坐标 → 世界坐标（内容 fit 进 maxW×maxH，中心 anchor）
      final placed = ptsJson
          .map((p) => ui.Offset(
                anchor.dx + (p.dx - origW / 2) * gScale,
                anchor.dy + (p.dy - origH / 2) * gScale,
              ))
          .toList();
      out.add(AiStrokeSpec(
        color: const ui.Color(0xFFF6F1E4),
        size: (width * gScale).clamp(2.5, 7.0),
        points: placed,
      ));
    }
    return RemoteSkeleton(out, skew);
  } catch (_) {
    return null;
  }
}
