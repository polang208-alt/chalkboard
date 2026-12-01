import 'dart:js_interop';

@JS('localStorage.getItem')
external JSString? _localStorageGetItem(JSString key);

@JS('localStorage.setItem')
external void _localStorageSetItem(JSString key, JSString value);

String? read(String key) => _localStorageGetItem(key.toJS)?.toDart;

void write(String key, String value) => _localStorageSetItem(key.toJS, value.toJS);
