import 'dsp.dart';

/// One usable camera frame: average forehead and cheek colour, and vertical face position.
class FaceSample {
  const FaceSample({required this.t, required this.forehead, required this.cheeks, required this.y});

  /// Seconds.
  final double t;
  final List<double> forehead;
  final List<double> cheeks;
  final double y;
}

sealed class Analysis {
  const Analysis();
}

class Rejected extends Analysis {
  const Rejected(this.reason);
  final String reason;
}

class Vitals extends Analysis {
  const Vitals({
    required this.heartRate,
    required this.snrDb,
    required this.ibiErrorMs,
    required this.hrv,
    required this.breathingRate,
    required this.fps,
    required this.seconds,
  });

  final double heartRate;
  final double snrDb;
  final double ibiErrorMs;

  /// Null when the signal does not support it, as is [breathingRate].
  final Hrv? hrv;
  final double? breathingRate;
  final double fps;
  final double seconds;
}

/// Turns a scan into vitals. Implement this to use a licensed SDK or an AI model instead.
abstract interface class VitalsEngine {
  /// Stored in the report, so that every reading can be traced to the code that made it.
  String get version;

  Analysis analyse(List<FaceSample> samples);
}

class PosEngine implements VitalsEngine {
  const PosEngine();

  @override
  String get version => 'POS 1';

  @override
  Analysis analyse(List<FaceSample> samples) {
    if (samples.length < 2) return const Rejected('No face signal was recorded.');
    final t = [for (final s in samples) s.t];
    final seconds = t.last - t.first;
    final fps = (samples.length - 1) / seconds;
    if (seconds < Limits.minSeconds) return const Rejected('The scan was too short.');
    if (fps < Limits.minFps) {
      return Rejected(
        'The camera ran too slowly (${fps.toStringAsFixed(0)} frames/s). Use brighter light and close other apps.',
      );
    }
    for (var i = 1; i < t.length; i++) {
      if (t[i] - t[i - 1] > Limits.maxGapSeconds) {
        return const Rejected('The scan was interrupted. Please keep still and rescan.');
      }
    }

    const fs = 30.0;
    Signal region(double Function(FaceSample s, int c) pick) {
      final [r, g, b] = [
        for (var c = 0; c < 3; c++) resample(t, [for (final s in samples) pick(s, c)], fs),
      ];
      return pos(r, g, b, fs);
    }

    final pulse = region((s, c) => (s.forehead[c] + s.cheeks[c]) / 2);
    final hr = heartRate(pulse, fs);
    final mid = pulse.length >> 1;
    final first = heartRate(pulse.sublist(0, mid), fs).bpm;
    final second = heartRate(pulse.sublist(mid), fs).bpm;
    if (hr.snrDb < Limits.minSnrDb || (first - second).abs() > Limits.maxHalfDiffBpm) {
      return const Rejected('The pulse signal was too weak or unsteady. Face a window or lamp, keep still and rescan.');
    }

    final hz = hr.bpm / 60;
    final all = beats(pulse, fs, hz);
    final error = ibiError(
      beats(region((s, c) => s.forehead[c]), fs, hz).t,
      beats(region((s, c) => s.cheeks[c]), fs, hz).t,
      hz,
    );
    final h = hrv(all.t);
    final hrvOk = h != null && error <= Limits.maxIbiErrorMs && h.beatYield >= Limits.minBeatYield;
    return Vitals(
      heartRate: hr.bpm,
      snrDb: hr.snrDb,
      ibiErrorMs: error,
      hrv: hrvOk ? h : null,
      breathingRate: respiration(all, t, [for (final s in samples) s.y]),
      fps: fps,
      seconds: seconds,
    );
  }
}
