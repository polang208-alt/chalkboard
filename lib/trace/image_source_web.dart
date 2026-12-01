import 'dart:async';
import 'dart:html' as html;
import 'dart:typed_data';

/// web：弹文件选择器，返回所选图片的原始 bytes（取消返回 null）。
Future<Uint8List?> pickImageBytes() {
  final input = html.FileUploadInputElement()..accept = 'image/*';
  input.style.display = 'none';
  html.document.body!.append(input);
  final completer = Completer<Uint8List?>();
  var done = false;
  void finish(Uint8List? bytes) {
    if (done) return;
    done = true;
    input.remove();
    completer.complete(bytes);
  }

  input.onChange.listen((e) {
    final files = input.files;
    if (files == null || files.isEmpty) {
      finish(null);
      return;
    }
    final reader = html.FileReader();
    reader.onLoadEnd.listen((e) {
      final result = reader.result;
      if (result is ByteBuffer) {
        finish(result.asUint8List());
      } else {
        finish(null);
      }
    });
    reader.onError.listen((e) => finish(null));
    reader.readAsArrayBuffer(files[0]);
  });
  input.click();
  return completer.future;
}
