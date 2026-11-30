import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../document/board_document.dart';
import '../engine/stroke.dart';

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
  final List<dynamic> strokes; // 文档快照（截断过的笔画序列化）
  final String prompt;
  const AiRequest({required this.bounds, required this.strokes, required this.prompt});
}

class AiReply {
  final List<AiStrokeSpec> strokes; // AI 要"写"上去的笔画（世界坐标）
  final String note;
  const AiReply({required this.strokes, required this.note});
}

abstract class AiTransport {
  Future<AiReply> complete(AiRequest request);
}

/// 离线 Mock：把用户内容圈注起来（虚线框 + 右下角打勾 + 底部强调线）。
/// 用于验证"请求 -> 回复 -> 以粉笔笔迹逐笔写出"的整条管线，不联网。
class MockChalkTransport implements AiTransport {
  final Duration thinkFor;
  MockChalkTransport({this.thinkFor = const Duration(milliseconds: 700)});

  @override
  Future<AiReply> complete(AiRequest request) async {
    await Future<void>.delayed(thinkFor);
    final b = request.bounds ??
        ui.Rect.fromCenter(center: const ui.Offset(160, 400), width: 300, height: 300);
    final cyan = const ui.Color(0xFF9FD8E8); // AI 专用粉笔色，与用户五色区分
    const size = 4.5;
    const m = 36.0;
    final rect = ui.Rect.fromLTRB(b.left - m, b.top - m, b.right + m, b.bottom + m);
    final specs = <AiStrokeSpec>[];

    // 虚线框（每段一个笔画，写起来有"手绘虚线"的节奏感）
    const dash = 26.0, gap = 16.0;
    void dashLine(ui.Offset a, ui.Offset b2) {
      final len = (b2 - a).distance;
      final dir = (b2 - a) / (len == 0 ? 1.0 : len);
      var t = 0.0;
      while (t < len) {
        final end = math.min(t + dash, len);
        specs.add(AiStrokeSpec(color: cyan, size: size, points: [a + dir * t, a + dir * end]));
        t = end + gap;
      }
    }

    dashLine(rect.topLeft, rect.topRight);
    dashLine(rect.topRight, rect.bottomRight);
    dashLine(rect.bottomRight, rect.bottomLeft);
    dashLine(rect.bottomLeft, rect.topLeft);

    // 右上角打勾（放框内上方区域：底部会被粉笔盒工具栏遮挡）
    final c = rect.topRight - const ui.Offset(104, -44);
    specs.add(AiStrokeSpec(
      color: cyan,
      size: 7,
      points: [c, c + const ui.Offset(14, 14), c + const ui.Offset(44, -26)],
    ));

    // 顶边下侧强调线（同样避开底部工具栏）
    specs.add(AiStrokeSpec(
      color: cyan,
      size: 6,
      points: [
        ui.Offset(rect.right - 216, rect.top + 26),
        ui.Offset(rect.right - 64, rect.top + 26),
      ],
    ));

    return AiReply(strokes: specs, note: 'mock：已圈注 ${request.strokes.length} 笔');
  }
}

/// HTTP 桩：模式3正式轮接多模态模型时补全（协议已定，端点可配，零结构改动）。
class HttpAiTransport implements AiTransport {
  final Uri endpoint;
  HttpAiTransport(this.endpoint);

  @override
  Future<AiReply> complete(AiRequest request) async {
    throw UnimplementedError(
        '模式3正式轮接入：POST $endpoint（快照+提示词 -> AiReply 笔画规格）');
  }
}

enum AiPhase { idle, thinking, writing }

/// AI 协作者：请求 -> 思考 -> 以"手写动画"逐笔写入文档。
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

  Future<void> assist(BoardDocument doc, {String prompt = '帮我看看这块板子'}) async {
    if (busy) return;
    phase = AiPhase.thinking;
    note = null;
    notifyListeners();
    try {
      final reply = await transport.complete(AiRequest(
        bounds: doc.contentBounds,
        strokes: doc.snapshot()['strokes'] as List<dynamic>,
        prompt: prompt,
      ));
      phase = AiPhase.writing;
      notifyListeners();
      for (final spec in reply.strokes) {
        await _awaitQuill(doc); // 用户正执笔时稍等（不抢笔）
        final style = StrokeStyle(color: spec.color, size: spec.size);
        doc.beginStroke(spec.points.first, 0.5, style, simulatedPressure: false);
        for (var i = 1; i < spec.points.length; i++) {
          if (i % pointsPerTick == 0) await Future<void>.delayed(tick);
          doc.extendStroke(spec.points[i], 0.5);
        }
        doc.endStroke();
        await Future<void>.delayed(tick * 2);
      }
      note = reply.note;
      final shown = reply.note;
      Future<void>.delayed(const Duration(seconds: 3)).then((_) {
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
