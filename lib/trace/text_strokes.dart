import 'dart:math' as math;
import 'dart:ui' as ui;

import '../ai/stroke_library.dart' show AiStrokeSpec;
import 'hangul_strokes.dart';
import 'hanzi_strokes.dart';
import 'japanese_strokes.dart';
import 'latin_extended.dart';
import 'latin_strokes.dart';
import 'math_layout.dart';
import 'math_strokes.dart';
import 'punct_strokes.dart';
import 'transcribe_geometry.dart';

class TextLayoutResult {
  final List<AiStrokeSpec> strokes;
  final Set<String> skipped;
  final int lineCount;
  final double fontSize;

  /// 排版告警（如不支持的数学宏、缺字形），调用方应展示。
  final List<String> warnings;

  const TextLayoutResult({
    required this.strokes,
    required this.skipped,
    required this.lineCount,
    required this.fontSize,
    this.warnings = const [],
  });
}

/// 单字符排版结果：笔画 + 步进（em）+ 未收录字符（null = 已收录或空白）。
typedef CharSpecs = (
  List<AiStrokeSpec> strokes,
  double advanceEm,
  String? skipped,
);

/// 把文本重写成粉笔笔画（世界坐标）。
///
/// 这里是「誊写」的纯排版核心：汉字走 medians 笔顺，标点/数字走自绘库，
/// ASCII 字母走 Hershey 单线字形；未收录字符跳过并计数，绝不静默画错。
/// 与图片、OCR、涂鸦骨架化解耦，便于单测和自动化预览。
///
/// 逐字符字形分派抽在 [charSpecs]（单一真源）：誊写与 AI 写字共用同一套
/// 字形优先级，避免两处各写一遍后悄悄走偏。
class TextStrokes {
  TextStrokes._();

  static const double defaultRenderScale = 2.5;

  /// 排版步进（em）：全宽 1em；空格 0.34em；ASCII 走 Hershey 比例步进。
  static double advanceEm(int cp) {
    final math = MathStrokes.advanceEm(cp);
    if (math > 0) return math;
    if (cp >= 0x2E80) return 1.0;
    if (LatinStrokes.isWordSpace(cp)) return 0.34;
    final em = LatinStrokes.advanceEm(cp);
    if (em > 0) return em;
    final ext = LatinExtended.advanceEm(cp);
    return ext > 0 ? ext : 0.5;
  }

