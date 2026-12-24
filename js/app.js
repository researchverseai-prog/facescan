import { FaceLandmarker, FilesetResolver } from 'https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@1.5.0/vision_bundle.mjs';
import { LIMITS, analyse } from './dsp.js';
import { DISCLAIMER, buildPdf, rows } from './report.js';

const WASM = 'https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@1.5.0/wasm';
const MODEL = 'https://storage.googleapis.com/mediapipe-models/face_landmarker/face_landmarker/float16/1/face_landmarker.task';
const SCAN_SECONDS = 60;
const TRACK_EVERY = 3; // locate the face every 3rd frame; colour is still read on every frame
const WIDTH = 320; // analysis width: averaging needs few pixels

// Skin patches as MediaPipe face-mesh indices: forehead, and both cheeks.
const FOREHEAD = [[109, 10, 338, 337, 151, 108]];
const CHEEKS = [[117, 118, 101, 205, 187, 123], [346, 347, 330, 425, 411, 352]];

const $ = (id) => document.getElementById(id);
const video = $('video');
const canvas = document.createElement('canvas');
const ctx = canvas.getContext('2d', { willReadFrequently: true });
let landmarker;
let scan = null;
let last = null;

const show = (id) => ['start', 'scan', 'result'].forEach((s) => ($(s).hidden = s !== id));
$('disclaimer').textContent = DISCLAIMER;

async function loadModel() {
  const files = await FilesetResolver.forVisionTasks(WASM);
  const make = (delegate) => FaceLandmarker.createFromOptions(files, {
    baseOptions: { modelAssetPath: MODEL, delegate }, runningMode: 'VIDEO', numFaces: 1,
  });
  return make('GPU').catch(() => make('CPU'));
}

function patchMean(img, polys, pts) {
  const sum = [0, 0, 0];
  let n = 0;
  let clipped = 0;
  for (const poly of polys) {
    const p = poly.map((i) => [pts[i].x * img.width, pts[i].y * img.height]);
    const xs = p.map((q) => q[0]);
    const ys = p.map((q) => q[1]);
    const y1 = Math.min(img.height - 1, Math.floor(Math.max(...ys)));
    const x1 = Math.min(img.width - 1, Math.floor(Math.max(...xs)));
    for (let y = Math.max(0, Math.ceil(Math.min(...ys))); y <= y1; y++) {
      for (let x = Math.max(0, Math.ceil(Math.min(...xs))); x <= x1; x++) {
        let inside = false;
        for (let i = 0, j = p.length - 1; i < p.length; j = i++) {
          if (p[i][1] > y !== p[j][1] > y && x < ((p[j][0] - p[i][0]) * (y - p[i][1])) / (p[j][1] - p[i][1]) + p[i][0]) inside = !inside;
        }
        if (!inside) continue;
        const k = 4 * (y * img.width + x);
        for (let c = 0; c < 3; c++) sum[c] += img.data[k + c];
        if (img.data[k] > 250) clipped++;
        n++;
      }
    }
  }
  return n < 30 ? null : { rgb: sum.map((v) => v / n), clipped: clipped / n };
}

/** Coaching message for the current frame, or '' when it is usable. */
function problem(pts, a, b, prev) {
  if (!pts || !a || !b) return 'Place your face in the oval';
  const width = Math.abs(pts[454].x - pts[234].x);
  if (width < 0.25) return 'Move closer';
  if (width > 0.85) return 'Move back a little';
  const light = (Math.max(...a.rgb) + Math.max(...b.rgb)) / 2;
  if (light < 60) return 'Too dark. Face a window or lamp';
  if (Math.max(a.clipped, b.clipped) > 0.2) return 'Too bright. Avoid direct light';
  if (prev && Math.hypot(pts[1].x - prev.x, pts[1].y - prev.y) > 0.03) return 'Keep still';
  return '';
}

