// Pulse signal processing: a port of js/dsp.js. test/dsp_test.dart checks that both give
// the same numbers, so change them together. Rates are in Hz unless the name says otherwise.
import 'dart:math';

typedef Signal = List<double>;

abstract final class Limits {
  static const minSeconds = 45.0;
  static const minFps = 15.0;
  static const maxGapSeconds = 0.5;
  static const minSnrDb = 0.0;
  static const maxIbiErrorMs = 15.0;
  static const maxHalfDiffBpm = 6.0;
  static const minBeatYield = 0.85;
  static const minRespPeakShare = 0.42;
  static const maxRespDiffPerMin = 1.5;
}

double _mean(Signal x) => x.fold(0.0, (a, b) => a + b) / x.length;

double _std(Signal x) {
  final m = _mean(x);
  return sqrt(_mean([for (final v in x) (v - m) * (v - m)]));
}

double _median(Signal x) {
  final s = [...x]..sort();
  final h = s.length >> 1;
  return s.length.isOdd ? s[h] : (s[h - 1] + s[h]) / 2;
}

/// Linear interpolation of irregular samples (t in seconds) onto a uniform grid.
Signal resample(Signal t, Signal x, double fs) {
  final n = ((t.last - t.first) * fs).floor() + 1;
  var j = 0;
  return List.generate(n, (i) {
    final ti = t.first + i / fs;
    while (j < t.length - 2 && t[j + 1] < ti) {
      j++;
    }
    final w = (ti - t[j]) / (t[j + 1] - t[j]);
    return x[j] + w * (x[j + 1] - x[j]);
  });
}

/// POS (Wang et al. 2017, "Algorithmic Principles of Remote PPG").
///
/// Sign is flipped so that peaks are systolic: more blood means darker skin, and the
/// sharp systolic peak times beats far better than the blunt trough.
Signal pos(Signal r, Signal g, Signal b, double fs) {
  final n = r.length;
  final l = (1.6 * fs).round();
  final h = List.filled(n, 0.0);
  Signal normalised(Signal c, int s) {
    final w = c.sublist(s, s + l);
    final m = _mean(w);
    return [for (final v in w) v / m];
  }

  for (var s = 0; s + l <= n; s++) {
    final rw = normalised(r, s), gw = normalised(g, s), bw = normalised(b, s);
    final s1 = List.generate(l, (i) => gw[i] - bw[i]);
    final s2 = List.generate(l, (i) => gw[i] + bw[i] - 2 * rw[i]);
    final sd2 = _std(s2);
    final a = _std(s1) / (sd2 == 0 ? 1e-12 : sd2);
    final p = List.generate(l, (i) => s1[i] + a * s2[i]);
    final m = _mean(p);
    for (var i = 0; i < l; i++) {
      h[s + i] -= p[i] - m;
    }
  }
  return h;
}

Signal _biquad(Signal x, double fc, double fs, {required bool high}) {
  final w = 2 * pi * fc / fs;
  final c = cos(w);
  final alpha = sin(w) / sqrt2;
  final a0 = 1 + alpha;
  final b1 = (high ? -(1 + c) : 1 - c) / a0;
  final b0 = b1.abs() / 2;
  final a1 = -2 * c / a0;
  final a2 = (1 - alpha) / a0;
  var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
  return List.generate(x.length, (i) {
    final y = b0 * x[i] + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2;
    x2 = x1;
    x1 = x[i];
    y2 = y1;
    return y1 = y;
  });
}

/// Zero-phase band-pass: forward then backward, so beat timing is not shifted.
Signal bandpass(Signal x, double lo, double hi, double fs) {
  final m = _mean(x);
  var y = [for (final v in x) v - m];
  for (var pass = 0; pass < 2; pass++) {
    y = _biquad(_biquad(y, lo, fs, high: true), hi, fs, high: false).reversed.toList();
  }
  return y;
}

typedef Spectrum = ({Signal f, Signal p});

Spectrum spectrum(Signal x, double fs, double lo, double hi, double step) {
  final n = x.length;
  final m = _mean(x);
  final w = List.generate(n, (i) => (x[i] - m) * (0.5 - 0.5 * cos(2 * pi * i / (n - 1))));
  final f = <double>[];
  final p = <double>[];
  for (var fr = lo; fr <= hi + 1e-9; fr += step) {
    var re = 0.0, im = 0.0;
    for (var i = 0; i < n; i++) {
      final a = 2 * pi * fr * i / fs;
      re += w[i] * cos(a);
      im += w[i] * sin(a);
    }
    f.add(fr);
    p.add(re * re + im * im);
  }
  return (f: f, p: p);
}

double _peakOf(Spectrum s, [double max = double.infinity]) {
  var k = 0;
  for (var i = 1; i < s.p.length; i++) {
    if (s.f[i] <= max && s.p[i] > s.p[k]) k = i;
  }
  return s.f[k];
}

/// Heart rate (bpm) and in-band signal-to-noise ratio (dB).
({double bpm, double snrDb}) heartRate(Signal pulse, double fs) {
  final s = spectrum(pulse, fs, 0.7, 4, 0.01);
  final f0 = _peakOf(s, 3);
  var sig = 0.0, noise = 0.0;
  for (var i = 0; i < s.f.length; i++) {
    final near = (s.f[i] - f0).abs() <= 0.12 || (s.f[i] - 2 * f0).abs() <= 0.12;
    near ? sig += s.p[i] : noise += s.p[i];
  }
  return (bpm: f0 * 60, snrDb: 10 * log(sig / (noise == 0 ? 1e-12 : noise)) / ln10);
}

typedef Beats = ({Signal t, Signal height});

