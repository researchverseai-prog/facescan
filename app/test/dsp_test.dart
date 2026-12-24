import 'package:facescan/vitals/dsp.dart';
import 'package:facescan/vitals/engine.dart';
import 'package:flutter_test/flutter_test.dart';

import 'synthetic.dart';

// Input settings and the web version's output (js/dsp.js) for them. A null result means rejected.
const golden = <(Map<String, num>, Map<String, double?>?)>[
  (
    {'bpm': 50, 'resp': 10, 'rsaMs': 40, 'breath': 1, 'amp': 0.006, 'noise': 0.001, 'seed': 1},
    {
      'hr': 49.800000000000004,
      'snr': 11.07806990754221,
      'ibiError': 27.179670800070216,
      'resp': 9.900000000000004,
      'sdnn': null,
      'rmssd': null,
      'si': null,
    },
  ),
  (
    {'bpm': 74, 'resp': 18, 'rsaMs': 40, 'breath': 1, 'amp': 0.006, 'noise': 0.0002, 'seed': 3},
    {
      'hr': 73.80000000000003,
      'snr': 13.717063106074676,
      'ibiError': 4.751489955884157,
      'resp': 18.000000000000007,
      'sdnn': 20.464510448252,
      'rmssd': 28.84743385171349,
      'si': 521.9331721482429,
    },
  ),
  (
    {'bpm': 70, 'resp': 15, 'rsaMs': 60, 'breath': 1, 'amp': 0.006, 'noise': 0.0004, 'seed': 5},
    {
      'hr': 70.20000000000002,
      'snr': 10.16747649202329,
      'ibiError': 10.07796563889727,
      'resp': 15.000000000000007,
      'sdnn': 35.710972371045486,
      'rmssd': 46.21210339581596,
      'si': 199.9860500279549,
    },
  ),
  (
    {'bpm': 140, 'resp': 24, 'rsaMs': 12, 'breath': 1, 'amp': 0.006, 'noise': 0.001, 'seed': 1},
    {
      'hr': 139.79999999999964,
      'snr': 8.928471953962873,
      'ibiError': 18.401220791626226,
      'resp': 24.000000000000014,
      'sdnn': null,
      'rmssd': null,
      'si': null,
    },
  ),
  (
    {'bpm': 88, 'resp': 15, 'rsaMs': 40, 'breath': 1, 'amp': 0.006, 'noise': 0.002, 'seed': 9},
    {
      'hr': 88.20000000000005,
      'snr': 5.763292982328009,
      'ibiError': 39.55349146306627,
      'resp': 14.90554782522687,
      'sdnn': null,
      'rmssd': null,
      'si': null,
    },
  ),
  (
    {'bpm': 72, 'resp': 15, 'rsaMs': 0, 'breath': 0, 'amp': 0.006, 'noise': 0.001, 'seed': 4},
    {
      'hr': 72.00000000000003,
      'snr': 12.030935043877733,
      'ibiError': 22.772681691026914,
      'resp': null,
      'sdnn': null,
      'rmssd': null,
      'si': null,
    },
  ),
  ({'bpm': 72, 'resp': 15, 'rsaMs': 40, 'breath': 1, 'amp': 0, 'noise': 0.004, 'seed': 2}, null),
];

void main() {
  const engine = PosEngine();

  for (final (input, want) in golden) {
    test('matches the web version for $input', () {
      double d(String k) => input[k]!.toDouble();
      final got = engine.analyse(
        face(
          bpm: d('bpm'),
          resp: d('resp'),
          rsaMs: d('rsaMs'),
          breath: d('breath'),
          amp: d('amp'),
          noise: d('noise'),
          seed: input['seed']! as int,
        ),
      );
      if (want == null) return expect(got, isA<Rejected>());
      final v = got as Vitals;
      final actual = {
        'hr': v.heartRate,
        'snr': v.snrDb,
        'ibiError': v.ibiErrorMs,
        'resp': v.breathingRate,
        'sdnn': v.hrv?.sdnn,
        'rmssd': v.hrv?.rmssd,
        'si': v.hrv?.stressIndex,
      };
      want.forEach((k, w) => expect(actual[k], w == null ? isNull : closeTo(w, 1e-6), reason: k));
    });
  }

  test('never invents a heart rate from noise', () {
    for (var seed = 1; seed <= 30; seed++) {
      expect(engine.analyse(face(amp: 0, noise: 0.004, seed: seed)), isA<Rejected>(), reason: 'seed $seed');
    }
  });

  test('rejects empty, short, slow and interrupted scans', () {
    String reason(List<FaceSample> s) => (engine.analyse(s) as Rejected).reason;
    expect(reason([]), contains('No face'));
    expect(reason(face(seconds: 20)), contains('short'));
    expect(reason(face(fps: 10)), contains('slowly'));
    expect(
      reason([
        for (final s in face())
          if (s.t < 20 || s.t > 22) s,
      ]),
      contains('interrupted'),
    );
  });

  test('Baevsky index matches a hand calculation', () {
    // 30 beats: 20 at 0.81 s and 10 at 0.91 s -> AMo 66.7 %, Mo 0.825 s, range 0.1 s -> SI 404
    final t = [0.0];
    for (var i = 0; i < 30; i++) {
      t.add(t.last + (i % 3 == 2 ? 0.91 : 0.81));
    }
    final h = hrv(t)!;
    expect(h.stressIndex, closeTo(404, 1));
    expect(h.stressLevel, 'High');
  });
}
