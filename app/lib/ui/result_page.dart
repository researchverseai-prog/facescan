import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import '../report.dart';
import '../vitals/engine.dart';

/// Pops with true when the user wants another scan.
class ResultPage extends StatefulWidget {
  const ResultPage({super.key, required this.name, required this.vitals, required this.when});

  final String name;
  final Vitals vitals;
  final DateTime when;

  @override
  State<ResultPage> createState() => _ResultPageState();
}

class _ResultPageState extends State<ResultPage> {
  final _systolic = TextEditingController();
  final _diastolic = TextEditingController();
  final _spo2 = TextEditingController();
  bool _sharing = false;

  @override
  void dispose() {
    _systolic.dispose();
    _diastolic.dispose();
    _spo2.dispose();
    super.dispose();
  }

  static int? _read(TextEditingController c, int min, int max) {
    final v = int.tryParse(c.text);
    return v != null && v >= min && v <= max ? v : null;
  }

  DeviceReadings get _readings => DeviceReadings(
    systolic: _read(_systolic, 60, 260),
    diastolic: _read(_diastolic, 30, 160),
    spo2: _read(_spo2, 50, 100),
  );

  Future<void> _share() async {
    setState(() => _sharing = true);
    try {
      final bytes = await buildPdf(
        name: widget.name,
        when: widget.when,
        vitals: widget.vitals,
        readings: _readings,
        engineVersion: const PosEngine().version,
      );
      await Printing.sharePdf(bytes: bytes, filename: 'face-scan-report.pdf');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('The report could not be created.')));
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Widget _field(String label, TextEditingController c, int min, int max) => Expanded(
    child: TextField(
      controller: c,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        errorText: c.text.isNotEmpty && _read(c, min, max) == null ? '$min-$max' : null,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Your results')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            for (final r in reportRows(widget.vitals, _readings)) ...[
              MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(r.name)),
                        Text(r.source, style: text.bodySmall),
                      ],
                    ),
                    Text(r.value, style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                    Text(r.note, style: text.bodySmall),
                  ],
                ),
              ),
              const Divider(height: 24),
            ],
            Text('Add device readings (optional)', style: text.titleMedium),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _field('Systolic', _systolic, 60, 260),
                const SizedBox(width: 10),
                _field('Diastolic', _diastolic, 30, 160),
                const SizedBox(width: 10),
                _field('SpO₂ %', _spo2, 50, 100),
              ],
            ),
            const SizedBox(height: 20),
            FilledButton(onPressed: _sharing ? null : _share, child: const Text('Share PDF report')),
            const SizedBox(height: 10),
            OutlinedButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Scan again')),
            const SizedBox(height: 24),
            Text(
              'Scan quality: ${widget.vitals.fps.round()} frames/s, signal-to-noise ${widget.vitals.snrDb.toStringAsFixed(1)} dB',
              style: text.bodySmall,
            ),
            const SizedBox(height: 8),
            Text(disclaimer, style: text.bodySmall),
          ],
        ),
      ),
    );
  }
}
