import AVFoundation
import Flutter
import UIKit

public class FaceCameraPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  private var sink: FlutterEventSink?
  private var camera: FaceCamera?
  private let preview = PreviewView()
  /// Changes on every start and stop, so that a late permission answer cannot turn the camera on.
  private var request = 0

  public static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = FaceCameraPlugin()
    let methods = FlutterMethodChannel(name: "face_camera", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(plugin, channel: methods)
    FlutterEventChannel(name: "face_camera/frames", binaryMessenger: registrar.messenger())
      .setStreamHandler(plugin)
    registrar.register(PreviewFactory(view: plugin.preview), withId: "face_camera/preview")
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "start":
      start(result)
    case "stop":
      stop()
      result(nil)
    case "setLocked":
      camera?.setLocked(call.arguments as? Bool ?? false)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func start(_ result: @escaping FlutterResult) {
    stop()
    let mine = request
    AVCaptureDevice.requestAccess(for: .video) { granted in
      DispatchQueue.main.async {
        guard granted else {
          return result(FlutterError(code: "permission", message: "Camera permission was refused", details: nil))
        }
        guard mine == self.request else {
          return result(FlutterError(code: "cancelled", message: "The scan was cancelled", details: nil))
        }
        do {
          let camera = try FaceCamera { [weak self] frame in
            DispatchQueue.main.async { self?.sink?(frame) }
          }
          self.preview.previewLayer.session = camera.session
          camera.start()
          self.camera = camera
          UIApplication.shared.isIdleTimerDisabled = true
          result(nil)
        } catch {
          result(FlutterError(code: "camera", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func stop() {
    request += 1
    guard let camera else { return }
    camera.stop()
    self.camera = nil
    preview.previewLayer.session = nil
    UIApplication.shared.isIdleTimerDisabled = false
  }

  public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    return nil
  }

  public func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }
}

private final class PreviewView: UIView {
  override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
  var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

  init() {
    super.init(frame: .zero)
    previewLayer.videoGravity = .resizeAspectFill
  }

  required init?(coder: NSCoder) { fatalError("Not used from a storyboard") }
}

private final class PreviewFactory: NSObject, FlutterPlatformViewFactory {
  private let view: UIView
  init(view: UIView) { self.view = view }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    PreviewPlatformView(view)
  }
}

private final class PreviewPlatformView: NSObject, FlutterPlatformView {
  private let content: UIView
  init(_ content: UIView) { self.content = content }
  func view() -> UIView { content }
}
