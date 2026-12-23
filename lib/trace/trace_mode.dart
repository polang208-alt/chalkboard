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

/// 设置里的「描摹方式」：多一个 [auto]——不提前定死档位，进面板时按图片内容判定
/// （规则见 `trace_guess.dart` 的 `guessTraceMode`）。
enum TraceModePref { auto, lineArt, transcribe, sketch }

/// 读描摹方式偏好。没存过（新装，或旧版从没动过这个设置）→ 自动。
TraceModePref loadTraceModePref() {
  final v = store.read(_key);
  return switch (v) {
    'lineArt' => TraceModePref.lineArt,
    'transcribe' => TraceModePref.transcribe,
    'sketch' => TraceModePref.sketch,
    _ => TraceModePref.auto,
  };
}

void saveTraceModePref(TraceModePref p) =>
    store.write(_key, p == TraceModePref.auto ? 'auto' : p.name);

/// 偏好 → 显式档位（自动为 null）。
TraceMode? traceModeOfPref(TraceModePref p) =>
    p == TraceModePref.auto ? null : TraceMode.values.byName(p.name);

/// 显式档位 → 偏好（自动 = null）。
TraceModePref prefOfTraceMode(TraceMode? m) =>
    m == null ? TraceModePref.auto : TraceModePref.values.byName(m.name);

/// 显式档位（自动 / 未设置时回落临摹）。不走面板的路径与旧调用用它。
TraceMode loadTraceMode() =>
    traceModeOfPref(loadTraceModePref()) ?? TraceMode.lineArt;

/// 存显式档位（兼容旧调用；要存「自动」用 [saveTraceModePref]）。
void saveTraceMode(TraceMode m) => saveTraceModePref(prefOfTraceMode(m));

/// 设置里选的是不是「自动」。
bool isAutoTraceMode() => loadTraceModePref() == TraceModePref.auto;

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
