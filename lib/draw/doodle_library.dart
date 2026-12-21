import 'dart:convert' show utf8;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;

/// 一条 Quick Draw 样本：按原始人类笔顺排列的折线。
/// 坐标是 0..1024 网格（含 48px 边距），y 向下。
class DoodleSample {
  final List<List<ui.Offset>> strokes;
  const DoodleSample(this.strokes);
}

class DoodleStats {
  final int categories;
  final int samples;
  final int points;
  const DoodleStats(this.categories, this.samples, this.points);
}

/// DQD1 紧凑库读取（小端序）。
///
/// 只解析索引与「按需单样本」：整包 0.76MB / 176,982 点（每类严格评分 top12），
/// 全量常驻内存没有必要。纯 Dart，无原生依赖、无网络。
class DoodleLibrary {
  DoodleLibrary._(this._data);

  static const String assetPath = 'assets/doodles/library.bin';
  static const int _indexEntryBytes = 16; // <IHIIH>

  final ByteData _data;
  late final int _nCats = _data.getUint32(4, Endian.little);
  late final int _namesLen = _data.getUint32(8, Endian.little);
  late final int _namesBase = 12 + _nCats * _indexEntryBytes;
  late final int _dataBase = _namesBase + _namesLen;
  late final Map<String, _Entry> _index = _buildIndex();

  static DoodleLibrary? _cache;

  static Future<DoodleLibrary> load() async {
    final cached = _cache;
    if (cached != null) return cached;
    final bd = await rootBundle.load(assetPath);
    final lib = DoodleLibrary._(bd);
    _cache = lib;
    return lib;
  }

  @visibleForTesting
  static DoodleLibrary fromBytes(ByteData data) => DoodleLibrary._(data);

  @visibleForTesting
  static void reset() {
    _cache = null;
  }

  int get grid => 1024;
  int get categoryCount => _nCats;
  Iterable<String> get categories => _index.keys;

  Map<String, _Entry> _buildIndex() {
    if (_data.getUint8(0) != 0x44 || // D
        _data.getUint8(1) != 0x51 || // Q
        _data.getUint8(2) != 0x44 || // D
        _data.getUint8(3) != 0x31) {
      throw 'bad DQD1 magic';
    }
    final out = <String, _Entry>{};
    for (var i = 0; i < _nCats; i++) {
      final p = 12 + i * _indexEntryBytes;
      final nameOff = _data.getUint32(p, Endian.little);
      final sampleCount = _data.getUint16(p + 4, Endian.little);
      final dataOff = _data.getUint32(p + 6, Endian.little);
      final dataLen = _data.getUint32(p + 10, Endian.little);
      final start = _namesBase + nameOff;
      var end = start;
      while (end < _data.lengthInBytes && _data.getUint8(end) != 0) {
        end++;
      }
      final name = utf8.decode(
          _data.buffer.asUint8List(_data.offsetInBytes + start, end - start));
      out[name] = _Entry(sampleCount, _dataBase + dataOff, dataLen);
    }
    return out;
  }

  bool has(String name) => _index.containsKey(name);

  int sampleCount(String name) => _index[name]?.sampleCount ?? 0;

  /// 解码指定类别的第 [index] 个样本；越界返回 null。
  DoodleSample? sample(String name, int index) {
    final e = _index[name];
    if (e == null || index < 0 || index >= e.sampleCount) return null;
    var p = e.dataOff;
    final declared = _data.getUint16(p, Endian.little);
    if (declared != e.sampleCount) return null;
    p += 2;
    for (var s = 0; s < declared; s++) {
      final nStrokes = _data.getUint16(p, Endian.little);
      p += 2;
      final strokes = <List<ui.Offset>>[];
      for (var k = 0; k < nStrokes; k++) {
        final nPts = _data.getUint16(p, Endian.little);
        p += 2;
        final pts = <ui.Offset>[];
        for (var j = 0; j < nPts; j++) {
          final x = _data.getInt16(p, Endian.little);
          final y = _data.getInt16(p + 2, Endian.little);
          p += 4;
          pts.add(ui.Offset(x.toDouble(), y.toDouble()));
        }
        if (pts.length >= 2) strokes.add(pts);
      }
      if (s == index) return DoodleSample(strokes);
    }
    return null;
  }

  /// 全量回读校验：与 quickdraw_lab/pipeline/verify_binary.py 对账。
  DoodleStats verify() {
    var samples = 0;
    var points = 0;
    for (final name in categories) {
      final e = _index[name]!;
      var p = e.dataOff;
      final declared = _data.getUint16(p, Endian.little);
      p += 2;
      if (declared != e.sampleCount) throw 'bad sample count: $name';
      for (var s = 0; s < declared; s++) {
        final nStrokes = _data.getUint16(p, Endian.little);
        p += 2;
        for (var k = 0; k < nStrokes; k++) {
          final nPts = _data.getUint16(p, Endian.little);
          p += 2;
          points += nPts;
          p += nPts * 4;
        }
        samples++;
      }
      if (p - e.dataOff != e.dataLen) throw 'bad data length: $name';
    }
    return DoodleStats(_nCats, samples, points);
  }
}

class _Entry {
  final int sampleCount;
  final int dataOff;
  final int dataLen;
  const _Entry(this.sampleCount, this.dataOff, this.dataLen);
}
