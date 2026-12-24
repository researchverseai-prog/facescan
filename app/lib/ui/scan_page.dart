import 'dart:async';

import 'package:face_camera/face_camera.dart';
import 'package:material_ui/material_ui.dart';

import '../vitals/engine.dart';
import '../vitals/scan_controller.dart';
import '../vitals/scan_session.dart';

typedef ScanOutcome = ({Vitals? vitals, String error});

/// Pops with a [ScanOutcome], or null if the user cancels.
class ScanPage extends StatefulWidget {
  const ScanPage({super.key, required this.createController});

  final ScanController Function() createController;

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  late final ScanController _scan = widget.createController()..addListener(_onChange);
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onHide: () => _scan.fail('The scan stopped because you left the app.'),
  );
  bool _popped = false;

  @override
  void initState() {
    super.initState();
    _lifecycle; // starts listening
    unawaited(_scan.start());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _scan.dispose();
    super.dispose();
  }

  void _onChange() {
    if (_popped || !mounted) return;
    if (_scan.status == ScanStatus.done || _scan.status == ScanStatus.failed) {
      _popped = true;
      Navigator.of(context).pop<ScanOutcome>((vitals: _scan.vitals, error: _scan.error));
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = _scan.session;
    final left = (ScanSession.scanSeconds - session.progress).ceil();
    final hint = switch (_scan.status) {
      ScanStatus.starting => 'Starting the camera…',
      ScanStatus.scanning => session.hint,
      _ => 'Working out your results…',
    };
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 3 / 4,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: const Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(color: Colors.black, child: FaceCameraPreview()),
                          CustomPaint(painter: _OvalPainter()),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Semantics(
                liveRegion: true,
                child: Text(hint, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: session.progress / ScanSession.scanSeconds,
                minHeight: 8,
                semanticsLabel: 'Scan progress',
              ),
              const SizedBox(height: 8),
              Text('$left s left'),
              Text(session.restarted ? 'The scan was interrupted, so the timer restarted.' : ''),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
            ],
          ),
        ),
      ),
    );
  }
}

class _OvalPainter extends CustomPainter {
  const _OvalPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final oval = Rect.fromLTRB(size.width * .18, size.height * .12, size.width * .82, size.height * .82);
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), Path()..addOval(oval)),
      Paint()..color = const Color(0x66000000),
    );
    canvas.drawOval(
      oval,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(_OvalPainter old) => false;
}
