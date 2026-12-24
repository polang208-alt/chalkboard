import 'dart:convert';
import 'dart:math' as math;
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

/// 合并同一行里被 OCR 拆开的相邻框（放大后常见「却写下」+「了你」；
/// 木块上的 N / E / W 常被拆成三个互相重叠的框）。
///
/// 先按「行」聚类：中心 y 相差不到 0.6×行高算同一行；行内按左边界排序后
/// 顺序合并。旧实现按中心 y 排序后直接往后合并——同一行里中心 y 略有高低
/// 的框会插队（N / E / EW 只合了 N+EW、E 单独留下，两行框还互相重叠，
/// 图文混排时会在同一位置叠写两遍字）。
///
/// 同一行的两个框：水平间距在 (-0.5×行高, 1.2×行高) 内就合并。
/// - 紧挨着 / 少量重叠（重叠不到后框宽度的 15%）：同一个词被切开，直接拼接；
/// - 明显重叠（≥ 15%）：OCR 对同一块字的重复识别（如「NE」+「EW」），把后框
///   开头与已合并文字结尾重复的字去掉再拼（→「NEW」）；对不上就跳过重复框；
/// - 只有确实隔开一段距离（> 0.15×行高）且两边都是 ASCII 字母 / 数字时才补
///   一个空格（「Hello」+「world」→「Hello world」）。
List<OcrLine> mergeOcrLines(List<OcrLine> src) {
  if (src.length < 2) return src;
  final ls = [...src]..sort((a, b) {
      final c = a.rect.center.dy.compareTo(b.rect.center.dy);
      return c != 0 ? c : a.rect.left.compareTo(b.rect.left);
    });
  final rows = <List<OcrLine>>[];
  for (final l in ls) {
    if (rows.isNotEmpty) {
      final row = rows.last;
      final ref = row.first;
      final hh = math.max(ref.rect.height, l.rect.height);
      if ((l.rect.center.dy - ref.rect.center.dy).abs() < 0.6 * hh) {
        row.add(l);
        continue;
      }
    }
    rows.add([l]);
  }
  final out = <OcrLine>[];
  for (final row in rows) {
    row.sort((a, b) => a.rect.left.compareTo(b.rect.left));
    var cur = row.first;
    for (final l in row.skip(1)) {
      final hh = math.max(cur.rect.height, l.rect.height);
      final gap = l.rect.left - cur.rect.right;
      if (gap < 1.2 * hh && gap > -0.5 * hh) {
        var text = l.text;
        final overlap = -gap;
        if (overlap > 0.15 * l.rect.width) {
          // 明显重叠：后框可能重复识别了已合并文字的一部分（NE + EW → NEW）。
          final rest = _stripOverlapPrefix(cur.text, l.text);
          if (rest != null) {
            if (rest.isEmpty) continue; // 完全重复，跳过
            text = rest;
          } else if (l.rect.center.dx <= cur.rect.right) {
            // 没有重复的字、且后框中心还在已合并框里：同一块字的另一种读法，跳过。
            continue;
          } else {
            // 后框中心伸出了已合并框：是相邻的另一个字，只是框边压了一点
            // （N + E + W 三个框互相搭边 → NEW）。
            text = l.text;
          }
        } else {
          final sep = gap > 0.15 * hh &&
                  RegExp(r'[A-Za-z0-9]$').hasMatch(cur.text) &&
                  RegExp(r'^[A-Za-z0-9]').hasMatch(l.text)
              ? ' '
              : '';
          text = sep + l.text;
        }
        cur = OcrLine(cur.rect.expandToInclude(l.rect), cur.text + text,
            math.min(cur.score, l.score));
      } else {
        out.add(cur);
        cur = l;
      }
    }
    out.add(cur);
  }
  return out;
}

/// 重叠合并时去掉 [next] 开头与 [cur] 结尾重复的部分（按最长匹配）；
/// 完全对不上返回 null（说明是重复识别的另一个读法）。
String? _stripOverlapPrefix(String cur, String next) {
  final maxK = math.min(cur.length, next.length);
  for (var k = maxK; k > 0; k--) {
    if (cur.endsWith(next.substring(0, k))) return next.substring(k);
  }
  return null;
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
