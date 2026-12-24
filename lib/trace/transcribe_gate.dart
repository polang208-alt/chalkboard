import 'hangul_strokes.dart';
import 'latin_extended.dart';
import 'latin_strokes.dart';
import 'ocr_boxes.dart';
import 'punct_strokes.dart';

/// 判断 OCR 文本是否值得走「誊写重写」。
///
/// 图上的尺寸标注、孤立字母、日语假名、韩文/西里尔等未支持文字也会被 OCR
/// 命中；把它们改写成几行字属于「完全不相干」。这里的规则是：
/// - 至少 4 个可誊写字符（汉字或 ASCII 字母）；
/// - 未支持字符 ≤ 2（避免日文假名/重音字母/西里尔被大面积静默丢弃）。
///
/// 标点和数字可以随文字一起重写，但不单独作为「有文字」的证据。
class TranscribeGate {
  TranscribeGate._();

  static bool isCjk(int cp) => cp >= 0x3400 && cp <= 0x9FFF;

  static ({int textChars, int unsupported, bool allows}) count(
      Iterable<String> lines) {
    var textChars = 0;
    var unsupported = 0;
    for (final line in lines) {
      for (final cp in line.runes) {
        if (cp == 0x20 || cp == 0x09 || cp == 0x0A || cp == 0x0D) continue;
        if (isCjk(cp) ||
            (cp >= 0x3041 && cp <= 0x30FA) ||
            HangulStrokes.isSyllable(cp) ||
            HangulStrokes.isJamo(cp) ||
            LatinStrokes.isLatinLetter(cp) ||
            LatinExtended.isLetter(cp)) {
          textChars++;
        } else if (LatinExtended.isSupported(cp) ||
            PunctStrokes.strokes(cp) != null ||
            (cp >= 0x30 && cp <= 0x39)) {
          // 伴随文字的标点/数字，不单独计数。
        } else {
          unsupported++;
        }
      }
    }
    return (
      textChars: textChars,
      unsupported: unsupported,
      allows: textChars >= 4 && unsupported <= 2,
    );
  }

  /// 带框位置 / 置信度的誊写资格：在 [count] 的「≥4 个可誊写字」之外，放行
  /// 「醒目的短文字」——行高 ≥ 图高 [prominentHeightRatio]（默认 8%）、
  /// 置信度 ≥ [prominentScore]（默认 0.8）、至少 1 个可誊写字且未支持 ≤2。
  ///
  /// 木块上的「NEW」（行高 123/441 ≈ 28%、置信 0.94）这类标题 / 招牌字应该重写；
  /// 工程图上的尺寸标注（R10、PCB）字号小（行高远不到图高 8%），仍不触发整页改写。
  static bool allowsOcr(
    List<OcrLine> lines, {
    required int imageH,
    double prominentHeightRatio = 0.08,
    double prominentScore = 0.8,
  }) {
    if (lines.isEmpty) return false;
    if (count(lines.map((l) => l.text)).allows) return true;
    if (imageH <= 0) return false;
    for (final l in lines) {
      final one = count([l.text]);
      if (one.textChars < 1 || one.unsupported > 2) continue;
      if (l.score < prominentScore) continue;
      if (l.rect.height < imageH * prominentHeightRatio) continue;
      return true;
    }
    return false;
  }
}
