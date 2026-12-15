import 'dart:ui' as ui;

import 'board_observation.dart';

/// readback 与本地 OCR 的一致性结论。
///
/// 定位：**提示，不阻断**。本地 OCR 自己也可能读错（模型未加载/清晰度差/
/// 手写潦草），所以不一致只追加一条告警让用户核对，绝不因此拒绝落笔。
class ReadbackCheck {
  /// 一致（或没有可比数据）。
  final bool matched;

  /// 是否真的做了对比（模型给了 readback，且至少有区域带本地 OCR 标注）。
  final bool compared;

  /// 需要展示的告警文案；null = 没问题或没法对比。
  final String? warning;

  /// OCR 文本被 readback 覆盖的比例（0~1）。
  final double coverage;

  const ReadbackCheck({
    required this.matched,
    required this.compared,
    this.warning,
    this.coverage = 1,
  });

  static const ReadbackCheck skipped =
      ReadbackCheck(matched: true, compared: false, coverage: 1);
}

/// 对比模型自报的 [readback] 与板面快照里的本地 OCR 标注。
///
/// - 只采信 `source == 'local_ocr'` 的标注：`vlm_readback` 是模型上一轮
///   自己写的，拿它对比等于自己跟自己核对。
/// - [targets] 非空时只对比与目标区域相交的簇（模型只读用户指的那一块时，
///   整板其余文字不该被算作「漏读」）。
/// - 覆盖率按字符多重集计算：去空白与标点、英文转小写、保留汉字/假名/谚文
///   与数字/常见运算符。
ReadbackCheck checkReadback({
  required String? readback,
  required BoardSnapshot snapshot,
  List<ui.Rect> targets = const [],
  double minCoverage = 0.6,
}) {
  if (readback == null || readback.trim().isEmpty) return ReadbackCheck.skipped;
  final ocr = _ocrText(snapshot, targets);
  if (ocr.isEmpty) return ReadbackCheck.skipped;
  final ocrNorm = _normalize(ocr);
  final readNorm = _normalize(readback);
  if (ocrNorm.isEmpty) return ReadbackCheck.skipped;
  final cov = _coverage(ocrNorm, readNorm);
  if (cov >= minCoverage) {
    return ReadbackCheck(matched: true, compared: true, coverage: cov);
  }
  return ReadbackCheck(
    matched: false,
    compared: true,
    coverage: cov,
    warning: '本地 OCR 读到「${_clip(ocr)}」，与模型读到的'
        '「${_clip(readback)}」不一致，请核对',
  );
}

String _ocrText(BoardSnapshot snapshot, List<ui.Rect> targets) {
  final parts = <String>[];
  for (final r in snapshot.regions) {
    final a = snapshot.annotations[r.id];
    if (a == null || a.source != 'local_ocr') continue;
    final t = (a.text ?? a.latex ?? '').trim();
    if (t.isEmpty) continue;
    if (targets.isNotEmpty &&
        !targets.any((tgt) => _overlapArea(r.rect, tgt) > 0)) {
      continue;
    }
    parts.add(t);
  }
  return parts.join(' ');
}

double _overlapArea(ui.Rect a, ui.Rect b) {
  final i = a.intersect(b);
  return i.width > 0 && i.height > 0 ? i.width * i.height : 0;
}

/// 归一化：保留汉字/假名/谚文、字母（转小写）、数字与常见数学符号。
String _normalize(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    final cjk = (r >= 0x4e00 && r <= 0x9fff) ||
        (r >= 0x3040 && r <= 0x30ff) ||
        (r >= 0xac00 && r <= 0xd7af);
    final digit = r >= 0x30 && r <= 0x39;
    final upper = r >= 0x41 && r <= 0x5a;
    final lower = r >= 0x61 && r <= 0x7a;
    if (cjk || digit || lower) {
      b.writeCharCode(r);
    } else if (upper) {
      b.writeCharCode(r + 32);
    } else if ('+-×÷=<>≤≥≠≈π'.runes.contains(r)) {
      b.writeCharCode(r);
    }
  }
  return b.toString();
}

/// 多重集覆盖率：OCR 的字符有多少能在 readback 里找到对应。
double _coverage(String ocr, String readback) {
  final pool = <int, int>{};
  for (final r in readback.runes) {
    pool[r] = (pool[r] ?? 0) + 1;
  }
  var hit = 0;
  var total = 0;
  for (final r in ocr.runes) {
    total++;
    final c = pool[r] ?? 0;
    if (c > 0) {
      pool[r] = c - 1;
      hit++;
    }
  }
  return total == 0 ? 1 : hit / total;
}

String _clip(String s) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > 24 ? '${t.substring(0, 24)}…' : t;
}
