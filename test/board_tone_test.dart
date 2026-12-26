import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;
import 'package:chalkboard_mvp/engine/textures.dart';
import 'package:chalkboard_mvp/infinite/infinite_engine.dart';
import 'package:chalkboard_mvp/infinite/infinite_view.dart';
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
  test('工具坞/粉笔盒面板色：四色各不相同，深色表面承载奶油白前景', () {
    final panels = <int>{};
    final raised = <int>{};
    for (final tone in BoardTone.values) {
      final panel = tone.panel;
      panels.add(panel.toARGB32());
      raised.add(tone.panelRaised.toARGB32());
      expect(panel, isNot(tone.base));
      expect(tone.panelRaised, isNot(panel));
      expect(tone.panelEdge, isNot(panel));
      expect(_contrast(panel, ChalkColors.cream), greaterThanOrEqualTo(4.5),
          reason: '${tone.label} 的面板色上浅色文字/图标要清晰');
      expect(_contrast(tone.panelRaised, ChalkColors.cream),
          greaterThanOrEqualTo(4.5),
          reason: '${tone.label} 的选中卡片上浅色文字要清晰');
    }
    expect(panels.length, 4, reason: '换黑板色时工具坞/粉笔盒表面必须跟着变');
    expect(raised.length, 4);
  });

  test('黑板纹理 shader：同色同种子复用同一实例，不同种子各自缓存', () {
    final a = ChalkTextures.boardShader(
        BoardTone.inkGreen.base, seed: BoardTone.inkGreen.textureSeed);
    final b = ChalkTextures.boardShader(
        BoardTone.inkGreen.base, seed: BoardTone.inkGreen.textureSeed);
    expect(identical(a, b), isTrue);
    final c = ChalkTextures.boardShader(
        BoardTone.inkGreen.base, seed: BoardTone.deepGreen.textureSeed);
    expect(identical(a, c), isFalse);
  });

  test('无限画布缩小时淡出纹理：低倍率只剩底色与暗角，平移不会出现块状', () async {
    final tone = BoardTone.inkGreen;
    final plain = await _renderPlainBoard(tone);
    final low = await _renderInfinite(tone, 0.3);
    final lowPan = await _renderInfinite(tone, 0.3,
        pan: const ui.Offset(77, 33));
    expect(low, equals(plain), reason: '缩小后应完全去掉纹理，只保留底色 + 暗角');
    expect(lowPan, equals(plain), reason: '低倍率下平移不应露出任何纹理块');

    final high = await _renderInfinite(tone, 1.0);
    expect(high, isNot(equals(plain)), reason: '正常倍率仍应绘制黑板纹理');

    // 中间倍率是平滑淡出的：既不是纯色，也不是全强度纹理。
    final mid = await _renderInfinite(tone, 0.7);
    expect(mid, isNot(equals(plain)));
    expect(mid, isNot(equals(high)));
  });
}


Future<Uint8List> _renderInfinite(
  BoardTone tone,
  double scale, {
  ui.Offset pan = ui.Offset.zero,
  int w = 160,
  int h = 160,
}) async {
  boardTone.value = tone;
  final engine = InfiniteEngine();
  engine.camera.restore(pan, scale);
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  InfiniteBackgroundPainter(engine)
      .paint(c, ui.Size(w.toDouble(), h.toDouble()));
  final bytes = await _bytes(rec.endRecording().toImageSync(w, h));
  engine.dispose();
  return bytes;
}

Future<Uint8List> _renderPlainBoard(BoardTone tone,
    {int w = 160, int h = 160}) async {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  final size = ui.Size(w.toDouble(), h.toDouble());
  c.drawRect(ui.Offset.zero & size, ui.Paint()..color = tone.base);
  paintBoardVignette(c, size, tone);
  return _bytes(rec.endRecording().toImageSync(w, h));
}

int bytesInt(Uint8List px, int i) => px[i];
