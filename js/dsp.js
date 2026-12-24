// Pulse signal processing. No DOM or camera code here, so it can be tested in Node
// and ported to Swift/Kotlin. All rates are in Hz unless the name says otherwise.

const mean = (x) => x.reduce((a, b) => a + b, 0) / x.length;
const std = (x) => {
  const m = mean(x);
  return Math.sqrt(mean(x.map((v) => (v - m) ** 2)));
};
const median = (x) => {
  const s = [...x].sort((a, b) => a - b);
  const h = s.length >> 1;
  return s.length % 2 ? s[h] : (s[h - 1] + s[h]) / 2;
};

export const LIMITS = {
  minSeconds: 45,
  minFps: 15,
  maxGapSeconds: 0.5,
  minSnrDb: 0,
  maxIbiErrorMs: 15,
  maxHalfDiffBpm: 6,
  minBeatYield: 0.85,
  minRespPeakShare: 0.42,
  maxRespDiffPerMin: 1.5,
};

/** Linear interpolation of irregular samples (t in seconds) onto a uniform grid. */
export function resample(t, x, fs) {
  const n = Math.floor((t[t.length - 1] - t[0]) * fs) + 1;
  const out = new Array(n);
  let j = 0;
  for (let i = 0; i < n; i++) {
    const ti = t[0] + i / fs;
    while (j < t.length - 2 && t[j + 1] < ti) j++;
    const w = (ti - t[j]) / (t[j + 1] - t[j]);
    out[i] = x[j] + w * (x[j + 1] - x[j]);
  }
  return out;
}

/**
 * POS (Wang et al. 2017, "Algorithmic Principles of Remote PPG").
 * Sign is flipped so that peaks are systolic: more blood means darker skin, and the
 * sharp systolic peak times beats far better than the blunt trough.
 */
export function pos(r, g, b, fs) {
  const n = r.length;
  const l = Math.round(1.6 * fs);
  const h = new Array(n).fill(0);
  for (let s = 0; s + l <= n; s++) {
    const [rw, gw, bw] = [r, g, b].map((c) => {
      const w = c.slice(s, s + l);
      const m = mean(w);
      return w.map((v) => v / m);
    });
    const s1 = gw.map((v, i) => v - bw[i]);
    const s2 = gw.map((v, i) => v + bw[i] - 2 * rw[i]);
    const a = std(s1) / (std(s2) || 1e-12);
    const p = s1.map((v, i) => v + a * s2[i]);
    const m = mean(p);
    for (let i = 0; i < l; i++) h[s + i] -= p[i] - m;
  }
  return h;
}

function biquad(x, fc, fs, high) {
  const w = (2 * Math.PI * fc) / fs;
  const c = Math.cos(w);
  const alpha = Math.sin(w) / Math.SQRT2;
  const a0 = 1 + alpha;
  const b1 = (high ? -(1 + c) : 1 - c) / a0;
  const b0 = Math.abs(b1) / 2;
  const a1 = (-2 * c) / a0;
  const a2 = (1 - alpha) / a0;
  let x1 = 0, x2 = 0, y1 = 0, y2 = 0;
  return x.map((v) => {
    const y = b0 * v + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2;
    x2 = x1; x1 = v; y2 = y1; y1 = y;
    return y;
  });
}

/** Zero-phase band-pass: forward then backward, so beat timing is not shifted. */
export function bandpass(x, lo, hi, fs) {
  const m = mean(x);
  let y = x.map((v) => v - m);
  for (let pass = 0; pass < 2; pass++) {
    y = biquad(biquad(y, lo, fs, true), hi, fs, false).reverse();
  }
  return y;
}

export function spectrum(x, fs, lo, hi, step) {
  const n = x.length;
  const m = mean(x);
  const w = x.map((v, i) => (v - m) * (0.5 - 0.5 * Math.cos((2 * Math.PI * i) / (n - 1))));
  const f = [];
  const p = [];
  for (let fr = lo; fr <= hi + 1e-9; fr += step) {
    let re = 0, im = 0;
    for (let i = 0; i < n; i++) {
      const a = (2 * Math.PI * fr * i) / fs;
      re += w[i] * Math.cos(a);
      im += w[i] * Math.sin(a);
    }
    f.push(fr);
    p.push(re * re + im * im);
  }
  return { f, p };
}

