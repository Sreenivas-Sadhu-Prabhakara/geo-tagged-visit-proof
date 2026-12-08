import 'package:flutter/material.dart';

import '../domain/geo.dart';
import '../domain/visit.dart';
import 'app_scope.dart';

/// The job card: who, where, what. Pops with the new visit's id.
class NewVisitScreen extends StatefulWidget {
  const NewVisitScreen({super.key});

  @override
  State<NewVisitScreen> createState() => _NewVisitScreenState();
}

class _NewVisitScreenState extends State<NewVisitScreen> {
  final _form = GlobalKey<FormState>();
  final _customer = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _site = TextEditingController();
  final _equipment = TextEditingController();
  final _complaint = TextEditingController();
  VisitType _type = VisitType.amc;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [
      _customer,
      _phone,
      _address,
      _site,
      _equipment,
      _complaint,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final site = _site.text.trim().isEmpty ? null : parseLatLng(_site.text);
    final visit = await VisitScope.read(context).openVisit(
      customerName: _customer.text,
      customerPhone: _phone.text,
      siteAddress: _address.text,
      siteLat: site?.lat,
      siteLng: site?.lng,
      equipment: _equipment.text,
      visitType: _type,
      complaint: _complaint.text,
    );
    if (mounted) Navigator.of(context).pop(visit.id);
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 14);
    return Scaffold(
      appBar: AppBar(title: const Text('New visit')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _customer,
              decoration: const InputDecoration(labelText: 'Customer name *'),
              textCapitalization: TextCapitalization.words,
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Customer name is needed' : null,
            ),
            gap,
            TextFormField(
              controller: _phone,
              decoration: const InputDecoration(labelText: 'Customer phone'),
              keyboardType: TextInputType.phone,
            ),
            gap,
            TextFormField(
              controller: _address,
              decoration: const InputDecoration(labelText: 'Site address'),
              maxLines: 2,
            ),
            gap,
            TextFormField(
              controller: _site,
              decoration: const InputDecoration(
                labelText: 'Site coordinates (optional)',
                hintText: '12.971600, 77.594600',
                helperText:
                    'From the job sheet or a maps link. Leave empty and the '
                    'check-in becomes the site.',
                helperMaxLines: 2,
              ),
              keyboardType: const TextInputType.numberWithOptions(
                signed: true,
                decimal: true,
              ),
              validator: (v) {
                final t = (v ?? '').trim();
                if (t.isEmpty) return null;
                return parseLatLng(t) == null
                    ? 'Write it as latitude, longitude'
                    : null;
              },
            ),
            gap,
            DropdownButtonFormField<VisitType>(
              initialValue: _type,
              decoration: const InputDecoration(labelText: 'Visit type'),
              items: [
                for (final t in VisitType.values)
                  DropdownMenuItem(value: t, child: Text(t.label)),
              ],
              onChanged: (t) => setState(() => _type = t ?? _type),
            ),
            gap,
            TextFormField(
              controller: _equipment,
              decoration: const InputDecoration(
                labelText: 'Equipment (make, model, serial)',
              ),
            ),
            gap,
            TextFormField(
              controller: _complaint,
              decoration: const InputDecoration(
                labelText: 'Complaint / reason for visit',
              ),
              maxLines: 3,
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: const Text('Start visit'),
            ),
          ],
        ),
      ),
    );
  }
}
