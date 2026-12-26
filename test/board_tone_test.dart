import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;
import 'package:chalkboard_mvp/engine/textures.dart';
import 'package:chalkboard_mvp/ui/board_surface.dart';
import 'package:chalkboard_mvp/ui/board_tone.dart';
import 'package:chalkboard_mvp/ui/chalk_theme.dart';

double _luminance(ui.Color c) {
  double lin(int v) {
    final s = v / 255.0;
    return s <= 0.03928 ? s / 12.92 : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * lin((c.toARGB32() >> 16) & 0xFF) +
      0.7152 * lin((c.toARGB32() >> 8) & 0xFF) +
      0.0722 * lin(c.toARGB32() & 0xFF);
}

double _contrast(ui.Color a, ui.Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

Future<Uint8List> _bytes(ui.Image img) async {
  final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  final out = data!.buffer.asUint8List();
  img.dispose();
  return out;
}

Future<Uint8List> _renderSurface(BoardTone tone, {int w = 140, int h = 140}) async {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.drawRect(ui.Rect.fromLTWH(0, 0, 1, 1),
      ui.Paint()..color = const ui.Color(0x00000000));
  paintBoardSurface(c, ui.Size(w.toDouble(), h.toDouble()), tone);
  return _bytes(rec.endRecording().toImageSync(w, h));
}

void main() {
  tearDown(() {
    kv.write(kBoardToneKey, '');
    boardTone.value = BoardTone.inkGreen;
  });

  test('黑板色：传统四色顺序与命名；默认墨绿，可落盘读回，坏值回退', () {
    expect(BoardTone.values.map((t) => t.label).toList(),
        ['黑色', '墨绿色', '深绿色', '中灰色']);
    expect(BoardTone.values.map((t) => t.base.toARGB32()).toSet().length, 4,
        reason: '四块板的底色必须肉眼可区分');
    expect(BoardTone.inkGreen.base, ChalkColors.board);

    kv.write(kBoardToneKey, '');
    boardTone.value = BoardTone.inkGreen;
    loadBoardTone();
    expect(boardTone.value, BoardTone.inkGreen);

    saveBoardTone(BoardTone.deepGreen);
    expect(boardTone.value, BoardTone.deepGreen);
    expect(kv.read(kBoardToneKey), 'deep_green');

    boardTone.value = BoardTone.inkGreen; // 模拟重启
    loadBoardTone();
    expect(boardTone.value, BoardTone.deepGreen);

    kv.write(kBoardToneKey, 'not-a-tone');
    loadBoardTone();
    expect(boardTone.value, BoardTone.inkGreen);
  });

  test('四种黑板色对奶油白粉笔都有足够对比度（≥ 4.5:1）', () {
    for (final tone in BoardTone.values) {
      final ratio = _contrast(tone.base, ChalkColors.cream);
      expect(ratio, greaterThanOrEqualTo(4.5),
          reason: '${tone.label} 上的浅色粉笔要清晰');
      expect(tone.edge, isNot(tone.base));
      expect(tone.highlight, isNot(tone.base));
    }
  });

  test('黑板程序纹理：256×256 可平铺，非纯色且平均色接近底色', () async {
    final seen = <int>{};
    for (final tone in BoardTone.values) {
      final img = ChalkTextures.boardTexture(tone.base, seed: tone.textureSeed);
      expect(img.width, ChalkTextures.boardTileSize);
      expect(img.height, ChalkTextures.boardTileSize);
      final px = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      final bytes = px!.buffer.asUint8List();
      final unique = <int>{};
      var r = 0, g = 0, b = 0;
      final n = bytes.length ~/ 4;
      for (var i = 0; i < bytes.length; i += 4) {
        r += bytes[i];
        g += bytes[i + 1];
        b += bytes[i + 2];
        unique.add((bytes[i] << 16) | (bytes[i + 1] << 8) | bytes[i + 2]);
      }
      expect(unique.length, greaterThan(40), reason: '${tone.label} 纹理不应是纯色');
      seen.add(tone.base.toARGB32());
      final argb = tone.base.toARGB32();
      expect((r / n - ((argb >> 16) & 0xFF)).abs(), lessThan(10));
      expect((g / n - ((argb >> 8) & 0xFF)).abs(), lessThan(10));
      expect((b / n - (argb & 0xFF)).abs(), lessThan(10));
    }
    expect(seen.length, 4);
  });

  test('黑板表面绘制：四色成图明显不同，中心保持该板底色', () async {
    final images = <BoardTone, Uint8List>{};
    for (final tone in BoardTone.values) {
      final px = await _renderSurface(tone);
      images[tone] = px;
      // 中心像素（140×140 的 (70,64)，避开暗角最强区）
      final i = (64 * 140 + 70) * 4;
      final argb = tone.base.toARGB32();
      final r = bytesInt(px, i);
      final g = bytesInt(px, i + 1);
      final b = bytesInt(px, i + 2);
      expect((r - ((argb >> 16) & 0xFF)).abs(), lessThan(26),
          reason: '${tone.label} 底色偏差过大');
      expect((g - ((argb >> 8) & 0xFF)).abs(), lessThan(26));
      expect((b - (argb & 0xFF)).abs(), lessThan(26));
    }
    final list = BoardTone.values.map((t) => images[t]!).toList();
    for (var i = 0; i < list.length; i++) {
      for (var j = i + 1; j < list.length; j++) {
        expect(list[i], isNot(equals(list[j])),
            reason: '${BoardTone.values[i].label} 与 ${BoardTone.values[j].label} 成图不能相同');
      }
    }
  });
}

int bytesInt(Uint8List px, int i) => px[i];
