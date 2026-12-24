# Face scan prototype

A phone-browser app that estimates heart rate, breathing rate, HRV and stress from a 60-second face
video, and produces a PDF report. Blood pressure and SpO2 are typed in from a real cuff and oximeter.

**Wellness prototype. Not a medical device, and not clinically validated.**

The native Android and iOS app is in [`app/`](app/README.md). This folder holds the web version.

## Run

- Phone: serve this folder over **https** (for example GitHub Pages). Phone browsers block the camera on plain http.
- Computer: `npm start`, then open http://localhost:8080
- Tests: `npm test` (needs Node 20+; nothing to install)

## How it works

| File | Role |
|---|---|
| `js/app.js` | Camera, MediaPipe face tracking, forehead and cheek colour, coaching messages |
| `js/dsp.js` | POS pulse extraction, heart rate, HRV, Baevsky stress index, breathing, quality gates |
| `js/report.js` | Result rows and PDF |

A value is shown only when the signal supports it:

- **Heart rate:** needs enough signal-to-noise, and both halves of the scan must agree.
- **HRV and stress:** the forehead and cheeks must time the same beats closely. Camera noise otherwise *inflates* HRV.
- **Breathing:** two of three sources (beat timing, pulse height, head motion) must agree.

## Known limits

- Tested on synthetic signals and a simulated camera, not against reference devices.
- HRV (SDNN) reads about 15-20 % low on synthetic signals. A 60-second scan is short for HRV.
- Stress cut-offs are placeholders, not clinically validated.

## Privacy

Video and results never leave the device. The app downloads its libraries and face model from jsDelivr
and Google. MediaPipe also tries to send usage logs to Google; the Content-Security-Policy in
`index.html` blocks that, so keep it. A native build needs its own way of blocking them.

## Third-party components

MediaPipe Tasks Vision 1.5.0 (Apache-2.0), jsPDF 4.2.1 (MIT).
