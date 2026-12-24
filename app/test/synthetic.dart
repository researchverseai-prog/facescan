import 'dart:math';

import 'package:facescan/vitals/engine.dart';

/// Same generator as test/dsp.test.mjs, so both versions can be compared on identical input.
class Rng {
  Rng(this._s);
  int _s;

  static int _i32(int v) => v.toSigned(32);
  static int _ushr(int v, int n) => v.toUnsigned(32) >> n;

  double u() {
    _s = _i32(_s + 0x6d2b79f5);
    var t = _i32((_s ^ _ushr(_s, 15)) * (1 | _s));
    t = _i32((t + (t ^ _ushr(t, 7)) * (61 | t)) ^ t);
    return (t ^ _ushr(t, 14)).toUnsigned(32) / 4294967296;
  }

  double n() => sqrt(-2 * log(u() + 1e-12)) * cos(2 * pi * u());
}

List<FaceSample> face({
  double bpm = 72,
  double resp = 15,
  double rsaMs = 40,
  double breath = 1,
  double amp = 0.006,
  double noise = 0.001,
  int seconds = 60,
  int fps = 30,
  int seed = 1,
}) {
  final rng = Rng(seed);
  final fr = resp / 60;
  final beats = [0.0];
  while (beats.last < seconds + 2) {
    final t = beats.last;
    beats.add(t + 60 / bpm + rsaMs / 1000 * sin(2 * pi * fr * t));
  }
  var k = 0;
  return List.generate(seconds * fps, (i) {
    final t = i / fps + (rng.u() - 0.5) * 0.008 + 0.01;
    while (beats[k + 1] < t) {
      k++;
    }
    final ph = 2 * pi * (t - beats[k]) / (beats[k + 1] - beats[k]);
    final br = sin(2 * pi * fr * t);
    final p = amp * (1 + 0.2 * breath * br) * (cos(ph) + 0.3 * cos(2 * ph));
    final light = 1 + 0.03 * sin(2 * pi * 0.05 * t);
    List<double> region() => [
      170 * light * (1 - 0.33 * p + noise * rng.n()),
      120 * light * (1 - 0.77 * p + noise * rng.n()),
      100 * light * (1 - 0.53 * p + noise * rng.n()),
    ];
    return FaceSample(t: t, forehead: region(), cheeks: region(), y: 0.5 + 0.002 * breath * br + 0.0005 * rng.n());
  });
}
