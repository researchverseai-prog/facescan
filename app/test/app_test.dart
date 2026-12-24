import 'dart:async';

import 'package:face_camera/face_camera.dart';
import 'package:facescan/report.dart';
import 'package:facescan/ui/home_page.dart';
import 'package:facescan/vitals/engine.dart';
import 'package:facescan/vitals/scan_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'synthetic.dart';

class FakeCamera implements FaceCamera {
  final _out = StreamController<FaceFrame>.broadcast(sync: true);
  final log = <String>[];
  PlatformException? startError;
  Completer<void>? permission;

  @override
  Stream<FaceFrame> get frames => _out.stream;
  @override
  Future<void> start() async {
    log.add('start');
    await permission?.future;
    if (startError != null) throw startError!;
  }

  @override
  Future<void> stop() async => log.add('stop');
  @override
  Future<void> setLocked(bool locked) async => log.add('locked $locked');

  void play(List<FaceSample> samples) {
    for (final s in samples) {
      _out.add(
        FaceFrame(
          t: s.t,
          face: Face(forehead: s.forehead, cheeks: s.cheeks, x: 0.5, y: s.y, width: 0.5, clipped: 0),
        ),
      );
    }
  }
}

void main() {
  late FakeCamera camera;

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    camera = FakeCamera();
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          createController: () => ScanController(camera: camera, analyse: (s) async => const PosEngine().analyse(s)),
        ),
      ),
    );
  }

  Future<void> startScan(WidgetTester tester) async {
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(find.text('Start scan'));
    await tester.pumpAndSettle();
  }

  testWidgets('needs consent before scanning', (tester) async {
    await open(tester);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
  });

  testWidgets('scans, shows results and accepts cuff readings', (tester) async {
    await open(tester);
    await startScan(tester);
    camera.play(face(bpm: 74, resp: 18, noise: 0.0002, seconds: 70));
    await tester.pumpAndSettle();
    expect(find.text('74 beats/min'), findsOneWidget);
    expect(find.text('18 breaths/min'), findsOneWidget);
    expect(camera.log, ['start', 'locked true', 'stop']);

    await tester.scrollUntilVisible(find.text('Share PDF report'), 200, scrollable: find.byType(Scrollable).first);
    await tester.enterText(find.widgetWithText(TextField, 'Systolic'), '124');
    await tester.enterText(find.widgetWithText(TextField, 'Diastolic'), '79');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('124/79 mmHg'), -100, scrollable: find.byType(Scrollable).first);
    expect(find.text('Cuff (entered)'), findsOneWidget);
  });

  testWidgets('a scan without a pulse is refused', (tester) async {
    await open(tester);
    await startScan(tester);
    camera.play(face(amp: 0, noise: 0.004, seconds: 70));
    await tester.pumpAndSettle();
    expect(find.textContaining('too weak or unsteady'), findsOneWidget);
  });

  testWidgets('explains a refused permission', (tester) async {
    await open(tester);
    camera.startError = PlatformException(code: 'permission');
    await startScan(tester);
    expect(find.textContaining('permission was refused'), findsOneWidget);
  });

  testWidgets('cancel turns the camera off, even while permission is pending', (tester) async {
    await open(tester);
    camera.permission = Completer();
    await startScan(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    camera.permission!.complete();
    await tester.pumpAndSettle();
    expect(camera.log.last, 'stop');
    expect(find.text('Start scan'), findsOneWidget);
  });

  testWidgets('gives up when the camera goes silent', (tester) async {
    await open(tester);
    await startScan(tester);
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.textContaining('sent no pictures'), findsOneWidget);
    expect(camera.log.last, 'stop');
  });

  testWidgets('builds a PDF, including for a Devanagari name', (tester) async {
    final v = const PosEngine().analyse(face()) as Vitals;
    for (final name in ['Test User', 'आशुतोष', '']) {
      final bytes = await tester.runAsync(
        () => buildPdf(
          name: name,
          when: DateTime(2026, 12, 24, 14, 5),
          vitals: v,
          engineVersion: 'test',
          readings: const DeviceReadings(systolic: 124, diastolic: 79, spo2: 98),
        ),
      );
      expect(String.fromCharCodes(bytes!.take(5)), '%PDF-');
    }
  });
}
