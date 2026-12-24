import 'package:face_camera/face_camera.dart';
import 'package:facescan/vitals/scan_session.dart';
import 'package:flutter_test/flutter_test.dart';

FaceFrame good(double t, {double light = 150, double width = 0.5, double x = 0.5, double clipped = 0}) => FaceFrame(
  t: t,
  face: Face(
    forehead: [light, light * 0.7, light * 0.6],
    cheeks: [light, light * 0.7, light * 0.6],
    x: x,
    y: 0.5,
    width: width,
    clipped: clipped,
  ),
);

void main() {
  /// Feeds frames at 30 fps over [from, to).
  void run(ScanSession s, double from, double to, [FaceFrame Function(double t) make = good]) {
    for (var i = (from * 30).round(); i < (to * 30).round(); i++) {
      s.add(make(i / 30));
    }
  }

  test('waits, locks the camera, settles, then records 60 s', () {
    final s = ScanSession();
    run(s, 0, 1.4);
    expect(s.locked, isFalse);
    run(s, 1.4, 1.8);
    expect(s.locked, isTrue);
    expect(s.samples, isEmpty);
    run(s, 1.8, 61);
    expect(s.done, isFalse);
    run(s, 61, 64);
    expect(s.done, isTrue);
    expect(s.restarted, isFalse);
  });

  test('a blink-length loss is tolerated', () {
    final s = ScanSession();
    run(s, 0, 10);
    run(s, 10, 10.3, (t) => FaceFrame(t: t));
    run(s, 10.3, 20);
    expect(s.restarted, isFalse);
    expect(s.progress, greaterThan(15));
  });

  test('a longer loss restarts at once and unlocks the camera', () {
    final s = ScanSession();
    run(s, 0, 10);
    run(s, 10, 11, (t) => FaceFrame(t: t));
    expect(s.restarted, isTrue);
    expect(s.locked, isFalse);
    expect(s.progress, 0);
    expect(s.hint, contains('oval'));
  });

  test('a camera stall restarts the scan', () {
    final s = ScanSession();
    run(s, 0, 10);
    run(s, 12, 13);
    expect(s.restarted, isTrue);
    expect(s.samples, isEmpty);
  });

  test('coaches on distance, light and movement', () {
    String hint(FaceFrame f) => (ScanSession()..add(f)).hint;
    expect(hint(good(0, width: 0.1)), 'Move closer');
    expect(hint(good(0, width: 0.95)), 'Move back a little');
    expect(hint(good(0, light: 30)), contains('Too dark'));
    expect(hint(good(0, clipped: 0.5)), contains('Too bright'));
    final s = ScanSession()..add(good(0));
    s.add(good(0.03, x: 0.6));
    expect(s.hint, 'Keep still');
  });
}
