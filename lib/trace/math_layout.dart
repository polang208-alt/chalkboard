import 'dart:math' as math;
import 'dart:ui' as ui;

import '../ai/stroke_library.dart' show AiStrokeSpec;
import 'text_strokes.dart' show TextStrokes;

/// 数学式二维排版（LaTeX 封闭子集）。
///
/// 支持：`\frac{分子}{分母}`、`^{上标}`、`_{下标}`、`\sqrt{}`、`\sqrt[n]{}`，
/// 以及我们已有字形的符号宏（`\times \div \pm \le \ge \ne \approx \pi \sum \int
/// \infty`）。其余宏**降级为普通文本并告警**，绝不静默丢掉。
///
/// 排版用递归盒模型（width / ascent / descent），分数线与根号横线是**合成笔画**。
/// 数学式不折行（超宽由调用方缩字号），与普通文本混排时按基线对齐。
class MathLayout {
  MathLayout._();

  /// 数学轴（分数线高度）：基线以上 0.28em。
  static const double axisEm = 0.28;

  /// 上下标缩放。
  static const double scriptScale = 0.7;

  /// 分式分子分母缩放。
  static const double fracScale = 0.78;

  /// 符号宏 → 码点（只收我们真有字形的）。
  static const Map<String, int> symbolMacros = {
    'times': 0xD7,
    'div': 0xF7,
    'pm': 0xB1,
    'le': 0x2264,
    'leq': 0x2264,
    'ge': 0x2265,
    'geq': 0x2265,
    'ne': 0x2260,
    'neq': 0x2260,
    'approx': 0x2248,
    'pi': 0x3C0,
    'sum': 0x2211,
    'int': 0x222B,
    'infty': 0x221E,
    'cdot': 0xD7,
  };

  /// 排版结果（相对 origin = 基线左端）。
  static MathLayoutResult layout(
    String tex, {
    required ui.Offset origin,
    required double fontSize,
    required ui.Color color,
    required double strokeSize,
    required bool hanziLoaded,
    bool japaneseLoaded = false,
  }) {
    final warnings = <String>[];
    final node = _parse(tex, warnings);
    final box = _layoutNode(node, fontSize, color, strokeSize, hanziLoaded,
        japaneseLoaded, warnings);
    return MathLayoutResult(
      strokes: [
        for (final s in box.strokes) _shift(s, origin),
      ],
      width: box.width,
      ascent: box.ascent,
      descent: box.descent,
      warnings: warnings,
    );
  }

  /// 只量尺寸（em 为单位，fontSize = 1），用于选字号与折行。
  static (double width, double ascent, double descent) measure(
    String tex, {
    bool hanziLoaded = false,
    bool japaneseLoaded = false,
  }) {
    final warnings = <String>[];
    final node = _parse(tex, warnings);
    final box = _layoutNode(node, 1.0, const ui.Color(0xFFFFFFFF), 1.0,
        hanziLoaded, japaneseLoaded, warnings);
    return (box.width, box.ascent, box.descent);
  }

  static AiStrokeSpec _shift(AiStrokeSpec s, ui.Offset d) => AiStrokeSpec(
        color: s.color,
        size: s.size,
        points: [for (final p in s.points) p + d],
        pressures: s.pressures,
      );

  // ---------------------------------------------------------------- 解析

