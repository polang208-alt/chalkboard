// 本地 ONNX 推理通道（chalkboard/onnx）：墨迹分割模型 LS-HDIB INT8。
//
// load: 收到 Flutter 传来的模型字节 → 落盘 NSTemporaryDirectory → 建会话。
// run:  RGBA(HWC, uint8) → RGB/255 CHW float，边缘复制补齐到 32 倍数，
//       推理后回传概率图（Float32, 补齐后尺寸）；Dart 侧裁剪+阈值。
//
// 依赖：ios/Podfile 中 pod 'onnxruntime-objc'（onnxruntime_objc 模块）。
import Foundation
import Flutter
import onnxruntime_objc

final class OnnxPlugin: NSObject {
  private static let channelName = "chalkboard/onnx"

  private var session: ORTSession?
  private var inputName: String?
  private var outputName: String?
  private let queue = DispatchQueue(label: "chalkboard.onnx")

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    let plugin = OnnxPlugin()
    channel.setMethodCallHandler { call, result in
      plugin.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "load":
      queue.async { self.handleLoad(call: call, result: result) }
    case "run":
      queue.async { self.handleRun(call: call, result: result) }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - load

  private func handleLoad(call: FlutterMethodCall, result: @escaping FlutterResult) {
    do {
      guard let args = call.arguments as? [String: Any],
            let typed = args["model"] as? FlutterStandardTypedData else {
        throw OnnxError.badArgs
      }
      let dir = NSTemporaryDirectory()
      let path = (dir as NSString).appendingPathComponent("lshdib_int8.onnx")
      try typed.data.write(to: URL(fileURLWithPath: path), options: .atomic)
      let env = try ORTEnv(envName: "chalkboard_onnx")
      let sess = try ORTSession(env: env, modelPath: path)
      let names = try sess.inputNames()
      let outs = try sess.outputNames()
      guard let inName = names.first, let outName = outs.first else {
        throw OnnxError.noTensorNames
      }
      session = sess
      inputName = inName
      outputName = outName
      result(true)
    } catch {
      session = nil
      result(FlutterError(code: "load_failed", message: "\(error)", details: nil))
    }
  }

  // MARK: - run

  private func handleRun(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let sess = session, let inName = inputName, let outName = outputName else {
      return FlutterError(code: "no_session", message: "model not loaded", details: nil)
    }
    do {
      guard let args = call.arguments as? [String: Any],
            let typed = args["rgba"] as? FlutterStandardTypedData,
            let width = args["width"] as? Int,
            let height = args["height"] as? Int,
            width > 0, height > 0,
            typed.data.count >= width * height * 4 else {
        throw OnnxError.badArgs
      }

      // 补齐到 32 倍数（U-Net 下采样要求）
      let ph = (32 - height % 32) % 32
      let pw = (32 - width % 32) % 32
      let hh = height + ph, ww = width + pw
      let plane = hh * ww

      let rgba = typed.data
      let count = 3 * plane
      let inputData = NSMutableData(length: count * MemoryLayout<Float>.size)!
      let floats = inputData.bytes.bindMemory(to: Float.self, capacity: count)
      // HWC RGBA uint8 → CHW RGB float /255，边缘复制补齐
      rgba.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
        let px = raw.bindMemory(to: UInt8.self)
        for c in 0..<3 {
          let base = floats + c * plane
          for y in 0..<height {
            let srcRow = y * width * 4
            let dstRow = y * ww
            for x in 0..<width {
              base[dstRow + x] = Float(px[srcRow + x * 4 + c]) / 255.0
            }
            // 右侧补齐：复制该行最后一个像素
            let last = base[dstRow + width - 1]
            for x in width..<ww {
              base[dstRow + x] = last
            }
          }
          // 底部补齐：复制最后一行
          for y in height..<hh {
            let srcOff = (height - 1) * ww
            base.copy(from: base + srcOff, count: ww)
          }
        }
      }

      let shape: [NSNumber] = [1, 3, NSNumber(value: hh), NSNumber(value: ww)]
      let input = try ORTValue(
        tensorData: inputData,
        elementType: ORTTensorElementDataType.float,
        shape: shape)
      let outputs = try sess.run(
        withInputs: [inName: input],
        outputNames: [outName],
        runOptions: nil)
      guard let out = outputs[outName] else {
        throw OnnxError.noOutput
      }
      let outData = try out.tensorData()
      let outShape = try out.tensorShape()
      // 输出应为 [1,1,hh,ww]；取元素数校验
      var elems = 1
      for d in outShape { elems *= d.intValue }
      if elems < hh * ww { throw OnnxError.badOutputShape }
      result([
        "prob": FlutterStandardTypedData(bytes: outData as Data),
        "width": ww,
        "height": hh,
      ])
    } catch {
      result(FlutterError(code: "run_failed", message: "\(error)", details: nil))
    }
  }
}

private enum OnnxError: Error, CustomStringConvertible {
  case badArgs, noTensorNames, noOutput, badOutputShape

  var description: String {
    switch self {
    case .badArgs: return "bad arguments"
    case .noTensorNames: return "model has no tensor names"
    case .noOutput: return "model produced no output"
    case .badOutputShape: return "unexpected output shape"
    }
  }
}
