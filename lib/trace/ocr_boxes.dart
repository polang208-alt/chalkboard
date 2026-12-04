import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import 'endpoints.dart';

/// OCR 文本框（原图坐标）。
class OcrLine {
  final ui.Rect rect;
  final String text;
  final double score;
  OcrLine(this.rect, this.text, this.score);
}

/// 解析 OCR 服务响应（纯函数，单测覆盖）。
/// 容错：score 缺失/整型都按 num 处理（`as double` 会把 JSON int 炸成
/// TypeError，导致整个 OCR 响应被外层 catch 吞掉、誊写静默降级）。
List<OcrLine> parseOcrBoxes(Map<String, dynamic> obj) {
  final boxes = obj['boxes'];
  if (boxes is! List) return const <OcrLine>[];
  final out = <OcrLine>[];
  for (final b in boxes) {
    if (b is! Map) continue;
    final rawPts = b['points'];
    if (rawPts is! List) continue;
    final pts = <ui.Offset>[];
    for (final p in rawPts) {
      if (p is List && p.length >= 2 && p[0] is num && p[1] is num) {
        pts.add(ui.Offset((p[0] as num).toDouble(), (p[1] as num).toDouble()));
      }
    }
    if (pts.length != 4) continue;
    var r = ui.Rect.fromPoints(pts[0], pts[0]);
    for (final p in pts.skip(1)) {
      r = r.expandToInclude(ui.Rect.fromPoints(p, p));
    }
    final text = b['text'];
    final score = b['score'];
    out.add(OcrLine(
        r,
        text is String ? text : (text?.toString() ?? ''),
        score is num ? score.toDouble() : 0.0));
  }
  return out;
}

/// 获取文本检测框。服务不可达/超时 → null（静默降级为无框模式）。
Future<List<OcrLine>?> fetchOcrBoxes(
    Uint8List imgBytes, int maxSide) async {
  try {
    final b64 = base64Encode(imgBytes);
    final resp = await http
        .post(Uri.parse(ocrEndpoint()),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'image': b64}))
        .timeout(const Duration(seconds: 12));
    if (resp.statusCode != 200) return null;
    final obj = jsonDecode(resp.body);
    if (obj is! Map<String, dynamic>) return null;
    return parseOcrBoxes(obj);
  } catch (_) {
    return null;
  }
}
