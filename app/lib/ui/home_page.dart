import 'package:material_ui/material_ui.dart';

import '../report.dart';
import '../vitals/engine.dart';
import '../vitals/scan_controller.dart';
import 'result_page.dart';
import 'scan_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.createController = ScanController.new});

  final ScanController Function() createController;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _name = TextEditingController();
  bool _consent = false;
  String _error = '';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    FocusScope.of(context).unfocus();
    setState(() => _error = '');
    final navigator = Navigator.of(context);
    var again = true;
    while (again && mounted) {
      final outcome = await navigator.push<ScanOutcome>(
        MaterialPageRoute(builder: (_) => ScanPage(createController: widget.createController)),
      );
      again = false;
      if (!mounted) return;
      switch (outcome) {
        case null: // cancelled
          break;
        case (vitals: null, :final error):
          setState(() => _error = error);
        case (vitals: final Vitals vitals, error: _):
          again =
              await navigator.push<bool>(
                MaterialPageRoute(
                  builder: (_) => ResultPage(name: _name.text.trim(), vitals: vitals, when: DateTime.now()),
                ),
              ) ??
              false;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text('Check your heart rate with a face scan', style: theme.textTheme.headlineMedium),
            const SizedBox(height: 12),
            const Text(
              'Sit facing a window or lamp, rest the phone on something steady, and stay still for 60 seconds.',
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _name,
              maxLength: 60,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Name for the report (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _consent,
              onChanged: (v) => setState(() => _consent = v ?? false),
              title: const Text(
                'I agree to my camera being used to estimate my vitals. Video never leaves this phone, and results leave it only if I share the report.',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(onPressed: _consent ? _scan : null, child: const Text('Start scan')),
            if (_error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _error,
                    style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            const SizedBox(height: 32),
            Text(disclaimer, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
