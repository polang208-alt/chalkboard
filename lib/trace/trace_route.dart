import 'trace_mode.dart';

/// 描摹分流结果：一次导入最终走哪条管线。
enum TraceRoute {
  /// 线稿管线（线条 = Canny 边缘；素描 = XDoG 线条 + 网点明暗）。
  ///
  /// 线稿档无视「原图像不像线稿」，一律走这里——此前"像线稿就退回骨架化"
  /// 让临摹 / 线条 / 素描三个档位预览一模一样（笔画数也相同），风格选择失效。
  sketch,

  /// 墨迹骨架化（本地 ONNX / Otsu → 骨架 → 笔画）：临摹、誊写的底子。
  inkSkeleton,

  /// 色块描边（VTracer WASM，仅 web）。
  colorBlocks,

  /// 彩色图 + 原生端：没有可用管线，返回空结果 + 人话提示。
  unsupportedColor,
}

/// 描摹分流：档位 + 「原图是否像线稿」+ 是否 web → 管线。
///
/// - 线稿档：永远是 [TraceRoute.sketch]（与图像特征无关）。
/// - 临摹 / 誊写：像线稿（手写、线稿照片、深底板书照）走骨架化；彩色照片
///   web 端走色块描边，原生端明确不支持（VTracer 只在 web 有）。
TraceRoute routeTrace(
  TraceMode mode, {
  required bool looksLineArt,
  required bool isWeb,
}) {
  if (mode == TraceMode.sketch) return TraceRoute.sketch;
  if (looksLineArt) return TraceRoute.inkSkeleton;
  return isWeb ? TraceRoute.colorBlocks : TraceRoute.unsupportedColor;
}
