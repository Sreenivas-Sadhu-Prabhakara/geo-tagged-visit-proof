import 'package:flutter/material.dart';

import '../domain/proof_check.dart';
import '../domain/visit_book.dart';
import 'app_scope.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _firm;
  late final TextEditingController _tech;
  late final TextEditingController _prefix;
  late final TextEditingController _radius;
  late final TextEditingController _accuracy;
  late final TextEditingController _age;

  @override
  void initState() {
    super.initState();
    final s = VisitScope.read(context).book.settings;
    _firm = TextEditingController(text: s.firmName);
    _tech = TextEditingController(text: s.technician);
    _prefix = TextEditingController(text: s.reportPrefix);
    _radius = TextEditingController(text: '${s.rules.siteRadiusM}');
    _accuracy = TextEditingController(text: '${s.rules.maxAccuracyM}');
    _age = TextEditingController(text: '${s.rules.maxFixAge.inMinutes}');
  }

  @override
  void dispose() {
    for (final c in [_firm, _tech, _prefix, _radius, _accuracy, _age]) {
      c.dispose();
    }
    super.dispose();
  }

  String? Function(String?) _range(int lo, int hi) => (v) {
    final n = int.tryParse((v ?? '').trim());
    return n == null || n < lo || n > hi ? 'A whole number, $lo to $hi' : null;
  };

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final store = VisitScope.read(context);
    await store.updateSettings(
      store.book.settings.copyWith(
        firmName: _firm.text.trim(),
        technician: _tech.text.trim(),
        reportPrefix: sanitizePrefix(_prefix.text),
        rules: ProofRules(
          siteRadiusM: int.parse(_radius.text.trim()),
          maxAccuracyM: int.parse(_accuracy.text.trim()),
          maxFixAge: Duration(minutes: int.parse(_age.text.trim())),
        ),
      ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 14);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _firm,
              decoration: const InputDecoration(labelText: 'Firm name'),
            ),
            gap,
            TextFormField(
              controller: _tech,
              decoration: const InputDecoration(labelText: 'Technician name'),
            ),
            gap,
            TextFormField(
              controller: _prefix,
              decoration: const InputDecoration(
                labelText: 'Report number prefix',
                helperText: 'Up to 6 letters or digits, e.g. SR or AMC',
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'Checks printed on every report',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            const Text(
              'Name, work done, before and after photos and a signature are '
              'always required. These limits only decide what is flagged.',
            ),
            gap,
            TextFormField(
              controller: _radius,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Flag photos further from the site than (m)',
              ),
              validator: _range(10, 100000),
            ),
            gap,
            TextFormField(
              controller: _accuracy,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Flag GPS accuracy worse than (m)',
              ),
              validator: _range(5, 5000),
            ),
            gap,
            TextFormField(
              controller: _age,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Flag a location older than the photo by (min)',
              ),
              validator: _range(1, 240),
            ),
            const SizedBox(height: 24),
            FilledButton(onPressed: _save, child: const Text('Save')),
            const SizedBox(height: 24),
            const Text(
              'Everything stays on this phone. The app has no account and '
              'makes no network connection; reports leave only when you '
              'share them.',
            ),
          ],
        ),
      ),
    );
  }
}
