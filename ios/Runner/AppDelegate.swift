import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // 原生 chrome 的强调色启动时先用粉笔黄（Flutter 侧随后会按设置里的强调色覆盖）：
    // 导航栏按钮、返回箭头等默认用系统蓝，这里统一成应用自己的强调色。
    UIView.appearance().tintColor =
        UIColor(red: 235.0 / 255.0, green: 214.0 / 255.0, blue: 90.0 / 255.0, alpha: 1.0)
    // 本地墨迹分割走 flutter_onnxruntime 插件（自动注册，无需手写桥接）。
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // 外观设置：Flutter 侧在启动、回到前台、切换主题/强调色时告诉原生层，
    // 原生导航栏、玻璃面板、警告框跟 app 的设置走，而不是只跟系统。
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ChalkboardAppearance")
    else { return }
    let channel = FlutterMethodChannel(
        name: "chalkboard/appearance", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "setAppearance", let args = call.arguments as? [String: Any] else {
        result(FlutterMethodNotImplemented)
        return
      }
      Self.applyAppearance(args)
      result(nil)
    }
  }

  private static func applyAppearance(_ args: [String: Any]) {
    guard let window = keyWindow() else { return }
    switch args["style"] as? String {
    case "light": window.overrideUserInterfaceStyle = .light
    case "dark": window.overrideUserInterfaceStyle = .dark
    default: window.overrideUserInterfaceStyle = .unspecified
    }
    if let light = args["accentLight"] as? NSNumber, let dark = args["accentDark"] as? NSNumber {
      window.tintColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? Self.color(dark) : Self.color(light)
      }
    }
  }

  private static func keyWindow() -> UIWindow? {
    UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap { $0.windows }
        .first { $0.isKeyWindow }
  }

  private static func color(_ argb: NSNumber) -> UIColor {
    let v = argb.intValue
    return UIColor(
        red: CGFloat((v >> 16) & 0xFF) / 255.0,
        green: CGFloat((v >> 8) & 0xFF) / 255.0,
        blue: CGFloat(v & 0xFF) / 255.0,
        alpha: CGFloat((v >> 24) & 0xFF) / 255.0)
  }
}
