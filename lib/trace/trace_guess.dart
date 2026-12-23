import 'trace_mode.dart';

/// 自动档的判定规则（纯函数；图片特征与 OCR 结果由调用方算好传进来）。
///
/// - 不像线稿（照片、画作、彩色图）→ [TraceMode.sketch]（不跑 OCR）。
/// - 像线稿（纸上墨线、手写、深底板书照）→ 本地 OCR 认出够誊写的文字就
///   [TraceMode.transcribe]，否则 [TraceMode.lineArt]。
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
