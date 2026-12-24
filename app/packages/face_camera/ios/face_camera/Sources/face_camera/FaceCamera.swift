import AVFoundation
import Vision

/// Front camera and face tracking. Call from the main thread; frames arrive on a worker queue.
final class FaceCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
  enum CameraError: LocalizedError {
    case unavailable
    var errorDescription: String? { "The front camera is not available" }
  }

  private static let trackEvery = 3
  private static let minPixels = 100

  let session = AVCaptureSession()
  private let device: AVCaptureDevice
  private let queue = DispatchQueue(label: "face_camera")
  private let onFrame: ([String: Any]) -> Void

  // Used on the worker queue only.
  private var face: FaceGeometry?
  private var count = 0

  init(onFrame: @escaping ([String: Any]) -> Void) throws {
    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
      throw CameraError.unavailable
    }
    self.device = device
    self.onFrame = onFrame
    super.init()

    let input = try AVCaptureDeviceInput(device: device)
    let output = AVCaptureVideoDataOutput()
    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    output.alwaysDiscardsLateVideoFrames = true
    output.setSampleBufferDelegate(self, queue: queue)

    session.beginConfiguration()
    guard session.canSetSessionPreset(.vga640x480), session.canAddInput(input), session.canAddOutput(output) else {
      session.commitConfiguration()
      throw CameraError.unavailable
    }
    session.sessionPreset = .vga640x480
    session.addInput(input)
    session.addOutput(output)
    if let connection = output.connection(with: .video) {
      // Upright pictures, matching the portrait-only app.
      if #available(iOS 17.0, *) {
        if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
      } else if connection.isVideoOrientationSupported {
        connection.videoOrientation = .portrait
      }
    }
    session.commitConfiguration()

    // Left alone, iPhones slow the frame rate in dim light.
    let rates = device.activeFormat.videoSupportedFrameRateRanges
    if rates.contains(where: { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }) {
      configure {
        $0.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
        $0.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
      }
    }
    setLocked(false)
  }

  func start() { queue.async { self.session.startRunning() } }
  func stop() { queue.async { self.session.stopRunning() } }

  /// Freezes exposure and white balance, so the phone's own corrections do not hide the pulse.
  func setLocked(_ locked: Bool) {
    let exposure: AVCaptureDevice.ExposureMode = locked ? .locked : .continuousAutoExposure
    let balance: AVCaptureDevice.WhiteBalanceMode = locked ? .locked : .continuousAutoWhiteBalance
    configure {
      if $0.isExposureModeSupported(exposure) { $0.exposureMode = exposure }
      if $0.isWhiteBalanceModeSupported(balance) { $0.whiteBalanceMode = balance }
    }
  }

  private func configure(_ change: (AVCaptureDevice) -> Void) {
    guard (try? device.lockForConfiguration()) != nil else { return }
    change(device)
    device.unlockForConfiguration()
  }

  func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
    guard let image = CMSampleBufferGetImageBuffer(buffer) else { return }
    // Locate the face every third frame; colour is still read on every frame.
    if count % Self.trackEvery == 0 { face = track(image) }
    count += 1

    var event: [String: Any] = ["t": CMSampleBufferGetPresentationTimeStamp(buffer).seconds]
    if let face, let forehead = average(image, [face.forehead]), let cheeks = average(image, face.cheeks) {
      let size = CGSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
      event["rgb"] = forehead.rgb + cheeks.rgb
      event["x"] = Double(face.nose.x / size.width)
      event["y"] = Double(face.nose.y / size.height)
      event["width"] = Double(face.width / size.width)
      event["clipped"] = max(forehead.clipped, cheeks.clipped)
    }
    onFrame(event)
  }

  private func track(_ image: CVPixelBuffer) -> FaceGeometry? {
    let request = VNDetectFaceLandmarksRequest()
    try? VNImageRequestHandler(cvPixelBuffer: image, orientation: .up).perform([request])
    let largest = request.results?.max { $0.boundingBox.width < $1.boundingBox.width }
    let size = CGSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
    return largest.flatMap { FaceGeometry($0, imageSize: size) }
  }

  private func average(_ image: CVPixelBuffer, _ polygons: [[CGPoint]]) -> (rgb: [Double], clipped: Double)? {
    CVPixelBufferLockBaseAddress(image, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to: UInt8.self) else { return nil }
    let stride = CVPixelBufferGetBytesPerRow(image)
    let maxX = CVPixelBufferGetWidth(image) - 1
    let maxY = CVPixelBufferGetHeight(image) - 1
    var r = 0
    var g = 0
    var b = 0
    var n = 0
    var clipped = 0
    for polygon in polygons {
      let xs = polygon.map(\.x)
      let ys = polygon.map(\.y)
      let left = max(0, Int(xs.min()!))
      let right = min(maxX, Int(xs.max()!))
      let top = max(0, Int(ys.min()!))
      let bottom = min(maxY, Int(ys.max()!))
      guard left <= right, top <= bottom else { continue }
      for y in top...bottom {
        for x in left...right where Self.inside(polygon, CGFloat(x), CGFloat(y)) {
          let p = base + y * stride + x * 4  // BGRA
          b += Int(p[0])
          g += Int(p[1])
          r += Int(p[2])
          if p[2] > 250 { clipped += 1 }
          n += 1
        }
      }
    }
    guard n >= Self.minPixels else { return nil }
    let count = Double(n)
    return ([Double(r) / count, Double(g) / count, Double(b) / count], Double(clipped) / count)
  }

  private static func inside(_ p: [CGPoint], _ x: CGFloat, _ y: CGFloat) -> Bool {
    var result = false
    var j = p.count - 1
    for i in p.indices {
      if (p[i].y > y) != (p[j].y > y), x < (p[j].x - p[i].x) * (y - p[i].y) / (p[j].y - p[i].y) + p[i].x {
        result.toggle()
      }
      j = i
    }
    return result
  }
}