  static _Node _parse(String tex, List<String> warnings) {
    final tokens = _tokenize(tex);
    var pos = 0;

    // 互相递归（组里可能有原子、原子里可能有组）→ 用 late 函数变量。
    late _Node Function() parseGroup;
    late _Node Function() parseAtom;

    parseGroup = () {
      final kids = <_Node>[];
      while (pos < tokens.length) {
        final t = tokens[pos];
        if (t == '}') {
          pos++;
          break;
        }
        if (t == '{') {
          pos++;
          kids.add(parseGroup());
          continue;
        }
        if (t == '^' || t == '_') {
          pos++;
          final arg = parseAtom();
          final base = kids.isEmpty ? _Glyph(0x20) : kids.removeLast();
          final prev = base is _Script ? base : null;
          kids.add(_Script(
            prev?.base ?? base,
            t == '^' ? arg : prev?.sup,
            t == '_' ? arg : prev?.sub,
          ));
          continue;
        }
        kids.add(parseAtom());
      }
      return kids.length == 1 ? kids.first : _Row(kids);
    };

    parseAtom = () {
      if (pos >= tokens.length) return _Glyph(0x20);
      final t = tokens[pos];
      if (t == '{') {
        pos++;
        return parseGroup();
      }
      if (t.startsWith(r'\')) {
        pos++;
        final name = t.substring(1);
        if (name == 'frac') {
          final num = parseAtom();
          final den = parseAtom();
          return _Frac(num, den);
        }
        if (name == 'sqrt') {
          _Node? index;
          if (pos < tokens.length && tokens[pos] == '[') {
            pos++;
            final kids = <_Node>[];
            while (pos < tokens.length && tokens[pos] != ']') {
              kids.add(parseAtom());
            }
            if (pos < tokens.length) pos++; // ']'
            index = kids.length == 1 ? kids.first : _Row(kids);
          }
          return _Sqrt(parseAtom(), index);
        }
        final cp = symbolMacros[name];
        if (cp != null) return _Glyph(cp);
        warnings.add('不支持的数学宏「\\$name」，已按普通文本排');
        return _Text(name);
      }
      pos++;
      return _Glyph(t.runes.first);
    };

    return parseGroup();
  }

  static List<String> _tokenize(String tex) {
    final out = <String>[];
    final runes = tex.runes.toList();
    var i = 0;
    while (i < runes.length) {
      final ch = String.fromCharCode(runes[i]);
      if (ch == r'\') {
        final buf = StringBuffer(r'\');
        i++;
        while (i < runes.length) {
          final c = String.fromCharCode(runes[i]);
          if (RegExp(r'[A-Za-z]').hasMatch(c)) {
            buf.write(c);
            i++;
          } else {
            break;
          }
        }
        if (buf.length == 1 && i < runes.length) {
          // 单字符转义（\{ \} \, 等）按字面处理
          buf.write(String.fromCharCode(runes[i]));
          i++;
        }
        out.add(buf.toString());
        continue;
      }
      if (ch == '{' ||
          ch == '}' ||
          ch == '^' ||
          ch == '_' ||
          ch == '[' ||
          ch == ']') {
        out.add(ch);
        i++;
        continue;
      }
      if (ch.trim().isEmpty) {
        i++;
        continue;
      }
      out.add(ch);
      i++;
    }
    return out;
  }

  // ---------------------------------------------------------------- 排版

  static _Box _layoutNode(
    _Node n,
    double fs,
    ui.Color color,
    double size,
    bool hanziLoaded,
    bool japaneseLoaded,
    List<String> warnings,
  ) {
    switch (n) {
      case _Glyph(:final cp):
        final (specs, em, skipped) = TextStrokes.charSpecs(
          cp,
          cellOrigin: ui.Offset(0, -0.86 * fs),
          cell: fs,
          color: color,
          size: size,
          hanziLoaded: hanziLoaded,
          japaneseLoaded: japaneseLoaded,
        );
        if (skipped != null && skipped.trim().isNotEmpty) {
          warnings.add('数学式里的「$skipped」没有字形');
        }
        return _Box(em * fs, 0.86 * fs, 0.14 * fs, specs);

      case _Text(:final s):
        final kids = [for (final cp in s.runes) _Glyph(cp)];
        return _layoutNode(
            _Row(kids), fs, color, size, hanziLoaded, japaneseLoaded, warnings);

      case _Row(:final kids):
        var x = 0.0;
        var asc = 0.0, desc = 0.0;
        final out = <AiStrokeSpec>[];
        for (final k in kids) {
          final b = _layoutNode(
              k, fs, color, size, hanziLoaded, japaneseLoaded, warnings);
          for (final s in b.strokes) {
            out.add(_shift(s, ui.Offset(x, 0)));
          }
          x += b.width;
          asc = math.max(asc, b.ascent);
          desc = math.max(desc, b.descent);
        }
        return _Box(x, asc, desc, out);

      case _Script(:final base, :final sup, :final sub):
        final b = _layoutNode(
            base, fs, color, size, hanziLoaded, japaneseLoaded, warnings);
        final out = <AiStrokeSpec>[...b.strokes];
        var w = b.width;
        var asc = b.ascent, desc = b.descent;
        final gap = 0.04 * fs;
        if (sup != null) {
          final sb = _layoutNode(sup, fs * scriptScale, color, size,
              hanziLoaded, japaneseLoaded, warnings);
          final dy = -0.5 * fs;
          for (final s in sb.strokes) {
            out.add(_shift(s, ui.Offset(b.width + gap, dy)));
          }
          w = math.max(w, b.width + gap + sb.width);
          asc = math.max(asc, sb.ascent - dy);
        }
        if (sub != null) {
          final sb = _layoutNode(sub, fs * scriptScale, color, size,
              hanziLoaded, japaneseLoaded, warnings);
          final dy = 0.25 * fs;
          for (final s in sb.strokes) {
            out.add(_shift(s, ui.Offset(b.width + gap, dy)));
          }
          w = math.max(w, b.width + gap + sb.width);
          desc = math.max(desc, sb.descent + dy);
        }
        return _Box(w, asc, desc, out);

      case _Frac(:final num, :final den):
        final nb = _layoutNode(num, fs * fracScale, color, size, hanziLoaded,
            japaneseLoaded, warnings);
        final db = _layoutNode(den, fs * fracScale, color, size, hanziLoaded,
            japaneseLoaded, warnings);
        final axis = axisEm * fs;
        final gap = 0.10 * fs;
        final pad = 0.08 * fs;
        final w = math.max(nb.width, db.width) + pad * 2;
        final out = <AiStrokeSpec>[];
        final nx = pad + (w - pad * 2 - nb.width) / 2;
        final ny = -axis - gap - nb.descent;
        for (final s in nb.strokes) {
          out.add(_shift(s, ui.Offset(nx, ny)));
        }
        final dx = pad + (w - pad * 2 - db.width) / 2;
        final dy = -axis + gap + db.ascent;
        for (final s in db.strokes) {
          out.add(_shift(s, ui.Offset(dx, dy)));
        }
        out.add(_line(ui.Offset(pad * 0.4, -axis),
            ui.Offset(w - pad * 0.4, -axis), color, size));
        return _Box(w, axis + gap + nb.descent + nb.ascent,
            db.ascent + db.descent + gap - axis, out);

      case _Sqrt(:final radicand, :final index):
        final rb = _layoutNode(
            radicand, fs, color, size, hanziLoaded, japaneseLoaded, warnings);
        final sw = 0.42 * fs;
        final out = <AiStrokeSpec>[];
        var lead = 0.0;
        if (index != null) {
          final ib = _layoutNode(index, fs * 0.55, color, size, hanziLoaded,
              japaneseLoaded, warnings);
          lead = ib.width * 0.6;
          for (final s in ib.strokes) {
            out.add(_shift(s, ui.Offset(0, -rb.ascent * 0.9)));
          }
        }
        final top = -rb.ascent - 0.05 * fs;
        final bottom = rb.descent;
        final x0 = lead;
        final radical = <ui.Offset>[
          ui.Offset(x0, -0.30 * fs),
          ui.Offset(x0 + 0.12 * fs, -0.36 * fs),
          ui.Offset(x0 + 0.26 * fs, bottom * 0.9),
          ui.Offset(x0 + sw * 0.92, top),
          ui.Offset(x0 + sw + rb.width + 0.06 * fs, top),
        ];
        out.add(AiStrokeSpec(
          color: color,
          size: size,
          points: radical,
          pressures: List<double>.filled(radical.length, 1.0),
        ));
        final rx = x0 + sw + 0.02 * fs;
        for (final s in rb.strokes) {
          out.add(_shift(s, ui.Offset(rx, 0)));
        }
        return _Box(
            rx + rb.width + 0.06 * fs, rb.ascent + 0.08 * fs, rb.descent, out);
    }
  }

  static AiStrokeSpec _line(
          ui.Offset a, ui.Offset b, ui.Color color, double size) =>
      AiStrokeSpec(
        color: color,
        size: size,
        points: [a, b],
        pressures: const [1.0, 1.0],
      );
}

class MathLayoutResult {
  final List<AiStrokeSpec> strokes;
  final double width;
  final double ascent;
  final double descent;
  final List<String> warnings;

  const MathLayoutResult({
    required this.strokes,
    required this.width,
    required this.ascent,
    required this.descent,
    required this.warnings,
  });
}

sealed class _Node {}

class _Glyph extends _Node {
  final int cp;
  _Glyph(this.cp);
}

class _Text extends _Node {
  final String s;
  _Text(this.s);
}

class _Row extends _Node {
  final List<_Node> kids;
  _Row(this.kids);
}

class _Frac extends _Node {
  final _Node num;
  final _Node den;
  _Frac(this.num, this.den);
}

class _Script extends _Node {
  final _Node base;
  final _Node? sup;
  final _Node? sub;
  _Script(this.base, this.sup, this.sub);
}

class _Sqrt extends _Node {
  final _Node radicand;
  final _Node? index;
  _Sqrt(this.radicand, this.index);
}

class _Box {
  final double width;
  final double ascent;
  final double descent;
  final List<AiStrokeSpec> strokes;
  const _Box(this.width, this.ascent, this.descent, this.strokes);
}
