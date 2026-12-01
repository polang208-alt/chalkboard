/// 非 web 平台的占位实现。
Future<String> traceSvg(List<int> rgba, int width, int height, String params) async {
  throw UnsupportedError('VTracer WASM 仅在 web 平台可用');
}

Future<bool> vtracerAvailable() async => false;
