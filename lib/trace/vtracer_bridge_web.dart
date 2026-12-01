import 'dart:js_interop';
import 'dart:typed_data';

/// 调用 web/vtracer_glue.js 暴露的全局 vtracerVectorize（wasm-pack web 产物）。
@JS('vtracerVectorize')
external JSPromise<JSString?> _vtracerVectorize(
  JSUint8Array rgba,
  JSNumber width,
  JSNumber height,
  JSString params,
);

Future<String> traceSvg(List<int> rgba, int width, int height, String params) async {
  final bytes = Uint8List.fromList(rgba);
  final result = await _vtracerVectorize(
    bytes.toJS,
    width.toJS,
    height.toJS,
    params.toJS,
  ).toDart;
  return result?.toDart ?? '';
}

@JS('vtracerReady')
external JSPromise<JSBoolean?> _vtracerReady();

Future<bool> vtracerAvailable() async {
  final r = await _vtracerReady().toDart;
  return r?.toDart ?? false;
}
