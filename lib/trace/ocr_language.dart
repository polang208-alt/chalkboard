import '../ai/ai_storage.dart' as store;

const _key = 'ocr.language';

/// 誊写 OCR 语言。
/// - general：PP-OCRv6 中英模型，覆盖中文、英文、日文（假名与共用汉字）
/// - korean：PP-OCRv5 韩文模型，覆盖韩文（也会识别其中拉丁字符）
enum OcrLanguage { general, korean }

OcrLanguage loadOcrLanguage() =>
    store.read(_key) == 'korean' ? OcrLanguage.korean : OcrLanguage.general;

void saveOcrLanguage(OcrLanguage lang) => store.write(_key, lang.name);

String labelOfOcrLanguage(OcrLanguage lang) =>
    lang == OcrLanguage.korean ? '韩文' : '中文 / 英文 / 日文';
