import 'dart:js_interop';
import 'dart:typed_data';

/// 文件选择走 glue 层原生 DOM 实现（window.pickImageFile），不经 dart:html。
@JS('pickImageFile')
external JSPromise<JSUint8Array?> _pickImageFile();

Future<Uint8List?> pickImageBytes() async {
  final r = await _pickImageFile().toDart;
  return r?.toDart;
}
