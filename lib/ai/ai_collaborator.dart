import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../document/board_document.dart';
import '../engine/stroke.dart';
import 'board_capture.dart';
import 'mark_gesture.dart';

/// 模式3协议：AI = "另一个执笔者"。
///
/// 解耦规则③：本文件不 import 任何引擎/渲染代码；
/// 引擎也不知道 AI 存在——AI 通过 BoardDocument 公共 API（与人类粉笔
/// 同一组 begin/extend/end）写入，实时动画、chunk 失效、烘焙全部自动发生。
/// 换模型 = 实现 AiTransport，文档与 UI 零改动。

class AiStrokeSpec {
  final ui.Color color;
  final double size;
  final List<ui.Offset> points;
  const AiStrokeSpec({required this.color, required this.size, required this.points});
}

class AiRequest {
  final ui.Rect? bounds; // 可见内容包围盒（世界坐标）
  final List<dynamic> strokes; // 文档快照（仅人类笔画，截断过）
  final String prompt;

  /// v0.3：用户画的指令标记（圈 / ? / → / ×）。null = 无标记的整体请求。
  final MarkGesture? mark;

  /// v0.4：黑板离屏截图（base64 PNG + 坐标映射）。null = 纯文本请求。
  final CapturedBoard? image;
  const AiRequest({
    required this.bounds,
    required this.strokes,
    required this.prompt,
    this.mark,
    this.image,
  });
}

class AiReply {
  final List<AiStrokeSpec> strokes; // AI 要"写"上去的笔画（世界坐标）
  final String note;
  const AiReply({required this.strokes, required this.note});
}

abstract class AiTransport {
  Future<AiReply> complete(AiRequest request);

  /// 协作者据此决定请求前是否离屏截图（真实多模态通道为 true）。
  bool get wantsImage => false;
}

/// 离线 Mock：按指令标记生成不同的"粉笔回应"（验证整条管线，不联网）。
/// - 圈   → 在圈住的区域外画虚线圈注框 + 对勾 + 强调线（不覆盖圈内内容）
/// - ?    → 在问号旁画一个大对勾（"这步成立"）
/// - →    → 沿箭头方向画三条续写波浪线（"接着写"）
/// - ×    → 在旁边画一个替代方案卡片
/// - 无标记 → 圈注全部内容（默认行为，与旧版一致）
class MockChalkTransport implements AiTransport {
  final Duration thinkFor;
  MockChalkTransport({this.thinkFor = const Duration(milliseconds: 700)});

  @override
  bool get wantsImage => false; // 离线演示不看图

  static const _cyan = ui.Color(0xFF9FD8E8); // AI 专用粉笔色，与用户五色区分

  @override
  Future<AiReply> complete(AiRequest request) async {
    await Future<void>.delayed(thinkFor);
    final mark = request.mark;
    if (mark != null) {
      switch (mark.kind) {
        case MarkKind.circle:
          return _annotate(
              mark.region.inflate(14), 'mock：圈住了这块内容，可以问我');
        case MarkKind.question:
          return _verify(mark.anchor);
        case MarkKind.arrow:
          return _extend(mark.anchor, mark.direction!);
        case MarkKind.cross:
          return _alternative(mark.anchor);
      }
    }
    final b = request.bounds ??
        ui.Rect.fromCenter(center: const ui.Offset(160, 400), width: 300, height: 300);
    return _annotate(b.inflate(36), 'mock：已圈注 ${request.strokes.length} 笔');
  }

  /// 虚线圈注框 + 右上角对勾 + 顶边强调线（每段一个笔画，写出"手绘虚线"节奏感）。
  AiReply _annotate(ui.Rect rect, String note) {
    const size = 4.5;
    final specs = <AiStrokeSpec>[];
    const dash = 26.0, gap = 16.0;
    void dashLine(ui.Offset a, ui.Offset b2) {
      final len = (b2 - a).distance;
      final dir = (b2 - a) / (len == 0 ? 1.0 : len);
      var t = 0.0;
      while (t < len) {
        final end = math.min(t + dash, len);
        specs.add(AiStrokeSpec(
            color: _cyan, size: size, points: [a + dir * t, a + dir * end]));
        t = end + gap;
      }
    }

    dashLine(rect.topLeft, rect.topRight);
    dashLine(rect.topRight, rect.bottomRight);
    dashLine(rect.bottomRight, rect.bottomLeft);
    dashLine(rect.bottomLeft, rect.topLeft);

    // 右上角打勾（框内上方——底部会被粉笔盒工具栏遮挡）
    final c = rect.topRight - const ui.Offset(104, -44);
    specs.add(AiStrokeSpec(
      color: _cyan,
      size: 7,
      points: [c, c + const ui.Offset(14, 14), c + const ui.Offset(44, -26)],
    ));

    // 顶边下侧强调线（同样避开底部工具栏）
    specs.add(AiStrokeSpec(
      color: _cyan,
      size: 6,
      points: [
        ui.Offset(rect.right - 216, rect.top + 26),
        ui.Offset(rect.right - 64, rect.top + 26),
      ],
    ));

    return AiReply(strokes: specs, note: note);
  }