function peakOf({ f, p }, max = Infinity) {
  let k = 0;
  for (let i = 1; i < p.length; i++) if (f[i] <= max && p[i] > p[k]) k = i;
  return f[k];
}

/** Heart rate (bpm) and in-band signal-to-noise ratio (dB). */
export function heartRate(pulse, fs) {
  const s = spectrum(pulse, fs, 0.7, 4, 0.01);
  const f0 = peakOf(s, 3);
  let sig = 0, noise = 0;
  s.f.forEach((f, i) => {
    const near = Math.abs(f - f0) <= 0.12 || Math.abs(f - 2 * f0) <= 0.12;
    if (near) sig += s.p[i];
    else noise += s.p[i];
  });
  return { bpm: f0 * 60, snrDb: 10 * Math.log10(sig / (noise || 1e-12)) };
}

/** Beat times (s) and pulse heights, with sub-sample peak interpolation. */
export function beats(pulse, fs, hrHz) {
  const y = bandpass(pulse, 0.6 * hrHz, 2.2 * hrHz, fs);
  const gap = (0.6 / hrHz) * fs;
  const peaks = [];
  for (let i = 1; i < y.length - 1; i++) {
    if (!(y[i] > 0 && y[i] > y[i - 1] && y[i] >= y[i + 1])) continue;
    const d = (y[i - 1] - y[i + 1]) / (2 * (y[i - 1] - 2 * y[i] + y[i + 1]));
    const pk = { i: i + d, a: y[i] };
    const last = peaks[peaks.length - 1];
    if (last && pk.i - last.i < gap) {
      if (pk.a > last.a) peaks[peaks.length - 1] = pk;
    } else peaks.push(pk);
  }
  // Drop the edges, where the filter has not settled.
  const ok = peaks.filter((p) => p.i > fs && p.i < y.length - fs);
  return { t: ok.map((p) => p.i / fs), a: ok.map((p) => p.a) };
}

/**
 * Beat-interval error (ms) caused by camera noise, from how far apart two face regions
 * time the same beats. Noise inflates HRV, so this decides whether HRV can be shown.
 */
export function ibiError(ta, tb, hrHz) {
  const d = [];
  let j = 0;
  for (const v of ta) {
    while (j < tb.length - 1 && Math.abs(tb[j + 1] - v) <= Math.abs(tb[j] - v)) j++;
    if (tb.length && Math.abs(tb[j] - v) < 0.4 / hrHz) d.push((tb[j] - v) * 1000);
  }
  if (d.length < 0.85 * Math.max(ta.length, tb.length) || d.length < 20) return Infinity;
  // Averaging two regions halves the difference; an interval has two noisy ends.
  return (std(d) / 2) * Math.SQRT2;
}

/** Time-domain HRV and Baevsky stress index from beat times. */
export function hrv(t) {
  const all = t.slice(1).map((v, i) => (v - t[i]) * 1000);
  if (all.length < 20) return null;
  const m = median(all);
  const good = all.map((v) => Math.abs(v - m) <= 0.3 * m);
  const ibi = all.filter((_, i) => good[i]);
  const diffs = [];
  for (let i = 1; i < all.length; i++) if (good[i] && good[i - 1]) diffs.push(all[i] - all[i - 1]);
  if (ibi.length < 20 || !diffs.length) return null;

  // Baevsky: SI = AMo / (2 * Mo * MxDMn), 50 ms histogram bins, Mo and MxDMn in seconds.
  const bins = new Map();
  ibi.forEach((v) => {
    const k = Math.floor(v / 50);
    bins.set(k, (bins.get(k) || 0) + 1);
  });
  const [k, count] = [...bins].sort((a, b) => b[1] - a[1])[0];
  const range = Math.max((Math.max(...ibi) - Math.min(...ibi)) / 1000, 0.01);
  return {
    sdnn: std(ibi),
    rmssd: Math.sqrt(mean(diffs.map((d) => d * d))),
    stressIndex: ((count / ibi.length) * 100) / (2 * ((k * 50 + 25) / 1000) * range),
    beatYield: ibi.length / all.length,
  };
}

