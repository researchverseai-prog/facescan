import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart' show TextPainter, TextSpan, TextStyle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'vitals/engine.dart';

const disclaimer =
    'Wellness prototype. Not a medical device: it does not diagnose, treat, cure or prevent any medical '
    'condition. Accuracy has not been clinically validated. Consult a doctor about any health concern.';

/// Readings the user typed in from their own cuff and oximeter.
class DeviceReadings {
  const DeviceReadings({this.systolic, this.diastolic, this.spo2});
  final int? systolic;
  final int? diastolic;
  final int? spo2;
}

typedef ReportRow = ({String name, String value, String note, String source});

String _flag(int v, int lo, int hi) => v < lo ? 'Below range' : (v > hi ? 'Above range' : 'In range');

/// One row per vital, shared by the screen and the PDF.
List<ReportRow> reportRows(Vitals v, DeviceReadings d) {
  const none = 'Not measured';
  const weak = 'Signal not clear enough. Rescan in brighter light.';
  final hr = v.heartRate.round();
  final rr = v.breathingRate?.round();
  final h = v.hrv;
  return [
    (
      name: 'Heart rate',
      value: '$hr beats/min',
      note: '${_flag(hr, 60, 100)} (resting adult 60-100)',
      source: 'Camera',
    ),
    (
      name: 'Breathing rate',
      value: rr == null ? none : '$rr breaths/min',
      note: rr == null ? weak : '${_flag(rr, 12, 20)} (resting adult 12-20)',
      source: 'Camera',
    ),
    (
      name: 'Heart rate variability',
      value: h == null ? none : 'SDNN ${h.sdnn.round()} ms, RMSSD ${h.rmssd.round()} ms',
      note: h == null ? weak : 'Varies by age and person. Compare only with your own scans.',
      source: 'Camera',
    ),
    (
      name: 'Stress level',
      value: h == null ? none : h.stressLevel,
      note: h == null ? weak : 'Baevsky index ${h.stressIndex.round()}. Indicative only.',
      source: 'Camera',
    ),
    if (d.systolic != null && d.diastolic != null)
      (
        name: 'Blood pressure',
        value: '${d.systolic}/${d.diastolic} mmHg',
        note: 'Discuss repeated readings of 130/80 or above, or low readings with symptoms, with a doctor.',
        source: 'Cuff (entered)',
      ),
    if (d.spo2 != null)
      (
        name: 'Oxygen saturation',
        value: '${d.spo2}%',
        note: 'Typical healthy adult: 95% or above',
        source: 'Oximeter (entered)',
      ),
  ];
}

/// The built-in PDF font covers only basic Latin, so other scripts (such as Devanagari)
/// are drawn with the phone's own fonts and placed as a picture.
Future<pw.Widget> _nameLine(String name) async {
  const size = 11.0;
  final text = 'Name: ${name.isEmpty ? 'Not given' : name}';
  if (text.codeUnits.every((c) => c >= 32 && c < 127)) return pw.Text(text, style: const pw.TextStyle(fontSize: size));
  const scale = 4.0;
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: const TextStyle(fontSize: size * scale, color: ui.Color(0xff000000)),
    ),
    textDirection: ui.TextDirection.ltr,
  )..layout(maxWidth: 500 * scale);
  final recorder = ui.PictureRecorder();
  painter.paint(ui.Canvas(recorder), ui.Offset.zero);
  final image = await recorder.endRecording().toImage(painter.width.ceil(), painter.height.ceil());
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  final line = pw.Image(pw.MemoryImage(png!.buffer.asUint8List()), width: painter.width / scale);
  image.dispose();
  painter.dispose();
  return line;
}

Future<Uint8List> buildPdf({
  required String name,
  required DateTime when,
  required Vitals vitals,
  required DeviceReadings readings,
  required String engineVersion,
}) async {
  String two(int v) => '$v'.padLeft(2, '0');
  const brand = PdfColor.fromInt(0xff0f5c5c);
  const small = pw.TextStyle(fontSize: 9, color: PdfColors.grey700);
  final nameLine = await _nameLine(name);
  final doc = pw.Document(title: 'Face scan report');
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      build: (_) => [
        pw.Text('Face scan report', style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 14),
        nameLine,
        pw.SizedBox(height: 4),
        pw.Text(
          'Date: ${two(when.day)}-${two(when.month)}-${when.year}   Time: ${two(when.hour)}:${two(when.minute)}',
          style: const pw.TextStyle(fontSize: 11),
        ),
        pw.SizedBox(height: 16),
        pw.TableHelper.fromTextArray(
          headers: ['Parameter', 'Observed value', 'Reference / note', 'Source'],
          data: [
            for (final r in reportRows(vitals, readings)) [r.name, r.value, r.note, r.source],
          ],
          border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: PdfColors.grey300)),
          headerStyle: pw.TextStyle(fontSize: 10, color: PdfColors.white, fontWeight: pw.FontWeight.bold),
          headerDecoration: const pw.BoxDecoration(color: brand),
          headerAlignment: pw.Alignment.centerLeft,
          cellStyle: const pw.TextStyle(fontSize: 10),
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 7),
          columnWidths: const {
            0: pw.FlexColumnWidth(4),
            1: pw.FlexColumnWidth(4.4),
            2: pw.FlexColumnWidth(6),
            3: pw.FlexColumnWidth(3),
          },
        ),
        pw.SizedBox(height: 14),
        pw.Text(
          'Scan: ${vitals.seconds.round()} s at ${vitals.fps.round()} frames/s, '
          'signal-to-noise ${vitals.snrDb.toStringAsFixed(1)} dB, engine $engineVersion.',
          style: small,
        ),
        pw.SizedBox(height: 6),
        pw.Text(disclaimer, style: small),
      ],
    ),
  );
  return doc.save();
}
