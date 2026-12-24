export const DISCLAIMER =
  'Wellness prototype. Not a medical device: it does not diagnose, treat, cure or prevent any medical condition. ' +
  'Accuracy has not been clinically validated. Consult a doctor about any health concern.';

const flag = (v, lo, hi) => (v < lo ? 'Below range' : v > hi ? 'Above range' : 'In range');

/** One row per vital, shared by the screen and the PDF. */
export function rows(res, cuff) {
  const none = 'Not measured';
  const hr = Math.round(res.hr);
  const rr = res.resp && Math.round(res.resp);
  const weak = 'Signal not clear enough. Rescan in brighter light.';
  const out = [
    { name: 'Heart rate', value: `${hr} beats/min`, note: `${flag(hr, 60, 100)} (resting adult 60–100)`, source: 'Camera' },
    { name: 'Breathing rate', value: rr ? `${rr} breaths/min` : none, note: rr ? `${flag(rr, 12, 20)} (resting adult 12–20)` : weak, source: 'Camera' },
    {
      name: 'Heart rate variability',
      value: res.hrv ? `SDNN ${Math.round(res.hrv.sdnn)} ms, RMSSD ${Math.round(res.hrv.rmssd)} ms` : none,
      note: res.hrv ? 'Varies by age and person. Compare only with your own scans.' : weak,
      source: 'Camera',
    },
    {
      name: 'Stress level',
      value: res.hrv ? res.stress : none,
      note: res.hrv ? `Baevsky index ${Math.round(res.hrv.stressIndex)}. Indicative only.` : weak,
      source: 'Camera',
    },
  ];
  if (cuff.sys && cuff.dia) {
    out.push({
      name: 'Blood pressure',
      value: `${cuff.sys}/${cuff.dia} mmHg`,
      note: 'Discuss repeated readings of 130/80 or above, or low readings with symptoms, with a doctor.',
      source: 'Cuff (entered)',
    });
  }
  if (cuff.spo2) {
    out.push({ name: 'Oxygen saturation', value: `${cuff.spo2}%`, note: 'Typical healthy adult: 95% or above', source: 'Oximeter (entered)' });
  }
  return out;
}

export function buildPdf({ name, when, res, cuff }) {
  const doc = new window.jspdf.jsPDF({ unit: 'mm', format: 'a4' });
  const ascii = (s) => s.replace(/–/g, '-');
  const text = (s, x, y, size, style = 'normal', color = 40) =>
    doc.setFont('helvetica', style).setFontSize(size).setTextColor(color).text(s, x, y);
  text('Face scan report', 15, 22, 20, 'bold');
  text(doc.splitTextToSize(`Name: ${name || 'Not given'}`, 180), 15, 34, 11);
  text(`Date: ${when.toLocaleDateString('en-GB')}   Time: ${when.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })}`, 15, 46, 11);

  let y = 58;
  doc.setFillColor(15, 92, 92).rect(15, y - 6, 180, 9, 'F');
  text('Parameter', 18, y, 10, 'bold', 255);
  text('Observed value', 62, y, 10, 'bold', 255);
  text('Reference / note', 108, y, 10, 'bold', 255);
  text('Source', 168, y, 10, 'bold', 255);
  y += 10;
  for (const r of rows(res, cuff)) {
    const cells = [[r.name, 18, 41], [r.value, 62, 43], [ascii(r.note), 108, 57], [r.source, 168, 26]];
    const lines = cells.map(([s, , w]) => doc.setFontSize(10).splitTextToSize(s, w));
    cells.forEach(([, x], i) => text(lines[i], x, y, 10, i === 1 ? 'bold' : 'normal'));
    y += Math.max(...lines.map((l) => l.length)) * 4.6 + 4;
    doc.setDrawColor(215).line(15, y - 4, 195, y - 4);
    y += 3;
  }
  text(`Scan: ${Math.round(res.seconds)} s at ${Math.round(res.fps)} frames/s, signal-to-noise ${res.snrDb.toFixed(1)} dB.`, 15, y + 4, 9, 'normal', 90);
  text(doc.splitTextToSize(DISCLAIMER, 180), 15, y + 12, 9, 'normal', 90);
  return doc;
}
