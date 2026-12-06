import 'dart:math' as math;
import 'dart:ui' as ui;

import '../ai/stroke_library.dart' show AiStrokeSpec;
import 'long_division.dart';
import 'text_strokes.dart' show TextStrokes;
import 'vertical_arith.dart';

/// 数学式二维排版（LaTeX 封闭子集）。
///
/// 支持：`\frac{分子}{分母}`、`^{上标}`、`_{下标}`、`\sqrt{}`、`\sqrt[n]{}`，
/// 竖式 `\vadd{12}{34}` / `\vsub` / `\vmul`（非负整数，行内容见 VerticalArith），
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
        if (name == 'axes') {
          final ns = [parseAtom(), parseAtom(), parseAtom(), parseAtom()];
          final nums = [for (final n in ns) int.tryParse(_plain(n) ?? '')];
          final ok = !nums.contains(null) &&
              nums[0]! < nums[1]! &&
              nums[2]! < nums[3]! &&
              nums[0]! <= 0 &&
              nums[1]! >= 0 &&
              nums[2]! <= 0 &&
              nums[3]! >= 0;
          if (!ok) {
            warnings.add('\\axes 需要 xmin<xmax、ymin<ymax 且包含 0，已按普通文本排');
            return _commaRow(ns);
          }
          return _Axes(nums[0]!, nums[1]!, nums[2]!, nums[3]!);
        }
        if (name == 'circle' || name == 'square') {
          final n = parseAtom();
          final v = double.tryParse(_plain(n) ?? '');
          if (v == null || v <= 0) {
            warnings.add('\\$name 需要正数参数，已按普通文本排');
            return _commaRow([n]);
          }
          return name == 'circle' ? _Circle(v) : _Square(v);
        }
        if (name == 'triangle') {
          final na = parseAtom();
          final nb = parseAtom();
          final a = double.tryParse(_plain(na) ?? '');
          final b = double.tryParse(_plain(nb) ?? '');
          if (a == null || b == null || a <= 0 || b <= 0) {
            warnings.add('\\triangle 需要两条正数直角边，已按普通文本排');
            return _commaRow([na, nb]);
          }
          return _Triangle(a, b);
        }
        if (name == 'vdiv') {
          final na = parseAtom();
          final nb = parseAtom();
          final a = _plain(na);
          final b = _plain(nb);
          if (a == null || b == null) {
            warnings.add('\\vdiv 的参数必须是整数，已按普通文本排');
            return _Row([na, _Glyph(0xF7), nb]);
          }
          return _VDiv(a, b);
        }
        if (name == 'vadd' || name == 'vsub' || name == 'vmul') {
          final na = parseAtom();
          final nb = parseAtom();
          final a = _plain(na);
          final b = _plain(nb);
          if (a == null || b == null) {
            warnings.add('\\$name 的参数必须是整数，已按普通文本排');
            final opCp =
                name == 'vmul' ? 0xD7 : (name == 'vsub' ? 0x2D : 0x2B);
            return _Row([na, _Glyph(opCp), nb]);
          }
          return _VArith(name, a, b);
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

  /// 把解析出的原子还原成纯文本（只用于竖式参数：必须是整数）。
  static String? _plain(_Node n) {
    if (n is _Glyph) return String.fromCharCode(n.cp);
    if (n is _Text) return n.s;
    if (n is _Row) {
      final b = StringBuffer();
      for (final k in n.kids) {
        final s = _plain(k);
        if (s == null) return null;
        b.write(s);
      }
      return b.toString();
    }
    return null;
  }

  static _Node _commaRow(List<_Node> ns) {
    final kids = <_Node>[];
    for (var i = 0; i < ns.length; i++) {
      if (i > 0) kids.add(_Glyph(0x2C));
      kids.add(ns[i]);
    }
    return _Row(kids);
  }

  static List<String> _tokenize(String tex) {    final out = <String>[];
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

      case _Axes(:final xmin, :final xmax, :final ymin, :final ymax):
        return _layoutAxes(xmin, xmax, ymin, ymax, fs, color, size,
            hanziLoaded, japaneseLoaded, warnings);

      case _Circle(:final r):
        return _layoutCircle(r, fs, color, size);

      case _Triangle(:final a, :final b):
        return _layoutTriangle(a, b, fs, color, size);

      case _Square(:final s):
        return _layoutSquare(s, fs, color, size);

      case _VDiv(:final a, :final b):
        final plan = LongDivisionPlan.build(a, b, warn: warnings.add);
        if (plan == null) {
          return _layoutNode(_Row([_Text(a), _Glyph(0xF7), _Text(b)]), fs,
              color, size, hanziLoaded, japaneseLoaded, warnings);
        }
        return _layoutLongDivision(
            plan, fs, color, size, hanziLoaded, japaneseLoaded, warnings);

      case _VArith(:final op, :final a, :final b):
        final va = VerticalArith.build(op, a, b, warn: warnings.add);
        if (va == null) {
          final opCp = op == 'vmul' ? 0xD7 : (op == 'vsub' ? 0x2D : 0x2B);
          return _layoutNode(_Row([_Text(a), _Glyph(opCp), _Text(b)]), fs,
              color, size, hanziLoaded, japaneseLoaded, warnings);
        }
        return _layoutVArith(
            va, fs, color, size, hanziLoaded, japaneseLoaded, warnings);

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

  /// 坐标系：两条带箭头的轴 + 整数刻度 + 数字（范围 ≤12 才标数字）。
  static _Box _layoutAxes(
    int xmin,
    int xmax,
    int ymin,
    int ymax,
    double fs,
    ui.Color color,
    double size,
    bool hanziLoaded,
    bool japaneseLoaded,
    List<String> warnings,
  ) {
    final unit = 0.7 * fs;
    final labelCell = 0.40 * fs;
    final labelFit = (xmax - xmin) <= 12 && (ymax - ymin) <= 12;
    final leftPad = (labelFit ? 0.85 : 0.15) * fs;
    final rightPad = 0.35 * fs;
    final topPad = 0.28 * fs;
    final bottomPad = (labelFit ? 0.62 : 0.2) * fs;

    final width = leftPad + (xmax - xmin) * unit + rightPad;
    final ascent = topPad + ymax * unit;
    final descent = bottomPad + (-ymin) * unit;
    final x0 = leftPad + (-xmin) * unit;
    final xEnd = width - rightPad;
    final yTop = -ymax * unit - topPad * 0.5;
    final yBottom = -ymin * unit + bottomPad * 0.35;

    final out = <AiStrokeSpec>[
      _line(ui.Offset(x0, 0), ui.Offset(xEnd, 0), color, size * 0.85),
      ..._arrow(ui.Offset(xEnd, 0), const ui.Offset(1, 0), fs, color, size),
      _line(ui.Offset(x0, yBottom), ui.Offset(x0, yTop), color, size * 0.85),
      ..._arrow(
          ui.Offset(x0, yTop), const ui.Offset(0, -1), fs, color, size),
    ];

    for (var i = xmin; i <= xmax; i++) {
      if (i == 0) continue;
      final x = x0 + i * unit;
      out.add(_line(ui.Offset(x, -0.07 * fs), ui.Offset(x, 0.07 * fs), color,
          size * 0.75));
      if (labelFit) {
        final t = '$i';
        final w = _textWidth(t, labelCell);
        out.addAll(_textAt(
            t, ui.Offset(x - w / 2, 0.12 * fs), labelCell, color, size,
            hanziLoaded, japaneseLoaded, warnings));
      }
    }
    for (var j = ymin; j <= ymax; j++) {
      if (j == 0) continue;
      final y = -j * unit;
      out.add(_line(ui.Offset(x0 - 0.07 * fs, y), ui.Offset(x0 + 0.07 * fs, y),
          color, size * 0.75));
      if (labelFit) {
        final t = '$j';
        final w = _textWidth(t, labelCell);
        out.addAll(_textAt(
            t, ui.Offset(x0 - 0.10 * fs - w, y - labelCell / 2), labelCell,
            color, size, hanziLoaded, japaneseLoaded, warnings));
      }
    }
    if (labelFit) {
      final w = _textWidth('0', labelCell);
      out.addAll(_textAt('0', ui.Offset(x0 - 0.10 * fs - w, 0.12 * fs),
          labelCell, color, size, hanziLoaded, japaneseLoaded, warnings));
    } else {
      warnings.add('坐标轴范围过大，已省略刻度数字');
    }
    return _Box(width, ascent, descent, out);
  }

  static _Box _layoutCircle(
      double r, double fs, ui.Color color, double size) {
    final radius = r * fs;
    const n = 32;
    final pad = 0.12 * fs;
    final pts = <ui.Offset>[
      for (var i = 0; i <= n; i++)
        ui.Offset(
          pad +
              radius +
              radius * math.cos(-math.pi / 2 + 2 * math.pi * i / n),
          radius * math.sin(-math.pi / 2 + 2 * math.pi * i / n),
        ),
    ];
    return _Box(
      2 * radius + 2 * pad,
      radius,
      radius,
      [
        AiStrokeSpec(
          color: color,
          size: size,
          points: pts,
          pressures: List<double>.filled(pts.length, 1.0),
        ),
      ],
    );
  }

  static _Box _layoutTriangle(
      double a, double b, double fs, ui.Color color, double size) {
    final w = a * fs;
    final h = b * fs;
    final pad = 0.12 * fs;
    final p0 = ui.Offset(pad, 0);
    final p1 = ui.Offset(pad + w, 0);
    final p2 = ui.Offset(pad + w, -h);
    return _Box(w + 2 * pad, h, 0, [
      _line(p0, p1, color, size * 0.9),
      _line(p1, p2, color, size * 0.9),
      _line(p2, p0, color, size * 0.9),
      // 直角记号
      _line(ui.Offset(pad + w - 0.12 * fs, 0),
          ui.Offset(pad + w - 0.12 * fs, -0.12 * fs), color, size * 0.7),
      _line(ui.Offset(pad + w, -0.12 * fs),
          ui.Offset(pad + w - 0.12 * fs, -0.12 * fs), color, size * 0.7),
    ]);
  }

  static _Box _layoutSquare(
      double s, double fs, ui.Color color, double size) {
    final w = s * fs;
    final pad = 0.12 * fs;
    final p0 = ui.Offset(pad, 0);
    final p1 = ui.Offset(pad + w, 0);
    final p2 = ui.Offset(pad + w, -w);
    final p3 = ui.Offset(pad, -w);
    return _Box(w + 2 * pad, w, 0, [
      _line(p0, p1, color, size * 0.9),
      _line(p1, p2, color, size * 0.9),
      _line(p2, p3, color, size * 0.9),
      _line(p3, p0, color, size * 0.9),
    ]);
  }

  static List<AiStrokeSpec> _arrow(
      ui.Offset tip, ui.Offset dir, double fs, ui.Color color, double size) {
    final len = 0.16 * fs;
    const a = 0.42; // ~24°
    ui.Offset rot(double ang) => ui.Offset(
          dir.dx * math.cos(ang) - dir.dy * math.sin(ang),
          dir.dx * math.sin(ang) + dir.dy * math.cos(ang),
        );
    final v1 = rot(math.pi - a);
    final v2 = rot(math.pi + a);
    return [
      _line(tip, tip + v1 * len, color, size * 0.85),
      _line(tip, tip + v2 * len, color, size * 0.85),
    ];
  }

  static double _textWidth(String text, double cell) {
    var w = 0.0;
    for (final cp in text.runes) {
      w += TextStrokes.advanceEm(cp) * cell;
    }
    return w;
  }

  /// 在 cell 左上角 [origin] 画一行小字（坐标刻度用）。
  static List<AiStrokeSpec> _textAt(
    String text,
    ui.Offset origin,
    double cell,
    ui.Color color,
    double size,
    bool hanziLoaded,
    bool japaneseLoaded,
    List<String> warnings,
  ) {
    final out = <AiStrokeSpec>[];
    var x = origin.dx;
    for (final cp in text.runes) {
      final (specs, em, skipped) = TextStrokes.charSpecs(
        cp,
        cellOrigin: ui.Offset(x, origin.dy),
        cell: cell,
        color: color,
        size: size * 0.8,
        hanziLoaded: hanziLoaded,
        japaneseLoaded: japaneseLoaded,
      );
      if (skipped != null && skipped.trim().isNotEmpty) {
        warnings.add('坐标刻度「$skipped」没有字形');
      }
      out.addAll(specs);
      x += em * cell;
    }
    return out;
  }

  /// 一行字符 → 笔画（按列对齐、单字符在列内居中）。
  static List<AiStrokeSpec> _textRow(
    String text,
    int startCol,
    double baseline,
    double colW,
    double fs,
    ui.Color color,
    double size,
    bool hanziLoaded,
    bool japaneseLoaded,
    List<String> warnings,
  ) {
    final out = <AiStrokeSpec>[];
    for (var i = 0; i < text.length; i++) {
      final cp = text.codeUnitAt(i);
      final col = startCol + i;
      final charW = TextStrokes.advanceEm(cp) * fs;
      final origin = ui.Offset(
        col * colW + (colW - charW) / 2,
        baseline - 0.86 * fs,
      );
      final (specs, _, skipped) = TextStrokes.charSpecs(
        cp,
        cellOrigin: origin,
        cell: fs,
        color: color,
        size: size,
        hanziLoaded: hanziLoaded,
        japaneseLoaded: japaneseLoaded,
      );
      if (skipped != null && skipped.trim().isNotEmpty) {
        warnings.add('竖式里的「$skipped」没有字形');
      }
      out.addAll(specs);
    }
    return out;
  }

  /// 长除法：列网格 + 除数/被除数/分步余数 + 厂字括号。
  static _Box _layoutLongDivision(
    LongDivisionPlan p,
    double fs,
    ui.Color color,
    double size,
    bool hanziLoaded,
    bool japaneseLoaded,
    List<String> warnings,
  ) {
    final digitEm = TextStrokes.advanceEm(0x38);
    final colW = (digitEm > 0 ? digitEm : 0.6) * fs;
    final rowH = 1.12 * fs;
    final rows = p.rows.length;
    double baselineOf(int r) => -(rows - 1 - r) * rowH;

    final out = <AiStrokeSpec>[];
    for (var r = 0; r < rows; r++) {
      final row = p.rows[r];
      out.addAll(_textRow(row.text, row.startCol, baselineOf(r), colW, fs,
          color, size, hanziLoaded, japaneseLoaded, warnings));
    }
    out.addAll(_textRow(p.divisor, p.divisorStartCol,
        baselineOf(p.dividendRow), colW, fs, color, size, hanziLoaded,
        japaneseLoaded, warnings));

    for (final rule in p.rules) {
      final y = baselineOf(rule.afterRow) + 0.16 * fs;
      out.add(_line(ui.Offset(rule.startCol * colW, y),
          ui.Offset((rule.endCol + 1) * colW, y), color, size));
    }

    final topY = baselineOf(p.dividendRow) - 0.90 * fs;
    final x = p.bracketCol * colW + colW * 0.5;
    out.add(_line(ui.Offset(x, topY),
        ui.Offset(x, baselineOf(rows - 1) + 0.18 * fs), color, size));
    out.add(_line(
        ui.Offset(x, topY), ui.Offset(p.cols * colW, topY), color, size));

    return _Box(
      p.cols * colW,
      (rows - 1) * rowH + 0.86 * fs,
      0.18 * fs,
      out,
    );
  }

  /// 竖式：按列右对齐，行间画横线；整块以最后一行基线为原点。
  static _Box _layoutVArith(
    VerticalArith va,
    double fs,
    ui.Color color,
    double size,
    bool hanziLoaded,
    bool japaneseLoaded,
    List<String> warnings,
  ) {
    final cols =
        va.rows.fold<int>(1, (m, r) => math.max(m, r.runes.length));
    final digitEm = TextStrokes.advanceEm(0x38);
    final colW = (digitEm > 0 ? digitEm : 0.6) * fs;
    final rowH = 1.12 * fs;
    final rows = va.rows.length;
    final out = <AiStrokeSpec>[];
    for (var r = 0; r < rows; r++) {
      final text = va.rows[r];
      out.addAll(_textRow(text, cols - text.length, -(rows - 1 - r) * rowH,
          colW, fs, color, size, hanziLoaded, japaneseLoaded, warnings));
    }
    for (final after in va.ruleAfter) {
      if (after >= rows - 1) continue;
      final y = -(rows - 1 - after) * rowH + 0.16 * fs;
      out.add(_line(ui.Offset(0, y), ui.Offset(cols * colW, y), color, size));
    }
    return _Box(
      cols * colW,
      (rows - 1) * rowH + 0.86 * fs,
      0.16 * fs,
      out,
    );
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

/// 竖式算术：op ∈ {vadd, vsub, vmul}，a/b 为整数文本。
class _VArith extends _Node {
  final String op;
  final String a;
  final String b;
  _VArith(this.op, this.a, this.b);
}

/// 长除法：a/b 为整数文本。
class _VDiv extends _Node {
  final String a;
  final String b;
  _VDiv(this.a, this.b);
}

/// 平面直角坐标系（整数范围，必须包含 0）。
class _Axes extends _Node {
  final int xmin, xmax, ymin, ymax;
  _Axes(this.xmin, this.xmax, this.ymin, this.ymax);
}

/// 圆（半径 em）。
class _Circle extends _Node {
  final double r;
  _Circle(this.r);
}

/// 直角三角形（两条直角边，em）。
class _Triangle extends _Node {
  final double a, b;
  _Triangle(this.a, this.b);
}

/// 正方形（边长 em）。
class _Square extends _Node {
  final double s;
  _Square(this.s);
}

class _Box {
  final double width;
  final double ascent;
  final double descent;
  final List<AiStrokeSpec> strokes;
  const _Box(this.width, this.ascent, this.descent, this.strokes);
}
