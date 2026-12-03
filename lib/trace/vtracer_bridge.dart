/// VTracer 桥（平台分发入口）。web 走 WASM，其它平台 stub。
library;

export 'vtracer_bridge_stub.dart'
    if (dart.library.js_interop) 'vtracer_bridge_web.dart';