  /// 单字符 → 世界坐标笔画。
  ///
  /// [cellOrigin] 是字格左上角，[cell] 是字格边长（世界单位），
  /// 基线固定在字格顶部往下 0.86 处。字形优先级：
  /// 韩文 → 日文（含假名的行）→ 汉字 medians → Hershey ASCII →
  /// 重音拉丁 → 自绘标点 → 记为未收录。
  static CharSpecs charSpecs(
    int cp, {
    required ui.Offset cellOrigin,
    required double cell,
    required ui.Color color,
    required double size,
    required bool hanziLoaded,
    bool japaneseLoaded = false,
    bool hasKana = false,
  }) {
    final baseline = cellOrigin.dy + cell * 0.86;

    if (HangulStrokes.isSyllable(cp) || HangulStrokes.isJamo(cp)) {
      return (
        HangulStrokes.specsFor(
          cp,
          cellOrigin: cellOrigin,
          cellW: cell,
          cellH: cell,
          color: color,
          size: size,
        ),
        advanceEm(cp),
        null,
      );
    }

    if (hasKana &&
        (JapaneseStrokes.isKana(cp) ||
            (japaneseLoaded && JapaneseStrokes.isKanji(cp)))) {
      return (
        JapaneseStrokes.specsFor(
          cp,
          cellOrigin: cellOrigin,
          cellW: cell,
          cellH: cell,
          color: color,
          size: size,
        ),
        advanceEm(cp),
        null,
      );
    }

    final glyph = hanziLoaded ? HanziStrokes.strokes(cp) : null;
    if (glyph != null) {
      final cellScale = cell / 1024.0;
      final out = <AiStrokeSpec>[];
      for (final sp in glyph) {
        final pts = <ui.Offset>[
          for (final gp in sp)
            ui.Offset(
              cellOrigin.dx + gp.dx * cellScale,
              baseline - gp.dy * cellScale,
            ),
        ];
        out.add(AiStrokeSpec(
          color: color,
          size: size,
          points: pts,
          pressures: List<double>.filled(pts.length, 1.0),
        ));
      }
      return (out, advanceEm(cp), null);
    }

    // ASCII 字母/数字/标点：Hershey 单线字形，比例步进。
    // 放在 Punct 之前：ASCII 数字/标点不再用全角 1em 格子，
    // 否则会与拉丁字母的 0.7em 字高和比例步进冲突。
    final latin = LatinStrokes.glyph(cp);
    if (latin != null) {
      return (
        LatinStrokes.specsFor(
          cp,
          baselineOrigin: ui.Offset(cellOrigin.dx, baseline),
          fontSize: cell,
          color: color,
          size: size,
        ),
        latin.advanceEm,
        null,
      );
    }

    // 重音/特殊拉丁字母：Hershey 基字形 + 手绘记号，完全离线。
    if (LatinExtended.isSupported(cp)) {
      return (
        LatinExtended.specsFor(
          cp,
          baselineOrigin: ui.Offset(cellOrigin.dx, baseline),
          fontSize: cell,
          color: color,
          size: size,
        ),
        LatinExtended.advanceEm(cp),
        null,
      );
    }

    // 数学符号（× ÷ √ ≤ ≥ ≠ ≈ ± π …）：手绘单线字形。
    if (MathStrokes.isSupported(cp)) {
      return (
        MathStrokes.specsFor(
          cp,
          cellOrigin: cellOrigin,
          cellW: cell,
          cellH: cell,
          color: color,
          size: size,
        ),
        MathStrokes.advanceEm(cp),
        null,
      );
    }

    if (PunctStrokes.strokes(cp) != null) {
      return (
        PunctStrokes.specsFor(
          cp,
          cellOrigin: cellOrigin,
          cellW: cell,
          cellH: cell,
          color: color,
          size: size,
        ),
        advanceEm(cp),
        null,
      );
    }

    return (const <AiStrokeSpec>[], advanceEm(cp), String.fromCharCode(cp));
  }

  /// 把一段文字直接写进世界坐标矩形（AI 意图「写字」用）。
  ///
  /// 与 [layout] 的区别：不需要 OCR 行框与图片坐标，直接按矩形宽度折行、
  /// 按矩形高度定字号，输出世界坐标笔画。字形分派与誊写共用 [charSpecs]。
  ///
  /// `$...$` 之间按**数学式**排版（`MathLayout`：分式/上下标/根号），与普通文本
  /// 按基线混排；数学式不折行，超宽由字号收敛处理。
  static TextLayoutResult write({
    required String text,
    required ui.Rect rect,
    required ui.Color color,
    required double strokeSize,
    required bool hanziLoaded,
    bool japaneseLoaded = false,
  }) {
    final explicit = text
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (explicit.isEmpty) {
      return const TextLayoutResult(
          strokes: [], skipped: {}, lineCount: 0, fontSize: 0);
    }

    final warnings = <String>[];
    final lineAtoms = <List<_Atom>>[];
    for (final line in explicit) {
      lineAtoms.add(_atomsOf(line, warnings));
    }

    // 字号：先按「不折行」估最宽行，再与高度一起定。
    var maxEm = 0.0;
    for (final atoms in lineAtoms) {
      var em = 0.0;
      for (final a in atoms) {
        em += a.widthEm(hanziLoaded, japaneseLoaded);
      }
      maxEm = math.max(maxEm, em);
    }
    final byWidth = maxEm > 0 ? rect.width / maxEm : rect.height;
    final byHeight = rect.height / (lineAtoms.length * 1.32);
    var fontSize = math.min(byWidth, byHeight).clamp(12.0, 160.0);
    if (fontSize <= 0) fontSize = 12.0;

    _WritePass pass = _layoutLines(lineAtoms, rect, fontSize, color, strokeSize,
        hanziLoaded, japaneseLoaded, warnings);
    // 行数变多后重新收字号，保证整块不溢出矩形高度（最多收敛两轮）。
    for (var i = 0; i < 2 && pass.totalHeight > rect.height + 0.5; i++) {
      if (fontSize <= 12.0) break;
      fontSize = math.max(12.0, fontSize * rect.height / pass.totalHeight);
      pass = _layoutLines(lineAtoms, rect, fontSize, color, strokeSize,
          hanziLoaded, japaneseLoaded, warnings);
    }
    if (pass.strokes.isEmpty) {
      return TextLayoutResult(
          strokes: const [],
          skipped: pass.skipped,
          lineCount: 0,
          fontSize: 0,
          warnings: warnings);
    }
    return TextLayoutResult(
      strokes: pass.strokes,
      skipped: pass.skipped,
      lineCount: pass.lineCount,
      fontSize: fontSize,
      warnings: warnings,
    );
  }

