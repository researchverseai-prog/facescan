import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Skin patch averages for one patch of face.
typedef Rgb = List<double>;

/// What the camera saw in one frame. Positions and sizes are fractions of the frame.
class FaceFrame {
  const FaceFrame({required this.t, this.face});

  factory FaceFrame.fromMap(Map<Object?, Object?> m) {
    final rgb = (m['rgb'] as List?)?.cast<double>();
    return FaceFrame(
      t: m['t']! as double,
      face: rgb == null
          ? null
          : Face(
              forehead: rgb.sublist(0, 3),
              cheeks: rgb.sublist(3, 6),
              x: m['x']! as double,
              y: m['y']! as double,
              width: m['width']! as double,
              clipped: m['clipped']! as double,
            ),
    );
  }

  /// Sensor time in seconds. Only differences are meaningful.
  final double t;

  /// Null when no usable face is in view.
  final Face? face;
}

class Face {
  const Face({
    required this.forehead,
    required this.cheeks,
    required this.x,
    required this.y,
    required this.width,
    required this.clipped,
  });

  final Rgb forehead;
  final Rgb cheeks;

  /// Nose position.
  final double x;
  final double y;
  final double width;

  /// Largest share of overexposed pixels in either patch.
  final double clipped;
}

/// The front camera. Methods throw [PlatformException]; code `permission` means access was refused.
class FaceCamera {
  const FaceCamera();

  static const _methods = MethodChannel('face_camera');
  static const _events = EventChannel('face_camera/frames');

  Stream<FaceFrame> get frames =>
      _events.receiveBroadcastStream().map((e) => FaceFrame.fromMap(e as Map<Object?, Object?>));

  Future<void> start() => _methods.invokeMethod('start');
  Future<void> stop() => _methods.invokeMethod('stop');

  /// Freezes exposure and white balance, so the phone's own corrections do not hide the pulse.
  Future<void> setLocked(bool locked) => _methods.invokeMethod('setLocked', locked);
}

class FaceCameraPreview extends StatelessWidget {
  const FaceCameraPreview({super.key});

  @override
  Widget build(BuildContext context) => switch (defaultTargetPlatform) {
    TargetPlatform.iOS => const UiKitView(viewType: 'face_camera/preview'),
    _ => const AndroidView(viewType: 'face_camera/preview'),
  };
}
