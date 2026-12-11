import '../ai/ai_storage.dart' as kv;
import '../engine/stroke.dart';

/// 「AI 落笔 / 照片描摹 / 涂鸦导入」用的笔刷（设置页配置）。
///
/// 只影响新写的机器笔画：笔刷写在笔画上（随笔画持久化），所以改设置不会
/// 改变已经画好的内容。手写粉笔的笔刷在粉笔盒里逐支设置（`ChalkPreset.brush`）。
const String kMachineBrushKey = 'brush.machine.v1';

/// 读设置；没配过 / 未知值 → 经典粉笔。
BrushKind loadMachineBrush() => BrushKind.fromId(kv.read(kMachineBrushKey));

void saveMachineBrush(BrushKind brush) => kv.write(kMachineBrushKey, brush.id);