  /// 图文混排：把每行文字原位写进各自的框（世界坐标，由 OCR 行框等比映射而来）。
  ///
  /// 与 [layout] 的区别：不重排、不设全局最小字号——每行单独定字号，取
  /// 「框高」与「框宽 ÷ 该行自然宽度」的较小值，字格顶贴框顶、左对齐框左边，
  /// 文字不会越出自己的框、盖住旁边的线条。只画有可描字符的行：整行都画不出来
  /// （空行 / 纯未收录字符）或一半以上画不出来时整行留白，不冒险写半句话；
  /// 个别未收录字符跳过并记入 [TextLayoutResult.skipped]（与誊写共用 [charSpecs]）。
  ///
  /// [TextLayoutResult.fontSize] 是各行字格（em）的中位数，仅作参考。
  static TextLayoutResult layoutInBoxes({
    required List<(ui.Rect, String)> boxes,
    required ui.Color color,
    required bool hanziLoaded,
    bool japaneseLoaded = false,
  }) {
    final strokes = <AiStrokeSpec>[];
    final skipped = <String>{};
    final cells = <double>[];
    final placed = <ui.Rect>[];
    var lineCount = 0;
    for (final (rect, raw) in boxes) {
      final text = raw.trim();
      if (text.isEmpty ||
          !rect.isFinite ||
          rect.width <= 0 ||
          rect.height <= 0) {
        continue;
      }
      // 与已写出的行重叠（同一行被 OCR 拆出的重复 / 重叠框）：跳过，
      // 避免同一位置叠写两遍字。
      if (placed.any(
          (p) => p.contains(rect.center) || rect.contains(p.center))) {
        continue;
      }
      final hasKana = JapaneseStrokes.hasKana(text);
      var naturalEm = 0.0;
      for (final cp in text.runes) {
        naturalEm += advanceEm(cp);
      }
      if (naturalEm <= 0) continue;
      // 字号：高不超过框高，宽不超过框宽（同一页里标题与正文各自按自己的框定）。
      final cell = math.min(rect.height, rect.width / naturalEm);
      if (cell <= 0 || !cell.isFinite) continue;
      // 笔宽跟字号走：大字粗、小字细，避免小字被粗笔糊成一团。
      final stroke = (cell * 0.055).clamp(0.5, 2.4).toDouble();
      final lineStrokes = <AiStrokeSpec>[];
      final lineSkipped = <String>{};
      var drawable = 0;
      var cursor = rect.left;
      for (final cp in text.runes) {
        final (specs, em, skippedChar) = charSpecs(
          cp,
          cellOrigin: ui.Offset(cursor, rect.top),
          cell: cell,
          color: color,
          size: stroke,
          hanziLoaded: hanziLoaded,
          japaneseLoaded: japaneseLoaded,
          hasKana: hasKana,
        );
        if (specs.isNotEmpty) {
          lineStrokes.addAll(specs);
          drawable++;
        } else if (skippedChar != null && skippedChar.trim().isNotEmpty) {
          lineSkipped.add(skippedChar);
        }
        cursor += em * cell;
      }
      if (drawable == 0 || lineSkipped.length > drawable) continue;
      strokes.addAll(lineStrokes);
      skipped.addAll(lineSkipped);
      placed.add(rect);
      cells.add(cell);
      lineCount++;
    }
    cells.sort();
    return TextLayoutResult(
      strokes: strokes,
      skipped: skipped,
      lineCount: lineCount,
      fontSize: cells.isEmpty ? 0 : cells[cells.length ~/ 2],
    );
  }

