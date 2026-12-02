import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

/// 全平台统一图片选择（web/iOS/Android）。
/// 返回 ≤1024px 的图片 bytes；取消返回 null。
Future<Uint8List?> pickImageBytes() async {
  final picker = ImagePicker();
  final xfile = await picker.pickImage(
    source: ImageSource.gallery,
    maxWidth: 1024,
    maxHeight: 1024,
    imageQuality: 92,
  );
  if (xfile == null) return null;
  return xfile.readAsBytes();
}
