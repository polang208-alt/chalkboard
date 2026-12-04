import 'package:flutter/foundation.dart' show visibleForTesting;

import '../ai/ai_storage.dart' as store;

/// 描摹/OCR 服务端点：**仅 web 端使用**（web 无原生 ONNX 插件，远程是
/// 离线承诺下唯一接受的例外）。默认值指向 demo 部署（instabox 沙箱），
/// 用户可在设置页覆盖（存本设备）。
/// 原生端（iOS/Android）临摹与誊写 OCR **全部随包本地推理**
///（lshdib_int8.onnx / ppocr_v6 det+rec），零网络调用、无远程兑底，
/// 本文件的端点对原生端完全不生效。
const String kSkeletonEndpointDefault =
    'https://11440-agqzalb5v5ai32yxwd3vojbwme.instabox.tech/skeleton';

const String kOcrEndpointDefault =
    'https://11439-agqzalb5v5ai32yxwd3vojbwme.instabox.tech/ocr';

/// 本地 ONNX 模型（INT8 量化，24MB；fp32→int8 全样本掩码 IoU ≥0.95）。
const String kLocalModelAsset = 'assets/models/lshdib_int8.onnx';

const _skelKey = 'trace.skeleton_url';
const _ocrKey = 'trace.ocr_url';

/// 骨架化服务端点（设置覆盖 > 默认）。
String skeletonEndpoint() => _endpoint(_skelKey, kSkeletonEndpointDefault);

/// OCR 服务端点（设置覆盖 > 默认）。
String ocrEndpoint() => _endpoint(_ocrKey, kOcrEndpointDefault);

void saveSkeletonEndpoint(String url) =>
    store.write(_skelKey, url.trim());

void saveOcrEndpoint(String url) => store.write(_ocrKey, url.trim());

String skeletonEndpointSaved() => store.read(_skelKey)?.trim() ?? '';

String ocrEndpointSaved() => store.read(_ocrKey)?.trim() ?? '';

String _endpoint(String key, String fallback) {
  final v = (store.read(key) ?? '').trim();
  return v.isEmpty ? fallback : v;
}

/// 测试注入：清掉覆盖值。
@visibleForTesting
void debugResetEndpoints() {
  store.write(_skelKey, '');
  store.write(_ocrKey, '');
}
