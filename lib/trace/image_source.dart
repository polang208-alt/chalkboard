import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

/// 全平台统一图片选择（web/iOS/Android）。
/// 返回 ≤2048px 的图片 bytes；取消返回 null。
///
/// 上限必须是 2048 而不是 1024：服务端分析前会把小图上采样到 ≥1400
///（CUBIC 插值），源图只有 1024 时细笔画/格线在插值图上提取，质量低于
/// 全分辨率验证基线；OCR 预处理也依赖真实像素放大到 2000。
/// 服务端自身会按模型/分析上限缩放，这里只需防住全景图/48MP 照片。
Future<Uint8List?> pickImageBytes() async {
  final picker = ImagePicker();
  final xfile = await picker.pickImage(
    source: ImageSource.gallery,
    maxWidth: 2048,
    maxHeight: 2048,
    imageQuality: 100, // 只在有缩放时触发重编码；q=100 对二值化无感损失
  );
  if (xfile == null) return null;
  return xfile.readAsBytes();
}