/// Skin patches in pixels, top-left origin. Apple Vision has no forehead or cheek points, so the
/// patches are placed from the eyes and mouth and follow the tilt of the head.
struct FaceGeometry {
  let forehead: [CGPoint]
  let cheeks: [[CGPoint]]
  let nose: CGPoint
  let width: CGFloat

  init?(_ observation: VNFaceObservation, imageSize: CGSize) {
    guard let marks = observation.landmarks,
      let eyeA = Self.centre(marks.leftEye, imageSize),
      let eyeB = Self.centre(marks.rightEye, imageSize),
      let mouth = Self.centre(marks.outerLips, imageSize),
      let nose = Self.centre(marks.nose, imageSize)
    else { return nil }
    let eyes = CGPoint(x: (eyeA.x + eyeB.x) / 2, y: (eyeA.y + eyeB.y) / 2)
    let across = CGVector(dx: eyeB.x - eyeA.x, dy: eyeB.y - eyeA.y)  // eye to eye
    let up = CGVector(dx: eyes.x - mouth.x, dy: eyes.y - mouth.y)  // mouth to eyes

    func box(_ c: CGPoint, _ halfWidth: CGFloat, _ low: CGFloat, _ high: CGFloat) -> [CGPoint] {
      [(-halfWidth, low), (halfWidth, low), (halfWidth, high), (-halfWidth, high)].map { a, u in
        CGPoint(x: c.x + a * across.dx + u * up.dx, y: c.y + a * across.dy + u * up.dy)
      }
    }
    forehead = box(eyes, 0.42, 0.48, 0.78)
    cheeks = [box(eyeA, 0.2, -0.72, -0.4), box(eyeB, 0.2, -0.72, -0.4)]
    self.nose = nose
    width = observation.boundingBox.width * imageSize.width
  }

  private static func centre(_ region: VNFaceLandmarkRegion2D?, _ size: CGSize) -> CGPoint? {
    guard let points = region?.pointsInImage(imageSize: size), !points.isEmpty else { return nil }
    let n = CGFloat(points.count)
    // Vision counts up from the bottom; pixel rows count down from the top.
    return CGPoint(x: points.map(\.x).reduce(0, +) / n, y: size.height - points.map(\.y).reduce(0, +) / n)
  }
}
