import test from 'node:test';
import assert from 'node:assert/strict';
import { analyse, hrv, resample, stressLevel } from '../js/dsp.js';

function rng(seed) {
  let s = seed;
  const u = () => {
    s = (s + 0x6d2b79f5) | 0;
    let t = Math.imul(s ^ (s >>> 15), 1 | s);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  return { u, n: () => Math.sqrt(-2 * Math.log(u() + 1e-12)) * Math.cos(2 * Math.PI * u()) };
}

// Synthetic face: irregular ~30 fps, pulse in RGB, breathing in beat timing/height/head motion,
// plus slow lighting drift common to all channels.
function face({ bpm = 72, resp = 15, rsaMs = 40, breath = 1, amp = 0.006, noise = 0.001, seconds = 60, fps = 30, seed = 1 }) {
  const { u, n } = rng(seed);
  const fr = resp / 60;
  const beatsT = [0];
  while (beatsT.at(-1) < seconds + 2) {
    const t = beatsT.at(-1);
    beatsT.push(t + 60 / bpm + (rsaMs / 1000) * Math.sin(2 * Math.PI * fr * t));
  }
  const out = [];
  let k = 0;
  for (let i = 0; i < seconds * fps; i++) {
    const t = i / fps + (u() - 0.5) * 0.008 + 0.01;
    while (beatsT[k + 1] < t) k++;
    const ph = (2 * Math.PI * (t - beatsT[k])) / (beatsT[k + 1] - beatsT[k]);
    const br = Math.sin(2 * Math.PI * fr * t);
    const p = amp * (1 + 0.2 * breath * br) * (Math.cos(ph) + 0.3 * Math.cos(2 * ph));
    const light = 1 + 0.03 * Math.sin(2 * Math.PI * 0.05 * t);
    out.push({
      t,
      ...Object.fromEntries(['a', 'b'].map((region) => [region, [
        170 * light * (1 - 0.33 * p + noise * n()),
        120 * light * (1 - 0.77 * p + noise * n()),
        100 * light * (1 - 0.53 * p + noise * n()),
      ]])),
      y: 0.5 + 0.002 * breath * br + 0.0005 * n(),
    });
  }
  return { samples: out, ibi: beatsT.slice(1).map((v, i) => v - beatsT[i]) };
}

for (const [bpm, resp] of [[50, 10], [74, 18], [100, 15], [140, 24]]) {
  test(`recovers ${bpm} bpm and ${resp} breaths/min`, () => {
    const res = analyse(face({ bpm, resp, rsaMs: bpm > 90 ? 12 : 40 }).samples);
    assert.ok(res.ok, res.reason);
    assert.ok(Math.abs(res.hr - bpm) <= 2, `hr ${res.hr}`);
    assert.ok(res.resp !== null && Math.abs(res.resp - resp) <= 1.5, `resp ${res.resp}`);
  });
}

const trueSdnn = (ibi) => {
  const m = ibi.reduce((a, b) => a + b) / ibi.length;
  return 1000 * Math.sqrt(ibi.reduce((a, b) => a + (b - m) ** 2, 0) / ibi.length);
};

test('HRV is close to the truth on a clean signal', () => {
  for (const rsaMs of [30, 60, 90]) {
    const { samples, ibi } = face({ bpm: 70, rsaMs, noise: 0.0002 });
    const res = analyse(samples);
    assert.ok(res.hrv, `withheld, error ${res.ibiErrorMs}`);
    // Known bias: smoothing makes SDNN read about 15-20 % low.
    const ratio = res.hrv.sdnn / trueSdnn(ibi);
    assert.ok(ratio > 0.75 && ratio < 1.15, `ratio ${ratio}`);
  }
});

test('HRV is withheld rather than inflated as noise rises', () => {
  for (const noise of [0.0003, 0.0006, 0.001, 0.0015, 0.002]) {
    for (let seed = 1; seed <= 8; seed++) {
      const { samples, ibi } = face({ bpm: 70, rsaMs: 30, noise, seed });
      const { hrv: h } = analyse(samples);
      if (h) assert.ok(h.sdnn - trueSdnn(ibi) <= 15, `noise ${noise}: ${h.sdnn} vs ${trueSdnn(ibi)}`);
    }
  }
});

test('never invents a heart rate from noise', () => {
  const accepted = [];
  for (let seed = 1; seed <= 60; seed++) {
    if (analyse(face({ amp: 0, noise: 0.004, seed }).samples).ok) accepted.push(seed);
  }
  assert.deepEqual(accepted, []);
});

test('withholds breathing rate when there is no breathing signal', () => {
  let shown = 0;
  for (let seed = 1; seed <= 60; seed++) {
    if (analyse(face({ rsaMs: 0, breath: 0, seed }).samples).resp !== null) shown++;
  }
  assert.ok(shown <= 2, `shown ${shown}/60`);
});

test('rejects short, slow and interrupted scans', () => {
  assert.match(analyse(face({ seconds: 20 }).samples).reason, /short/);
  assert.match(analyse(face({ fps: 10 }).samples).reason, /slowly/);
  assert.match(analyse(face({}).samples.filter((s) => s.t < 20 || s.t > 22)).reason, /interrupted/);
  assert.equal(analyse([]).ok, false);
});

test('Baevsky index matches a hand calculation', () => {
  // 30 beats: 20 at 0.81 s and 10 at 0.91 s -> AMo 66.7 %, Mo 0.825 s, range 0.1 s -> SI 404
  const t = [0];
  for (let i = 0; i < 30; i++) t.push(t.at(-1) + (i % 3 === 2 ? 0.91 : 0.81));
  const h = hrv(t);
  assert.ok(Math.abs(h.stressIndex - 404) < 1, h.stressIndex);
  assert.equal(stressLevel(h.stressIndex), 'High');
});

test('resample keeps a straight line straight', () => {
  const y = resample([0, 0.3, 1], [0, 0.3, 1], 10);
  y.forEach((v, i) => assert.ok(Math.abs(v - i / 10) < 1e-9));
});
