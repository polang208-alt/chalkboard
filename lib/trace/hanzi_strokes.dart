import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;

/// Make Me a Hanzi 笔画中线数据（Arphic 字形派生，Arphic Public License 1999）。
///
/// 二进制格式见 scripts/build_hanzi_medians.py。坐标沿用数据集 1024 网格：
/// y 向上、基线 y=0。查找返回每笔的原始网格点列（笔画顺序）。
class HanziStrokes {
  HanziStrokes._();

  static ByteData? _data;
  static int _n = 0;
  static int _indexEnd = 0;
  static Future<bool>? _pending;

  /// 首次调用加载 asset；失败返回 false（调用方回退到字体管线）。
  ///
  /// 数据已装入时直接返回已完成的 Future（不复用首次加载留下的那个 Future），
  /// 这样不同调用上下文（测试里是各自独立的异步区）都能立刻拿到结果。
  static Future<bool> ensureLoaded() {
    if (_data != null) return Future.value(true);
    return _pending ??= _load();
  }

  static Future<bool> _load() async {
    try {
      final bd = await rootBundle.load('assets/hanzi/medians.bin');
      _install(bd);
      return true;
    } catch (_) {
      _data = null;
      _pending = null; // 允许下次重试
      return false;
    }
  }

  /// 校验并装入二进制（头部 + 索引边界）；非法抛异常。
  static void _install(ByteData bd) {
    if (bd.lengthInBytes < 8 ||
        bd.getUint8(0) != 0x48 || // H
        bd.getUint8(1) != 0x5A || // Z
        bd.getUint8(2) != 0x4D || // M
        bd.getUint8(3) != 0x31) {
      throw 'bad magic';
    }
    final n = bd.getUint32(4, Endian.little);
    final indexEnd = 8 + n * 12;
    if (indexEnd > bd.lengthInBytes) throw 'bad index';
    _n = n;
    _indexEnd = indexEnd;
    _data = bd;
  }

  /// 测试注入：直接装入内存构造的二进制（跳过 asset 加载）。
  @visibleForTesting
  static void debugLoad(ByteData bd) => _install(bd);

  /// 查一个字（码点）的全部笔画中线；未收录返回 null。
  static List<List<ui.Offset>>? strokes(int cp) {
    final bd = _data;
    if (bd == null) return null;
    var lo = 0, hi = _n - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final p = 8 + mid * 12;
      final c = bd.getUint32(p, Endian.little);
      if (cp < c) {
        hi = mid - 1;
      } else if (cp > c) {
        lo = mid + 1;
      } else {
        final off = bd.getUint32(p + 4, Endian.little);
        final len = bd.getUint32(p + 8, Endian.little);
        return _decode(bd, _indexEnd + off, len);
      }
    }
    return null;
  }

  static List<List<ui.Offset>> _decode(ByteData bd, int start, int len) {
    var p = start;
    final end = start + len;
    final ns = bd.getUint8(p);
    p += 1;
    final out = <List<ui.Offset>>[];
    for (var i = 0; i < ns && p < end; i++) {
      final np = bd.getUint16(p, Endian.little);
      p += 2;
      final pts = <ui.Offset>[];
      for (var j = 0; j < np && p + 4 <= end; j++) {
        final x = bd.getInt16(p, Endian.little);
        final y = bd.getInt16(p + 2, Endian.little);
        p += 4;
        pts.add(ui.Offset(x.toDouble(), y.toDouble()));
      }
      if (pts.length >= 2) out.add(pts);
    }
    return out;
  }
}