function onFrame(now, meta) {
  const s = scan;
  if (!s) return;
  s.handle = video.requestVideoFrameCallback(onFrame);
  const t = (meta.captureTime ?? now) / 1000;
  if (s.lastT !== undefined && t <= s.lastT) return;
  s.lastT = t;

  ctx.drawImage(video, 0, 0, canvas.width, canvas.height);
  const tracked = s.frame++ % TRACK_EVERY === 0;
  if (tracked) s.pts = landmarker.detectForVideo(canvas, now).faceLandmarks[0];
  const { pts } = s;
  const img = ctx.getImageData(0, 0, canvas.width, canvas.height);
  const a = pts && patchMean(img, FOREHEAD, pts);
  const b = pts && patchMean(img, CHEEKS, pts);
  const issue = problem(pts, a, b, s.prev);
  if (tracked) s.prev = pts && { x: pts[1].x, y: pts[1].y };
  if (s.samples.length && t - s.samples.at(-1).t > LIMITS.maxGapSeconds) {
    s.samples = [];
    $('note').textContent = 'The scan was interrupted, so the timer restarted.';
  }

  if (issue) {
    $('hint').textContent = issue;
  } else {
    $('hint').textContent = 'Hold still and breathe normally';
    s.samples.push({ t, a: a.rgb, b: b.rgb, y: pts[1].y });
  }
  const done = s.samples.length ? t - s.samples[0].t : 0;
  $('bar').value = done;
  $('left').textContent = `${Math.max(0, Math.ceil(SCAN_SECONDS - done))} s left`;
  if (done >= SCAN_SECONDS) finish();
}

function stopCamera() {
  if (scan?.handle) video.cancelVideoFrameCallback(scan.handle);
  scan = null;
  video.srcObject?.getTracks().forEach((tr) => tr.stop());
  video.srcObject = null;
}

function fail(message) {
  stopCamera();
  $('error').textContent = message;
  $('go').disabled = !$('consent').checked;
  $('go').textContent = 'Start scan';
  show('start');
}

async function start() {
  $('error').textContent = '';
  if (!navigator.mediaDevices?.getUserMedia) return fail('The camera needs a secure (https) page.');
  if (!('requestVideoFrameCallback' in HTMLVideoElement.prototype)) return fail('Please update your browser to run the scan.');
  $('go').disabled = true;
  $('go').textContent = 'Loading…';
  try {
    video.srcObject = await navigator.mediaDevices.getUserMedia({
      audio: false,
      video: { facingMode: 'user', width: { ideal: 640 }, height: { ideal: 480 }, frameRate: { ideal: 30 } },
    });
    await video.play();
  } catch (e) {
    return fail(e.name === 'NotAllowedError' ? 'Camera permission was refused. Allow it in your browser settings.' : `Camera could not start: ${e.message}`);
  }
  try {
    landmarker ??= await loadModel();
  } catch {
    return fail('The face model could not be downloaded. Check your connection and try again.');
  }
  canvas.width = WIDTH;
  canvas.height = Math.round((WIDTH * video.videoHeight) / video.videoWidth);
  $('bar').max = SCAN_SECONDS;
  $('go').disabled = false;
  $('go').textContent = 'Start scan';
  scan = { samples: [], frame: 0 };
  $('note').textContent = '';
  show('scan');
  scan.handle = video.requestVideoFrameCallback(onFrame);
}

function finish() {
  const { samples } = scan;
  stopCamera();
  const res = analyse(samples);
  if (!res.ok) return fail(res.reason);
  last = { res, when: new Date() };
  render();
  show('result');
}

const num = (id) => {
  const el = $(id);
  return el.value && el.checkValidity() ? Number(el.value) : null;
};
const cuff = () => ({ sys: num('sys'), dia: num('dia'), spo2: num('spo2') });

function render() {
  $('rows').replaceChildren(...rows(last.res, cuff()).map((r) => {
    const li = document.createElement('li');
    for (const k of ['name', 'value', 'note', 'source']) {
      const el = document.createElement('span');
      el.className = k;
      el.textContent = r[k];
      li.append(el);
    }
    return li;
  }));
}

$('consent').addEventListener('change', (e) => ($('go').disabled = !e.target.checked));
$('go').addEventListener('click', start);
$('cancel').addEventListener('click', () => fail(''));
$('again').addEventListener('click', () => {
  ['sys', 'dia', 'spo2'].forEach((id) => ($(id).value = ''));
  start();
  show('start');
});
['sys', 'dia', 'spo2'].forEach((id) => $(id).addEventListener('input', render));
$('pdf').addEventListener('click', () => {
  if (!window.jspdf) return alert('The PDF tool did not load. Check your connection and reload the page.');
  buildPdf({ name: $('name').value.trim(), ...last, cuff: cuff() }).save('face-scan-report.pdf');
});
document.addEventListener('visibilitychange', () => {
  if (document.hidden && scan) fail('The scan stopped because the page was hidden.');
});
