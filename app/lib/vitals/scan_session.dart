import 'dart:math';

import 'package:face_camera/face_camera.dart';

import 'dsp.dart';
import 'engine.dart';

/// Decides, frame by frame, what to tell the user and which frames to keep. No camera code here.
///
/// A scan waits for a good, steady view, locks the camera's exposure, lets it settle, then records.
class ScanSession {
  static const scanSeconds = 60.0;
  static const _steadySeconds = 1.5;
  static const _settleSeconds = 0.7;

  final samples = <FaceSample>[];
  String hint = 'Place your face in the oval';
  bool restarted = false;

  /// Whether the camera's exposure and white balance should be locked.
  bool locked = false;

  double? _goodSince;
  double? _lockedAt;
  double? _lastGood;
  double? _lastT;
  Face? _prev;

  double get progress => samples.isEmpty ? 0 : samples.last.t - samples.first.t;
  bool get done => progress >= scanSeconds;

  void add(FaceFrame frame) {
    final t = frame.t;
    if (done || (_lastT != null && t <= _lastT!)) return;
    _lastT = t;

    final face = frame.face;
    final issue = _problem(face);
    _prev = face;

    // One gap spoils the beat timing, so start again as soon as it happens.
    if (_lastGood != null && t - _lastGood! > Limits.maxGapSeconds) _reset();
    if (issue != null) {
      hint = issue;
      return;
    }
    _lastGood = t;
    _goodSince ??= t;
    hint = 'Hold still and breathe normally';

    if (!locked) {
      if (t - _goodSince! < _steadySeconds) return;
      locked = true;
      _lockedAt = t;
    }
    if (t - _lockedAt! < _settleSeconds) return;
    samples.add(FaceSample(t: t, forehead: face!.forehead, cheeks: face.cheeks, y: face.y));
  }

  void _reset() {
    restarted = restarted || samples.isNotEmpty;
    samples.clear();
    locked = false;
    _goodSince = _lockedAt = _lastGood = null;
  }

  String? _problem(Face? f) {
    if (f == null) return 'Place your face in the oval';
    if (f.width < 0.25) return 'Move closer';
    if (f.width > 0.85) return 'Move back a little';
    if ((f.forehead.reduce(max) + f.cheeks.reduce(max)) / 2 < 60) return 'Too dark. Face a window or lamp';
    if (f.clipped > 0.2) return 'Too bright. Avoid direct light';
    final p = _prev;
    if (p != null && sqrt(pow(f.x - p.x, 2) + pow(f.y - p.y, 2)) > 0.03) return 'Keep still';
    return null;
  }
}