  /// ? → 标记旁一个大对勾 + 底部短线（"这步成立"）。
  AiReply _verify(ui.Offset anchor) {
    final a = anchor + const ui.Offset(28, -8);
    return AiReply(
      strokes: [
        AiStrokeSpec(
          color: _cyan,
          size: 8,
          points: [a, a + const ui.Offset(16, 16), a + const ui.Offset(52, -36)],
        ),
        AiStrokeSpec(
          color: _cyan,
          size: 5,
          points: [a - const ui.Offset(8, 44), a + const ui.Offset(72, 44)],
        ),
      ],
      note: 'mock：这一步成立（校验）',
    );
  }

  /// → → 沿箭头方向三条平行波浪线（"续写"轨迹示意）。
  AiReply _extend(ui.Offset tip, ui.Offset dir) {
    final perp = ui.Offset(-dir.dy, dir.dx);
    final start = tip + dir * 46;
    final specs = <AiStrokeSpec>[];
    for (var k = -1; k <= 1; k++) {
      final base = start + perp * (k * 24.0);
      final pts = <ui.Offset>[];
      for (var t = 0.0; t <= 130; t += 16) {
        pts.add(base + dir * t + perp * (8.0 * math.sin(t * 0.22)));
      }
      specs.add(AiStrokeSpec(color: _cyan, size: 4.5, points: pts));
    }
    return AiReply(strokes: specs, note: 'mock：沿这个方向续写');
  }

  /// × → 旁边画一个"替代方案卡片"（圆角框 + 三行示意文字）。
  AiReply _alternative(ui.Offset anchor) {
    final o = anchor + const ui.Offset(34, -30);
    const w = 128.0, h = 84.0;
    final tl = o;
    final tr = o + const ui.Offset(w, 0);
    final br = o + const ui.Offset(w, h);
    final bl = o + const ui.Offset(0, h);
    final specs = <AiStrokeSpec>[
      AiStrokeSpec(color: _cyan, size: 4.5, points: [tl, tr]),
      AiStrokeSpec(color: _cyan, size: 4.5, points: [tr, br]),
      AiStrokeSpec(color: _cyan, size: 4.5, points: [br, bl]),
      AiStrokeSpec(color: _cyan, size: 4.5, points: [bl, tl]),
      AiStrokeSpec(
        color: _cyan,
        size: 5,
        points: [o + const ui.Offset(16, 28), o + const ui.Offset(w - 20, 28)],
      ),
      AiStrokeSpec(
        color: _cyan,
        size: 5,
        points: [o + const ui.Offset(16, 48), o + const ui.Offset(w * 0.7, 48)],
      ),
      AiStrokeSpec(
        color: _cyan,
        size: 5,
        points: [o + const ui.Offset(16, 66), o + const ui.Offset(w * 0.45, 66)],
      ),
    ];
    return AiReply(strokes: specs, note: 'mock：换个方案');
  }
}

enum AiPhase { idle, thinking, writing }

/// AI 协作者：请求 -> 思考 -> 以"手写动画"逐笔写入文档。
///
/// AI 笔画的 author = StrokeAuthor.ai（引擎/渲染零感知，纯数据标记）。
class AiCollaborator extends ChangeNotifier {
  final AiTransport transport;
  final Duration tick; // 书写动画节奏
  final int pointsPerTick; // 每拍写入点数

  AiPhase phase = AiPhase.idle;
  String? note;

  AiCollaborator({
    AiTransport? transport,
    this.tick = const Duration(milliseconds: 24),
    this.pointsPerTick = 4,
  }) : transport = transport ?? MockChalkTransport();

  bool get busy => phase != AiPhase.idle;

  Future<void> assist(
    BoardDocument doc, {
    String prompt = '帮我看看这块板子',
    MarkGesture? mark,
    AiTransport? transport,
  }) async {
    if (busy) return;
    final t = transport ?? this.transport;
    phase = AiPhase.thinking;
    note = null;
    notifyListeners();
    try {
      // 真实通道需要“眼睛”：离屏截取人类笔画（排除 AI 自己的输出，防自指回路）。
      CapturedBoard? image;
      if (t.wantsImage) {
        try {
          image = await BoardCapture.capture(doc, mark: mark);
        } catch (_) {
          image = null; // 截图失败 → 退化为纯文本请求
        }
      }
      final reply = await t.complete(AiRequest(
        bounds: doc.contentBounds,
        strokes: (doc.snapshot()['strokes'] as List<dynamic>)
            .where((s) => (s as Map)['author'] != 'ai')
            .toList(),
        prompt: prompt,
        mark: mark,
        image: image,
      ));
      phase = AiPhase.writing;
      notifyListeners();
      for (final spec in reply.strokes) {
        await _awaitQuill(doc); // 用户正执笔时稍等（不抢笔）
        final style = StrokeStyle(color: spec.color, size: spec.size);
        doc.beginStroke(spec.points.first, 0.5, style,
            simulatedPressure: false, author: StrokeAuthor.ai);
        for (var i = 1; i < spec.points.length; i++) {
          if (i % pointsPerTick == 0) await Future<void>.delayed(tick);
          doc.extendStroke(spec.points[i], 0.5);
        }
        doc.endStroke();
        await Future<void>.delayed(tick * 2);
      }
      note = reply.note;
      final shown = reply.note;
      Future<void>.delayed(const Duration(seconds: 6)).then((_) {
        if (note == shown) {
          note = null;
          notifyListeners();
        }
      });
    } catch (e) {
      note = 'AI 失败：$e';
    } finally {
      phase = AiPhase.idle;
      notifyListeners();
    }
  }

  Future<void> _awaitQuill(BoardDocument doc) async {
    while (doc.hasActive) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }
}
