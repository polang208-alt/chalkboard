import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../document/board_document.dart';
import '../engine/stroke.dart';
import 'ai_task.dart';
import 'board_capture.dart';
import 'board_transform.dart';

/// 模式3协议（v0.5 重构）：AI = "整板任务的另一个执笔者"。
///
/// 交互模型：用户主动触发（右下角 AI 图标 → 选任务）→ AI 看整块板子 →
/// 输出【变换指令】（移动分组 + 装饰语义）→ 本地执行引擎落地几何 →
/// 一键原子撤销（↩）。
///
/// 解耦规则③：本文件不 import 任何引擎/渲染代码；AI 通过 BoardDocument
/// 公共 API 写入，缓存失效/烘焙自动发生。换模型 = 实现 AiTransport。
///
/// v0.3 的手势标记模式已移除（手绘符号识别不可靠，真机实测失败率过高）。

/// AI 请求：整板快照 + 任务。
class AiRequest {
  final ui.Rect? bounds; // 内容包围盒（世界坐标）
  final List<dynamic> strokes; // 人类笔画序列化快照（排除 AI 装饰）
  final AiTask task; // organize / beautify
  final CapturedBoard? image; // 整板离屏截图（多模态通道用）
  const AiRequest({
    required this.bounds,
    required this.strokes,
    required this.task,
    this.image,
  });
}

/// AI 传输通道：请求 → 变换计划。
abstract class AiTransport {
  Future<TransformPlan> planFor(AiRequest request);

  /// 协作者据此决定请求前是否离屏截图（真实多模态通道为 true）。
  bool get wantsImage => false;
}

/// 离线演示 Mock：按内容包围盒生成几何上真实可执行的计划（不联网）。
/// 整理 = 上下两分区归拢到左侧 + 中线分隔；美化 = 中心重点框 + 底部下划线。
class MockChalkTransport implements AiTransport {
  final Duration thinkFor;
  MockChalkTransport({this.thinkFor = const Duration(milliseconds: 700)});

  @override
  bool get wantsImage => false;

  @override
  Future<TransformPlan> planFor(AiRequest request) async {
    await Future<void>.delayed(thinkFor);
    final b = request.bounds;
    if (b == null || b.width < 40 || b.height < 40) {
      return const TransformPlan(
        understanding: '（离线演示）板上还没有可处理的内容',
        actions: [],
        note: '先画点什么再叫 AI 吧',
      );
    }
    switch (request.task) {
      case AiTask.organize:
        return _organizeMock(b);
      case AiTask.beautify:
        return _beautifyMock(b);
    }
  }

  TransformPlan _organizeMock(ui.Rect b) {
    final midY = b.top + b.height * 0.5;
    final targetX = b.left + b.width * 0.28;
    return TransformPlan(
      understanding: '（离线演示）一块草稿板，内容大致分布在上下两半',
      actions: [
        TransformAction(
          kind: TransformKind.move,
          from: ui.Rect.fromLTWH(b.left, b.top, b.width, b.height * 0.5),
          to: ui.Offset(targetX, b.top + b.height * 0.25),
        ),
        TransformAction(
          kind: TransformKind.move,
          from: ui.Rect.fromLTRB(b.left, midY, b.right, b.bottom),
          to: ui.Offset(targetX, b.top + b.height * 0.78),
        ),
        TransformAction(kind: TransformKind.divide, at: midY),
      ],
      note: 'mock：已归拢为上下两区并加分隔线',
    );
  }

  TransformPlan _beautifyMock(ui.Rect b) {
    return TransformPlan(
      understanding: '（离线演示）板子中心有一块主要内容',
      actions: [
        TransformAction(
          kind: TransformKind.box,
          around: ui.Rect.fromCenter(
              center: b.center, width: b.width * 0.6, height: b.height * 0.55),
          label: '重点',
        ),
        TransformAction(
          kind: TransformKind.underline,
          around: ui.Rect.fromLTWH(b.left + b.width * 0.15,
              b.bottom - b.height * 0.16, b.width * 0.7, b.height * 0.1),
        ),
      ],
      note: 'mock：已框出重点并强调底部结论区',
    );
  }
}

enum AiPhase { idle, thinking, writing }

/// AI 协作者：执行任务（移动瞬时 + 装饰动画写入）并持有可撤销记录。
class AiCollaborator extends ChangeNotifier {
  final AiTransport transport;
  final Duration tick; // 装饰笔画书写动画节奏
  final int pointsPerTick;

  AiPhase phase = AiPhase.idle;
  String? note;

  /// 上一次 AI 编辑的撤销数据（右下角 ↩ 按钮用）。
  AiEditRecord? lastEdit;
  BoardDocument? _lastDoc;