  /// 一行拆成原子：普通字符 / 数学式（`$...$`，整体不可断）。
  static List<_Atom> _atomsOf(String line, List<String> warnings) {
    final out = <_Atom>[];
    final runes = line.runes.toList();
    var i = 0;
    while (i < runes.length) {
      if (runes[i] == 0x24) {
        var j = i + 1;
        while (j < runes.length && runes[j] != 0x24) {
          j++;
        }
        if (j < runes.length && j > i + 1) {
          out.add(_Atom.math(String.fromCharCodes(runes.sublist(i + 1, j))));
          i = j + 1;
          continue;
        }
        warnings.add('数学式缺少配对的 \$，已按普通字符排');
      }
      out.add(_Atom.char(runes[i]));
      i++;
    }
    return out;
  }

  static _WritePass _layoutLines(
    List<List<_Atom>> lineAtoms,
    ui.Rect rect,
    double fontSize,
    ui.Color color,
    double strokeSize,
    bool hanziLoaded,
    bool japaneseLoaded,
    List<String> warnings,
  ) {
    // 折行：原子粒度，数学式不可断；西文优先在空格处断。
    final maxEmPerLine = math.max(1.0, rect.width / fontSize);
    final wrapped = <List<_Atom>>[];
    for (final atoms in lineAtoms) {
      var cur = <_Atom>[];
      var em = 0.0;
      var lastSpace = -1;
      for (final a in atoms) {
        final w = a.widthEm(hanziLoaded, japaneseLoaded);
        if (em + w > maxEmPerLine && cur.isNotEmpty) {
          final cut = (lastSpace > 0) ? lastSpace + 1 : cur.length;
          wrapped.add(cur.sublist(0, cut));
          cur = cur.sublist(cut);
          em = 0.0;
          for (final rest in cur) {
            em += rest.widthEm(hanziLoaded, japaneseLoaded);
          }
          lastSpace = -1;
        }
        cur.add(a);
        em += w;
        if (a.isSpace) lastSpace = cur.length - 1;
      }
      if (cur.isNotEmpty) wrapped.add(cur);
    }

    final strokes = <AiStrokeSpec>[];
    final skipped = <String>{};
    var y = rect.top;
    var lineCount = 0;
    for (final atoms in wrapped) {
      if (atoms.isEmpty) continue;
      var asc = 0.86 * fontSize, desc = 0.14 * fontSize;
      for (final a in atoms) {
        final m = a.metrics(hanziLoaded, japaneseLoaded);
        asc = math.max(asc, m.$1 * fontSize);
        desc = math.max(desc, m.$2 * fontSize);
      }
      final step = math.max(fontSize * 1.32, asc + desc + 0.10 * fontSize);
      final baseline = y + asc;
      var cursor = rect.left;
      final plain = String.fromCharCodes([
        for (final a in atoms)
          if (a.cp != null) a.cp!,
      ]);
      final hasKana = JapaneseStrokes.hasKana(plain);
      for (final a in atoms) {
        if (a.tex != null) {
          final r = MathLayout.layout(
            a.tex!,
            origin: ui.Offset(cursor, baseline),
            fontSize: fontSize,
            color: color,
            strokeSize: strokeSize,
            hanziLoaded: hanziLoaded,
            japaneseLoaded: japaneseLoaded,
          );
          strokes.addAll(r.strokes);
          warnings.addAll(r.warnings);
          cursor += r.width;
          continue;
        }
        final (specs, em, skippedChar) = charSpecs(
          a.cp!,
          cellOrigin: ui.Offset(cursor, baseline - 0.86 * fontSize),
          cell: fontSize,
          color: color,
          size: strokeSize,
          hanziLoaded: hanziLoaded,
          japaneseLoaded: japaneseLoaded,
          hasKana: hasKana,
        );
        strokes.addAll(specs);
        if (skippedChar != null && skippedChar.trim().isNotEmpty) {
          skipped.add(skippedChar);
        }
        cursor += em * fontSize;
      }
      y += step;
      lineCount++;
    }
    return _WritePass(strokes, skipped, lineCount, y - rect.top);
  }

