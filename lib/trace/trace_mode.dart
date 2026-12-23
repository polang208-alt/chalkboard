import '../ai/ai_storage.dart' as store;
import 'sketch_edges.dart';

const _key = 'trace.mode';

/// 描摹模式：
/// - lineArt    临摹：整图骨架化描摹，保留用户字迹形态（受照片质量影响）
/// - transcribe 誊写：OCR 识别文字行 → 手写字体重写（工整可读，非用户字迹）；
///              未检出文字行时自动降级为临摹并提示。
/// - sketch     线稿：照片 / 画作 → 线条（边缘检测），或素描（XDoG + 网点明暗），
///              见 [SketchStyle]。不认字、不描色块，彩色照片与油画在原生端也能导入。
enum TraceMode { lineArt, transcribe, sketch }

TraceMode loadTraceMode() {
  final v = store.read(_key);
  return switch (v) {
    'transcribe' => TraceMode.transcribe,
    'sketch' => TraceMode.sketch,
    _ => TraceMode.lineArt,
  };
}

void saveTraceMode(TraceMode m) => store.write(_key, m.name);

String labelOf(TraceMode m) => switch (m) {
      TraceMode.transcribe => '誊写重写',
      TraceMode.sketch => '线稿素描',
      TraceMode.lineArt => '手写临摹',
    };

// ---- 线稿风格（线条 / 素描）----
const _styleKey = 'trace.sketch_style';

SketchStyle loadSketchStyle() =>
    store.read(_styleKey) == 'tone' ? SketchStyle.tone : SketchStyle.line;

void saveSketchStyle(SketchStyle s) => store.write(_styleKey, s.name);

// ---- 笔触粗细（临摹/誊写共用倍率）----
// 默认 1.0 = 「匹配原图检测到的笔画粗细」；用户可在设置页 0.5–1.6 微调。
const _strokeKey = 'trace.stroke_scale';

double loadStrokeScale() {
  final v = double.tryParse(store.read(_strokeKey) ?? '');
  return (v ?? 1.0).clamp(0.5, 1.6);
}

void saveStrokeScale(double s) =>
    store.write(_strokeKey, s.clamp(0.5, 1.6).toStringAsFixed(2));
