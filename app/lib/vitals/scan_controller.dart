import 'dart:async';
import 'dart:isolate';

import 'package:face_camera/face_camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'engine.dart';
import 'scan_session.dart';

enum ScanStatus { starting, scanning, analysing, done, failed }

typedef Analyse = Future<Analysis> Function(List<FaceSample> samples);

/// Runs one scan: camera on, frames to [ScanSession], camera off, analysis.
class ScanController extends ChangeNotifier {
  ScanController({this.camera = const FaceCamera(), Analyse? analyse}) : _analyse = analyse ?? _inBackground;

  static Future<Analysis> _inBackground(List<FaceSample> samples) =>
      Isolate.run(() => const PosEngine().analyse(samples));

  static const _silence = Duration(seconds: 10);

  final FaceCamera camera;
  final Analyse _analyse;
  final session = ScanSession();
  ScanStatus status = ScanStatus.starting;
  String error = '';
  Vitals? vitals;

  StreamSubscription<FaceFrame>? _frames;
  Timer? _watchdog;
  bool _locked = false;
  bool _disposed = false;

  bool get _ended => _disposed || status == ScanStatus.done || status == ScanStatus.failed;

  Future<void> start() async {
    _frames = camera.frames.listen(
      _onFrame,
      onError: (Object e) => fail('The camera stopped working. Please try again.'),
    );
    try {
      await camera.start();
    } on PlatformException catch (e) {
      return fail(
        e.code == 'permission'
            ? 'Camera permission was refused. Allow it in your phone settings, then try again.'
            : 'The camera could not start: ${e.message ?? e.code}',
      );
    }
    // Leaving while the permission question was open must not leave the camera on.
    if (_ended) return camera.stop();
    status = ScanStatus.scanning;
    _feedWatchdog();
    notifyListeners();
  }

  void _feedWatchdog() {
    _watchdog?.cancel();
    _watchdog = Timer(_silence, () => fail('The camera sent no pictures. Close other camera apps and try again.'));
  }

  void _onFrame(FaceFrame frame) {
    if (status != ScanStatus.scanning) return;
    _feedWatchdog();
    session.add(frame);
    if (session.locked != _locked) {
      _locked = session.locked;
      // Locking improves the signal but is not essential, so a phone that cannot do it still scans.
      camera.setLocked(_locked).catchError((Object _) {});
    }
    if (session.done) unawaited(_finish());
    notifyListeners();
  }

  Future<void> _finish() async {
    status = ScanStatus.analysing;
    await _stopCamera();
    try {
      final result = await _analyse(session.samples);
      if (_ended) return;
      switch (result) {
        case Rejected(:final reason):
          await fail(reason);
        case Vitals():
          vitals = result;
          status = ScanStatus.done;
          notifyListeners();
      }
    } catch (_) {
      await fail('The scan could not be analysed. Please try again.');
    }
  }

  Future<void> fail(String message) async {
    if (_ended) return;
    status = ScanStatus.failed;
    error = message;
    notifyListeners();
    await _stopCamera();
  }

  Future<void> _stopCamera() async {
    _watchdog?.cancel();
    final frames = _frames;
    _frames = null;
    if (frames == null) return;
    unawaited(frames.cancel());
    await camera.stop();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_stopCamera());
    super.dispose();
  }
}
