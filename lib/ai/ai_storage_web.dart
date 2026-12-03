import 'dart:js_interop';

@JS('localStorage.getItem')
external JSString? _localStorageGetItem(JSString key);

@JS('localStorage.setItem')
external void _localStorageSetItem(JSString key, JSString value);

/// web：localStorage 天然同步持久化，无需预加载。
Future<void> ensureStorageReady() async {}

String? read(String key) => _localStorageGetItem(key.toJS)?.toDart;

void write(String key, String value) => _localStorageSetItem(key.toJS, value.toJS);
