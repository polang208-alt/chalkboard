import 'dart:ui' as ui;

import '../draw/doodle_library.dart' show DoodleLibrary;
import '../draw/doodle_player.dart' show DoodlePlayer;
import '../draw/doodle_router.dart' show DoodleRouter, DoodleSeed;
import '../trace/hanzi_strokes.dart';
import '../trace/svg_sketch.dart';
import '../trace/japanese_strokes.dart';
import '../trace/text_strokes.dart' show TextStrokes;
import 'ai_task.dart' show TransformAction, TransformKind, TransformPlan;
import 'intent_plan.dart';
import 'stroke_library.dart' show AiStrokeSpec;

/// 意图计划的执行结果：内容笔画 + 板面变换 + 告警 + 卡片清单。
class IntentExecution {
  /// 写字/画物体产生的内容笔画（世界坐标，已含压感）。
  final List<AiStrokeSpec> strokes;

  /// 移动与装饰（复用既有 BoardTransform 执行与撤销）。
  final TransformPlan transform;

  /// 视图/板组动作（switch_board / add_board / focus_region / fit_board），
  /// 按声明顺序执行；同一轮里先执行它们，再落笔。
  final List<IntentAction> navigation;

  final List<String> warnings;

  /// 卡片上逐条展示的清单（人话，不含坐标）。
  final List<String> summary;

  /// 因未收录字形而跳过的字符。
  final Set<String> skippedChars;

  const IntentExecution({
    required this.strokes,
    required this.transform,
    required this.warnings,
    required this.summary,
    this.skippedChars = const {},
    this.navigation = const [],
  });

  bool get isEmpty =>
      strokes.isEmpty && transform.isEmpty && navigation.isEmpty;
}

/// 一次意图规划的结果（AI 或本地兜底），供状态条展示与落笔。
class IntentOutcome {
  final IntentGoal goal;
  final String understanding;
  final String note;
  final List<String> summary;
  final List<String> warnings;
  final IntentExecution execution;

  /// 模型读到的东西（读板类目标才有）——必须展示，用户靠它判断有没有读错。
  final String? readback;

  /// goal == unclear 时的反问。
  final String? question;

  /// true = AI 不可用，已改用本地规则规划（界面必须明示，不能假装是 AI）。
  final bool fromLocal;

  /// 用户这一轮说的话（长按「智能完善」时为空串）。
  final String userText;

  const IntentOutcome({
    required this.goal,
    required this.understanding,
    required this.note,
    required this.summary,
    required this.warnings,
    required this.execution,
    this.readback,
    this.question,
    this.fromLocal = false,
    this.userText = '',
  });

  bool get isEmpty => execution.isEmpty;

  /// 状态条上的一段说明：谁画的 + 目标 + 读到的内容 + 逐条清单 + 告警。
  String get statusText {
    final head =
        fromLocal ? 'AI 不可用 · 已改用本地规则' : 'AI · ${goal.label}：$understanding';
    final lines = <String>[
      head,
      if (readback != null && readback!.trim().isNotEmpty) '读到：$readback',
      for (final s in summary) '· $s',
      for (final w in warnings) '! $w',
    ];
    return lines.join('\n');
  }
}

/// 意图执行器：把模型给的语义动作分派到本地的四只「手」。
///
/// - 写字 → [TextStrokes.write]（真实笔顺字形，中英日韩）
/// - 画物体 → [DoodlePlayer]（仅本地 Quick Draw 兜底；AI 主路径是 draw_svg）
/// - 加框/下划线/箭头/分隔线 → 既有 [TransformPlan] + BoardTransform
/// - 移动已有内容 → 同上（本地几何，模型只给区域）
///
/// 模型不产出任何点坐标；未收录的类别/字形一律进 warnings，绝不静默丢弃。
class IntentExecutor {
  IntentExecutor._();

  /// AI 落笔的专属粉笔色（与既有 AI 装饰同色，便于用户分辨谁写的）。
  static const ui.Color aiColor = ui.Color(0xFF9FD8E8);