/// Beat times (s) and pulse heights, with sub-sample peak interpolation.
Beats beats(Signal pulse, double fs, double hrHz) {
  final y = bandpass(pulse, 0.6 * hrHz, 2.2 * hrHz, fs);
  final gap = 0.6 / hrHz * fs;
  final peaks = <({double i, double a})>[];
  for (var i = 1; i < y.length - 1; i++) {
    if (!(y[i] > 0 && y[i] > y[i - 1] && y[i] >= y[i + 1])) continue;
    final d = (y[i - 1] - y[i + 1]) / (2 * (y[i - 1] - 2 * y[i] + y[i + 1]));
    final pk = (i: i + d, a: y[i]);
    if (peaks.isNotEmpty && pk.i - peaks.last.i < gap) {
      if (pk.a > peaks.last.a) peaks.last = pk;
    } else {
      peaks.add(pk);
    }
  }
  // Drop the edges, where the filter has not settled.
  final ok = peaks.where((p) => p.i > fs && p.i < y.length - fs);
  return (t: [for (final p in ok) p.i / fs], height: [for (final p in ok) p.a]);
}

/// Beat-interval error (ms) caused by camera noise, from how far apart two face regions
/// time the same beats. Noise inflates HRV, so this decides whether HRV can be shown.
double ibiError(Signal ta, Signal tb, double hrHz) {
  final d = <double>[];
  var j = 0;
  for (final v in ta) {
    while (j < tb.length - 1 && (tb[j + 1] - v).abs() <= (tb[j] - v).abs()) {
      j++;
    }
    if (tb.isNotEmpty && (tb[j] - v).abs() < 0.4 / hrHz) d.add((tb[j] - v) * 1000);
  }
  if (d.length < 0.85 * max(ta.length, tb.length) || d.length < 20) return double.infinity;
  // Averaging two regions halves the difference; an interval has two noisy ends.
  return _std(d) / 2 * sqrt2;
}

class Hrv {
  const Hrv({required this.sdnn, required this.rmssd, required this.stressIndex, required this.beatYield});

  final double sdnn;
  final double rmssd;

  /// Baevsky stress index.
  final double stressIndex;

  /// Share of beat intervals that look physiological.
  final double beatYield;

  /// Prototype cut-offs, not clinically validated.
  String get stressLevel => switch (stressIndex) {
    < 50 => 'Low',
    < 150 => 'Normal',
    < 300 => 'Mild',
    < 600 => 'High',
    _ => 'Very high',
  };
}

/// Time-domain HRV and Baevsky stress index from beat times.
Hrv? hrv(Signal t) {
  final all = [for (var i = 1; i < t.length; i++) (t[i] - t[i - 1]) * 1000];
  if (all.length < 20) return null;
  final m = _median(all);
  final good = [for (final v in all) (v - m).abs() <= 0.3 * m];
  final ibi = [
    for (var i = 0; i < all.length; i++)
      if (good[i]) all[i],
  ];
  final squares = [
    for (var i = 1; i < all.length; i++)
      if (good[i] && good[i - 1]) (all[i] - all[i - 1]) * (all[i] - all[i - 1]),
  ];
  if (ibi.length < 20 || squares.isEmpty) return null;

  // Baevsky: SI = AMo / (2 * Mo * MxDMn), 50 ms histogram bins, Mo and MxDMn in seconds.
  final bins = <int, int>{};
  for (final v in ibi) {
    bins.update((v / 50).floor(), (c) => c + 1, ifAbsent: () => 1);
  }
  final mode = bins.entries.reduce((a, b) => b.value > a.value ? b : a);
  final range = max((ibi.reduce(max) - ibi.reduce(min)) / 1000, 0.01);
  return Hrv(
    sdnn: _std(ibi),
    rmssd: sqrt(_mean(squares)),
    stressIndex: mode.value / ibi.length * 100 / (2 * ((mode.key * 50 + 25) / 1000) * range),
    beatYield: ibi.length / all.length,
  );
}

/// Breathing rate per minute: beat timing, pulse height and head motion each give an estimate.
/// Reported only if two clear estimates agree; otherwise null.
double? respiration(Beats b, Signal motionT, Signal motionY) {
  const fs = 4.0;
  final sources = <(Signal, Signal)>[
    (b.t.skip(1).toList(), [for (var i = 1; i < b.t.length; i++) b.t[i] - b.t[i - 1]]),
    (b.t, b.height),
    (motionT, motionY),
  ];
  final est = <({double rate, double w})>[];
  for (final (t, x) in sources) {
    if (t.length < 20) continue;
    final s = spectrum(bandpass(resample(t, x, fs), 0.12, 0.6, fs), fs, 0.13, 0.5, 0.005);
    final f0 = _peakOf(s);
    if (f0 <= 0.131 || f0 >= 0.499) continue; // band edge: drift, not a peak
    var total = 0.0, near = 0.0;
    for (var i = 0; i < s.f.length; i++) {
      total += s.p[i];
      if ((s.f[i] - f0).abs() <= 0.03) near += s.p[i];
    }
    if (total > 0 && near / total >= Limits.minRespPeakShare) est.add((rate: f0 * 60, w: near / total));
  }
  ({double rate, double w})? best;
  for (var i = 0; i < est.length; i++) {
    for (var j = i + 1; j < est.length; j++) {
      final w = est[i].w + est[j].w;
      if ((est[i].rate - est[j].rate).abs() <= Limits.maxRespDiffPerMin && (best == null || w > best.w)) {
        best = (rate: (est[i].rate * est[i].w + est[j].rate * est[j].w) / w, w: w);
      }
    }
  }
  return best?.rate;
}
