import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

/// OCR 文本框（原图坐标）。
class OcrLine {
  final ui.Rect rect;
  final String text;
  final double score;
  OcrLine(this.rect, this.text, this.score);
}

const ocrEndpoint =
    'https://11439-agqzalb5v5ai32yxwd3vojbwme.instabox.tech/ocr';

/// 获取文本检测框。服务不可达/超时 → null（静默降级为无框模式）。
Future<List<OcrLine>?> fetchOcrBoxes(
    Uint8List imgBytes, int maxSide) async {
  try {
    final b64 = base64Encode(imgBytes);
    final resp = await http
        .post(Uri.parse(ocrEndpoint),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'image': b64}))
        .timeout(const Duration(seconds: 4));
    if (resp.statusCode != 200) return null;
    final obj = jsonDecode(resp.body) as Map<String, dynamic>;
    final boxes = obj['boxes'] as List?;
    if (boxes == null) return null;
    final out = <OcrLine>[];
    for (final b in boxes) {
      final pts = (b['points'] as List)
          .map((p) => ui.Offset((p[0] as num).toDouble(),
              (p[1] as num).toDouble()))
          .toList();
      if (pts.length != 4) continue;
      var r = ui.Rect.fromPoints(pts[0], pts[0]);
      for (final p in pts.skip(1)) {
        r = r.expandToInclude(ui.Rect.fromPoints(p, p));
      }
      out.add(OcrLine(
          r, (b['text'] ?? '') as String, (b['score'] ?? 0) as double));
    }
    return out;
  } catch (_) {
    return null;
  }
}
