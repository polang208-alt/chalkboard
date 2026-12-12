// chrome 抽象层入口：页面只 import 这里，不直接碰 Cupertino* / Native* 组件。
//
// web 不能引用 veneer（dart:ffi），所以 web 只拿到 cupertino 实现；
// 有 dart:io 的平台拿到 veneer 实现（iOS / Android 用 veneer，桌面端运行时退回 cupertino）。
export 'chrome_types.dart';
export 'chrome_cupertino.dart' if (dart.library.io) 'chrome_veneer.dart';
