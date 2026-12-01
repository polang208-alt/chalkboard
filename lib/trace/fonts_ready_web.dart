import 'dart:js_interop';

/// 等待浏览器字体就绪（asset 字体 6MB 需下载；超时放行走 fallback）。
@JS('document.fonts.ready')
external JSPromise<JSAny?> _fontsReady();

@JS('document.fonts.load')
external JSPromise _fontsLoad(JSString fontSpec);

Future<void> ensureFontsReady() async {
  try {
    await _fontsLoad('64px LongCang'.toJS).toDart;
    await _fontsLoad('64px MaShanZheng'.toJS).toDart;
    await _fontsReady().toDart;
  } catch (_) {}
}