  static TextLayoutResult layout({
    required List<(ui.Rect, String)> lines,
    required int imageW,
    required int imageH,
    required ui.Size contentBox,
    required ui.Offset anchor,
    required bool hanziLoaded,
    bool japaneseLoaded = false,
    double detectedStrokeWidth = 0,
    double renderScale = defaultRenderScale,
    ui.Color color = const ui.Color(0xFFF6F1E4),
  }) {
    final geo = TranscribeLayout.compute(
      lines: lines,
      w: imageW,
      h: imageH,
      contentW: contentBox.width,
      contentH: contentBox.height,
      renderScale: renderScale,
    );
    final fontSize = geo.fontSize;
    final rw = (contentBox.width * renderScale).round();
    final rh = (contentBox.height * renderScale).round();
    final laid = [for (final g in geo.laid) (g.text, g.cx, g.cy)];

    // 笔宽：以原图检测到的笔画粗细为基准，但必须压缩——誊写用标准稠密字形，
    // 同样绝对笔宽在密排笔画上更易粘连；无骨架时按字格 2.4% 估算。
    final cellWorld = fontSize / renderScale;
    final baseW = detectedStrokeWidth > 0
        ? math.min(detectedStrokeWidth * 0.62, cellWorld * 0.032)
        : cellWorld * 0.024;
    final strokeWorld = baseW.clamp(1.0, 5.0);

    final all = <AiStrokeSpec>[];
    final skipped = <String>{};
    var lineCount = 0;
    for (final (text, cx, cy) in laid) {
      lineCount++;
      final hasKana = JapaneseStrokes.hasKana(text);
      var cursor = cx;
      final cellTop = cy - fontSize / 2;
      for (final cp in text.runes) {
        final (specs, em, skippedChar) = charSpecs(
          cp,
          cellOrigin: ui.Offset(
            anchor.dx + (cursor - rw / 2) / renderScale,
            anchor.dy + (cellTop - rh / 2) / renderScale,
          ),
          cell: cellWorld,
          color: color,
          size: strokeWorld,
          hanziLoaded: hanziLoaded,
          japaneseLoaded: japaneseLoaded,
          hasKana: hasKana,
        );
        all.addAll(specs);
        if (skippedChar != null && skippedChar.trim().isNotEmpty) {
          skipped.add(skippedChar); // 空格静默跳过
        }
        cursor += em * fontSize;
      }
    }
    return TextLayoutResult(
      strokes: all,
      skipped: skipped,
      lineCount: lineCount,
      fontSize: fontSize,
    );
  }
}

/// 写字时的一个原子：普通字符或整段数学式。
class _Atom {
  final int? cp;
  final String? tex;
  const _Atom.char(int this.cp) : tex = null;
  const _Atom.math(String this.tex) : cp = null;

  bool get isSpace => cp == 0x20;

  double widthEm(bool hanziLoaded, bool japaneseLoaded) => tex == null
      ? TextStrokes.advanceEm(cp!)
      : MathLayout.measure(tex!,
              hanziLoaded: hanziLoaded, japaneseLoaded: japaneseLoaded)
          .$1;

  /// (ascent, descent)，单位 em。
  (double, double) metrics(bool hanziLoaded, bool japaneseLoaded) {
    if (tex == null) return (0.86, 0.14);
    final m = MathLayout.measure(tex!,
        hanziLoaded: hanziLoaded, japaneseLoaded: japaneseLoaded);
    return (m.$2, m.$3);
  }
}

class _WritePass {
  final List<AiStrokeSpec> strokes;
  final Set<String> skipped;
  final int lineCount;
  final double totalHeight;
  const _WritePass(
      this.strokes, this.skipped, this.lineCount, this.totalHeight);
}
