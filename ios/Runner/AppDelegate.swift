import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // 原生 chrome 的强调色跟 Flutter 侧的粉笔黄一致（main.dart 的 primaryColor）：
    // 导航栏按钮、返回箭头等默认用系统蓝，这里统一成应用自己的强调色。
    UIView.appearance().tintColor =
        UIColor(red: 235.0 / 255.0, green: 214.0 / 255.0, blue: 90.0 / 255.0, alpha: 1.0)
    // 本地墨迹分割走 flutter_onnxruntime 插件（自动注册，无需手写桥接）。
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