  static Future<IntentExecution> resolve({
    required IntentPlan plan,
    // 普通 AI 路径不加载涂鸦库；只有本地 Quick Draw 兜底才需要。
    DoodleRouter? router,
    DoodleLibrary? library,
    required int seed,
    ui.Color color = aiColor,
    Map<String, Set<int>>? recentSamples,
    // Quick Draw 只保留给本地兜底（AI 主路径画图走 draw_svg）。
    bool allowQuickDraw = false,
  }) async {
    final warnings = <String>[...plan.warnings];
    final summary = <String>[];
    final strokes = <AiStrokeSpec>[];
    final skipped = <String>{};
    final transformActions = <TransformAction>[];
    final navigation = <IntentAction>[];

    final needHanzi = plan.actions.any((a) => a.kind == IntentKind.write);
    final hanziLoaded = needHanzi && await HanziStrokes.ensureLoaded();
    final needJapanese = plan.actions.any((a) =>
        a.kind == IntentKind.write &&
        (a.text ?? '').runes.any(JapaneseStrokes.isKana));
    final japaneseLoaded =
        needJapanese && await JapaneseStrokes.ensureKanjiLoaded();

    for (final a in plan.actions) {
      switch (a.kind) {
        case IntentKind.write:
          final rect = a.rect!;
          final text = a.text!;
          final size = (rect.height * 0.028).clamp(1.2, 4.5);
          final r = TextStrokes.write(
            text: text,
            rect: rect,
            color: a.color ?? color,
            strokeSize: size,
            hanziLoaded: hanziLoaded,
            japaneseLoaded: japaneseLoaded,
          );
          if (r.strokes.isEmpty) {
            warnings.add(r.skipped.isEmpty
                ? '「${_clip(text)}」没有可用的字形，已跳过'
                : '「${_clip(text)}」里的 ${r.skipped.take(6).join()} 没有字形，已跳过');
            continue;
          }
          strokes.addAll(r.strokes);
          skipped.addAll(r.skipped);
          for (final w in r.warnings) {
            if (!warnings.contains(w)) warnings.add(w);
          }
          summary.add(a.summary);

        case IntentKind.drawSvg:
          final rect = a.rect!;
          final res = SvgSketch.toSpecs(
            a.svg ?? '',
            target: rect,
            color: a.color ?? color,
            strokeSize: SvgSketch.strokeSizeFor(rect.shortestSide),
          );
          if (res.isEmpty) {
            warnings.add('「${_clip(a.label ?? '图形')}」的 SVG 路径无法绘制，已跳过');
          } else {
            strokes.addAll(res.strokes);
            summary.add(a.summary);
          }
          for (final w in res.warnings) {
            if (!warnings.contains(w)) warnings.add(w);
          }

        case IntentKind.draw:
          if (!allowQuickDraw) {
            warnings.add(
                'AI 不再用 Quick Draw 画图（${_clip(a.category ?? '')}），已跳过；请改用 draw_svg');
            continue;
          }
          if (router == null || library == null) {
            warnings.add('本地涂鸦库未加载，已跳过「${_clip(a.category ?? '')}」');
            continue;
          }
          final word = a.category!;
          final match = router.resolve(word);
          if (match == null || !library.has(match.name)) {
            warnings.add('没有「$word」的画法，已跳过');
            continue;
          }
          final count = library.sampleCount(match.name);
          final ds = DoodleSeed(DoodleSeed.hash(match.name, roll: seed));
          // 与「画一张」共用最近画过的样本表：连续让 AI 画同一句也会换图。
          final recent = recentSamples?.putIfAbsent(match.name, () => <int>{});
          final index = ds.pickSample(count, avoid: recent ?? const <int>{});
          if (recent != null) {
            recent.add(index);
            if (recent.length > 24) recent.remove(recent.first);
          }
          final sample = library.sample(match.name, index);
          if (sample == null || sample.strokes.isEmpty) {
            warnings.add('「${match.zh}」的样本是空的，已跳过');
            continue;
          }
          final rect = a.rect!;
          final side = rect.shortestSide;
          final built = DoodlePlayer.build(
            sample: sample,
            target: rect,
            seed: ds,
            strokeSize: (side * 0.007).clamp(1.6, 4.5),
            label: 'AI 画 · ${match.zh}',
            color: a.color ?? color,
          );
          strokes.addAll(built.strokes);
          summary.add('画：${match.zh}');

        case IntentKind.move:
          transformActions.add(TransformAction(
              kind: TransformKind.move,
              from: a.rect,
              to: a.to,
              label: a.label,
              color: a.color));
          summary.add(a.summary);

        case IntentKind.box:
          transformActions.add(TransformAction(
              kind: TransformKind.box,
              around: a.rect,
              label: a.label,
              color: a.color));
          summary.add(a.summary);

        case IntentKind.underline:
          transformActions.add(TransformAction(
              kind: TransformKind.underline, around: a.rect, color: a.color));
          summary.add(a.summary);

        case IntentKind.arrow:
          transformActions.add(TransformAction(
              kind: TransformKind.arrow,
              arrowFrom: a.arrowFrom,
              arrowTo: a.arrowTo,
              color: a.color));
          summary.add(a.summary);

        case IntentKind.divide:
          transformActions.add(TransformAction(
              kind: TransformKind.divide, at: a.at, color: a.color));
          summary.add(a.summary);

        case IntentKind.switchBoard ||
              IntentKind.addBoard ||
              IntentKind.focusRegion ||
              IntentKind.fitBoard:
          navigation.add(a);
          summary.add(a.summary);
      }
    }

    if (skipped.isNotEmpty) {
      warnings.add('这些字符没有字形：${skipped.take(8).join()}');
    }

    return IntentExecution(
      strokes: strokes,
      transform: TransformPlan(
        understanding: plan.understanding,
        actions: transformActions,
        note: plan.note,
      ),
      warnings: warnings.take(6).toList(),
      summary: summary,
      skippedChars: skipped,
      navigation: navigation,
    );
  }

  static String _clip(String s) {
    final t = s.replaceAll('\n', ' ').trim();
    return t.length > 12 ? '${t.substring(0, 12)}…' : t;
  }
}