/** Prototype cut-offs, not clinically validated. */
export function stressLevel(si) {
  if (si < 50) return 'Low';
  if (si < 150) return 'Normal';
  if (si < 300) return 'Mild';
  if (si < 600) return 'High';
  return 'Very high';
}

/**
 * Breathing rate: beat timing, pulse height and head motion each give an estimate.
 * Reported only if two clear estimates agree; otherwise null.
 */
export function respiration(b, motionT, motionY) {
  const fs = 4;
  const sources = [
    [b.t.slice(1), b.t.slice(1).map((v, i) => v - b.t[i])],
    [b.t, b.a],
    [motionT, motionY],
  ];
  const est = [];
  for (const [t, x] of sources) {
    if (t.length < 20) continue;
    const y = bandpass(resample(t, x, fs), 0.12, 0.6, fs);
    const s = spectrum(y, fs, 0.13, 0.5, 0.005);
    const f0 = peakOf(s);
    if (f0 <= 0.131 || f0 >= 0.499) continue; // band edge: drift, not a peak
    const total = s.p.reduce((a, c) => a + c, 0);
    const near = s.p.reduce((a, c, i) => a + (Math.abs(s.f[i] - f0) <= 0.03 ? c : 0), 0);
    if (total > 0 && near / total >= LIMITS.minRespPeakShare) est.push({ rate: f0 * 60, w: near / total });
  }
  let best = null;
  for (let i = 0; i < est.length; i++) {
    for (let j = i + 1; j < est.length; j++) {
      const w = est[i].w + est[j].w;
      if (Math.abs(est[i].rate - est[j].rate) <= LIMITS.maxRespDiffPerMin && (!best || w > best.w)) {
        best = { rate: (est[i].rate * est[i].w + est[j].rate * est[j].w) / w, w };
      }
    }
  }
  return best && best.rate;
}

/**
 * samples: [{t (s), a: [r,g,b] forehead, b: [r,g,b] cheeks, y (vertical face position)}]
 * Returns {ok:false, reason} or {ok:true, hr, snrDb, hrv, stress, resp, fps, seconds}.
 * hrv, stress and resp are null when the signal does not support them.
 */
export function analyse(samples) {
  const fail = (reason) => ({ ok: false, reason });
  if (samples.length < 2) return fail('No face signal was recorded.');
  const t = samples.map((s) => s.t);
  const seconds = t[t.length - 1] - t[0];
  const fps = (samples.length - 1) / seconds;
  if (seconds < LIMITS.minSeconds) return fail('The scan was too short.');
  if (fps < LIMITS.minFps) return fail(`The camera ran too slowly (${fps.toFixed(0)} frames/s). Use brighter light and close other apps.`);
  if (t.some((v, i) => i && v - t[i - 1] > LIMITS.maxGapSeconds)) return fail('The scan was interrupted. Please keep still and rescan.');

  const fs = 30;
  const region = (pick) => pos(...[0, 1, 2].map((c) => resample(t, samples.map((s) => pick(s, c)), fs)), fs);
  const pulse = region((s, c) => (s.a[c] + s.b[c]) / 2);
  const hr = heartRate(pulse, fs);
  const mid = pulse.length >> 1;
  const halves = [pulse.slice(0, mid), pulse.slice(mid)].map((p) => heartRate(p, fs).bpm);
  if (hr.snrDb < LIMITS.minSnrDb || Math.abs(halves[0] - halves[1]) > LIMITS.maxHalfDiffBpm) {
    return fail('The pulse signal was too weak or unsteady. Face a window or lamp, keep still and rescan.');
  }

  const bt = beats(pulse, fs, hr.bpm / 60);
  const [fa, ck] = ['a', 'b'].map((k) => beats(region((s, c) => s[k][c]), fs, hr.bpm / 60).t);
  const ibiErrorMs = ibiError(fa, ck, hr.bpm / 60);
  let h = hrv(bt.t);
  if (h && (ibiErrorMs > LIMITS.maxIbiErrorMs || h.beatYield < LIMITS.minBeatYield)) h = null;
  return {
    ok: true,
    hr: hr.bpm,
    snrDb: hr.snrDb,
    ibiErrorMs,
    hrv: h,
    stress: h && stressLevel(h.stressIndex),
    resp: respiration(bt, t, samples.map((s) => s.y)),
    fps,
    seconds,
  };
}
