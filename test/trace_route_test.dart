import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/trace/trace_mode.dart';
import 'package:chalkboard_mvp/trace/trace_route.dart';

void main() {
  group('描摹分流 routeTrace', () {
    test('线稿档：原图本来就是线稿也走线稿管线（不再退回骨架化）', () {
      // 回归：此前"像线稿就骨架化"让临摹 / 线条 / 素描三个档位预览一模一样。
      expect(routeTrace(TraceMode.sketch, looksLineArt: true, isWeb: false),
          TraceRoute.sketch);
      expect(routeTrace(TraceMode.sketch, looksLineArt: true, isWeb: true),
          TraceRoute.sketch);
    });

    test('线稿档：照片 / 画作走线稿管线', () {
      expect(routeTrace(TraceMode.sketch, looksLineArt: false, isWeb: false),
          TraceRoute.sketch);
      expect(routeTrace(TraceMode.sketch, looksLineArt: false, isWeb: true),
          TraceRoute.sketch);
    });

    test('临摹 / 誊写 + 线稿图（手写、线稿照片）→ 墨迹骨架化', () {
      for (final m in [TraceMode.lineArt, TraceMode.transcribe]) {
        expect(routeTrace(m, looksLineArt: true, isWeb: false),
            TraceRoute.inkSkeleton);
        expect(routeTrace(m, looksLineArt: true, isWeb: true),
            TraceRoute.inkSkeleton);
      }
    });

    test('临摹 / 誊写 + 彩色照片：web 色块描边，原生端明确不支持', () {
      for (final m in [TraceMode.lineArt, TraceMode.transcribe]) {
        expect(routeTrace(m, looksLineArt: false, isWeb: true),
            TraceRoute.colorBlocks);
        expect(routeTrace(m, looksLineArt: false, isWeb: false),
            TraceRoute.unsupportedColor);
      }
    });
  });
}
