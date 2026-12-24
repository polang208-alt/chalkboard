import 'trace_mode.dart';

/// 自动档第一层分流：这张图该不该直接走线稿档。
///
/// - 不像线稿（照片、画作、彩色图）→ 线稿；
/// - 只是被 `looksLikeLineArt` 的宽松阈值扫到的灰度照片（报纸堆、木块字这类：
///   既不是纸上墨线，也不是深底板书）→ 仍走线稿档：线稿档会本地 OCR，认出
///   文字就图文混排，认不出就只画线条。此前这类图被当成线稿图走临摹 / 誊写，
///   自动档永远出不了图文混排；
/// - 真正的纸上墨线（[looksInkLines]：纸底亮、墨迹细）或深底板书照（[darkBoard]）
///   → 不走线稿，交给 [guessTraceMode] 在誊写 / 临摹里选。
bool autoSketchFirst({
  required bool looksLikeLineArt,
  required bool looksInkLines,
  required bool darkBoard,
}) {
  if (!looksLikeLineArt && !looksInkLines && !darkBoard) return true;
  return !(looksInkLines || darkBoard);
}

/// 自动档的判定规则（纯函数；图片特征与 OCR 结果由调用方算好传进来）。
///
/// 只在 [autoSketchFirst] 为 false（纸上墨线 / 深底板书照）时调用：
/// - 本地 OCR 认出够誊写的文字 → [TraceMode.transcribe]；
/// - 否则（文字不够、OCR 不可用 / 失败 / web 端不发起）→ [TraceMode.lineArt]。
///
/// [looksLineArt]：`looksLikeLineArt` / `looksInkLines` 任一为真。
/// [ocrAvailable]：本地 OCR 跑出了结果（不可用 / 失败 / web 端不发起 → false）。
/// [transcribeAllowed]：`TranscribeGate.count(...).allows`（汉字 + 字母够 4 个）。
TraceMode guessTraceMode({
  required bool looksLineArt,
  required bool ocrAvailable,
  required bool transcribeAllowed,
}) {
  if (!looksLineArt) return TraceMode.sketch;
  return ocrAvailable && transcribeAllowed
      ? TraceMode.transcribe
      : TraceMode.lineArt;
}