  AiCollaborator({
    AiTransport? transport,
    this.tick = const Duration(milliseconds: 24),
    this.pointsPerTick = 4,
  }) : transport = transport ?? MockChalkTransport();

  bool get busy => phase != AiPhase.idle;
  bool get canUndoAi => lastEdit != null && phase == AiPhase.idle;

  /// 执行整板任务。
  Future<void> runTask(
    BoardDocument doc,
    AiTask task, {
    AiTransport? transport,
  }) async {
    if (busy) return;
    final t = transport ?? this.transport;
    phase = AiPhase.thinking;
    note = null;
    notifyListeners();
    try {
      // 真实通道需要"眼睛"：整板离屏截图（排除 AI 装饰，防自指）。
      CapturedBoard? image;
      if (t.wantsImage) {
        try {
          image = await BoardCapture.capture(doc);
        } catch (_) {
          image = null; // 截图失败 → 退化为纯文本请求
        }
      }
      final plan = await t.planFor(AiRequest(
        bounds: doc.contentBounds,
        strokes: (doc.snapshot()['strokes'] as List<dynamic>)
            .where((s) => (s as Map)['author'] != 'ai')
            .toList(),
        task: task,
        image: image,
      ));

      phase = AiPhase.writing;
      notifyListeners();

      // 1. 移动（瞬时，触发缓存失效）——分隔线按移动前的布局画
      final boardBefore = doc.contentBounds;
      final record = BoardTransform.applyMoves(doc, plan);

      // 2. 装饰（逐笔动画写入，登记进撤销记录）
      final decorations =
          BoardTransform.decorationsFor(doc, plan, boardBounds: boardBefore);
      for (final spec in decorations) {
        await _awaitQuill(doc); // 用户正执笔时稍等（不抢笔）
        final style = StrokeStyle(color: spec.color, size: spec.size);
        doc.beginStroke(spec.points.first, 0.5, style,
            simulatedPressure: false, author: StrokeAuthor.ai);
        for (var i = 1; i < spec.points.length; i++) {
          if (i % pointsPerTick == 0) await Future<void>.delayed(tick);
          doc.extendStroke(spec.points[i], 0.5);
        }
        final committed = doc.endStroke();
        if (committed != null) record.addedDecorations.add(committed);
        await Future<void>.delayed(tick * 2);
      }

      // 只有实际改了板子才登记撤销
      if (record.oldPoints.isNotEmpty || record.addedDecorations.isNotEmpty) {
        lastEdit = record;
        _lastDoc = doc;
      }

      note = plan.actions.isEmpty
          ? 'AI：${plan.note}'
          : '${plan.understanding}\n${plan.note}';
      final shown = note;
      Future<void>.delayed(const Duration(seconds: 7)).then((_) {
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

  /// 登记一次由外部流程完成的 AI 编辑（意图落笔），复用同一撤销入口与状态条。
  ///
  /// 意图流程自带书写动画与取消，不走 [runTask]；但撤销必须只有一条路径，
  /// 否则用户会看到两个「撤销 AI」互相打架。
  void adoptEdit(BoardDocument doc, AiEditRecord record, {String? note}) {
    lastEdit = record;
    _lastDoc = doc;
    this.note = note ?? 'AI 已落笔';
    notifyListeners();
    final shown = this.note;
    Future<void>.delayed(const Duration(seconds: 9)).then((_) {
      if (this.note == shown) {
        this.note = null;
        notifyListeners();
      }
    });
  }

  /// 清掉状态条上的旧说明（新流程开始时用，避免上一轮的话残留）。
  void clearNote() {
    if (note == null) return;
    note = null;
    notifyListeners();
  }

  /// 撤销上一次 AI 编辑（原子：恢复移动 + 删除装饰）。
  Future<void> undoAi() async {
    if (busy) return;
    final rec = lastEdit;
    final doc = _lastDoc;
    if (rec == null || doc == null) return;
    lastEdit = null;
    _lastDoc = null;
    BoardTransform.undo(doc, rec);
    note = '已撤销 AI 修改';
    notifyListeners();
    Future<void>.delayed(const Duration(seconds: 3)).then((_) {
      if (note == '已撤销 AI 修改') {
        note = null;
        notifyListeners();
      }
    });
  }

  Future<void> _awaitQuill(BoardDocument doc) async {
    var waited = 0;
    while (doc.hasActive && waited < 200) {
      // 用户正执笔 → 让笔，最多等 ~8 秒（不抢笔也不无限挂起）
      await Future<void>.delayed(const Duration(milliseconds: 40));
      waited++;
    }
  }
}
