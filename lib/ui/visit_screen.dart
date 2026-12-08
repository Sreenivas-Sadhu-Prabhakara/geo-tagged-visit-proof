import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/visit_store.dart';
import '../domain/geo.dart';
import '../domain/proof_check.dart';
import '../domain/service_report.dart';
import '../domain/stamps.dart';
import '../domain/visit.dart';
import '../domain/visit_book.dart';
import 'app_scope.dart';
import 'signature_screen.dart';
import 'theme.dart';

/// One visit, top to bottom in the order the work happens: check in, before
/// photos, work done, after photos, signature, complete, share.
class VisitScreen extends StatefulWidget {
  const VisitScreen({required this.visitId, super.key});

  final String visitId;

  @override
  State<VisitScreen> createState() => _VisitScreenState();
}

class _VisitScreenState extends State<VisitScreen> {
  final _work = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _work.text =
        VisitScope.read(context).book.byId(widget.visitId)?.workDone ?? '';
  }

  @override
  void dispose() {
    _work.dispose();
    super.dispose();
  }

  void _say(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// Runs one hardware or disk step with the buttons locked, so a double tap
  /// cannot take two photos or seal twice.
  Future<void> _run(Future<String?> Function() step) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final msg = await step();
      if (msg != null && mounted) _say(msg);
    } on Exception catch (e) {
      if (mounted) _say('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = VisitScope.of(context);
    final v = store.book.byId(widget.visitId);
    if (v == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('This visit was deleted.')),
      );
    }
    final findings = store.findings(v);
    final sealed = v.isSealed;
    final offset = store.offset;
    const gap = SizedBox(height: 12);

    return Scaffold(
      appBar: AppBar(
        title: Text(v.reportNo),
        actions: [
          PopupMenuButton<String>(
            onSelected: (_) => _delete(store, v),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'delete', child: Text('Delete visit')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          _JobCard(visit: v),
          if (sealed) _SealCard(visit: v, offset: offset),
          _Section(
            step: 1,
            title: 'Check in',
            done: v.checkIn != null,
            child: v.checkIn != null
                ? Text(_fixText(v, v.checkIn!, offset))
                : sealed
                ? const Text('No check-in was recorded.')
                : OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _run(() => store.checkIn(v.id)),
                    icon: const Icon(Icons.my_location),
                    label: const Text('Check in here'),
                  ),
          ),
          _PhotoSection(
            step: 2,
            visit: v,
            stage: PhotoStage.before,
            busy: _busy,
            onTake: () => _run(() => store.addPhoto(v.id, PhotoStage.before)),
          ),
          _Section(
            step: 3,
            title: 'Work done',
            done: v.workDone.trim().isNotEmpty,
            child: sealed
                ? Text(v.workDone)
                : TextField(
                    key: const Key('work-done'),
                    controller: _work,
                    maxLines: 5,
                    minLines: 3,
                    decoration: const InputDecoration(
                      hintText:
                          'What was found, what was done, parts replaced, '
                          'advice given.',
                    ),
                    onChanged: (t) =>
                        store.edit(v.id, (x) => x.copyWith(workDone: t)),
                  ),
          ),
          _PhotoSection(
            step: 4,
            visit: v,
            stage: PhotoStage.after,
            busy: _busy,
            onTake: () => _run(() => store.addPhoto(v.id, PhotoStage.after)),
          ),
          _Section(
            step: 5,
            title: 'Customer signature',
            done: v.signature != null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (v.signature != null) ...[
                  AspectRatio(
                    aspectRatio: v.signature!.aspect.clamp(1.5, 4.0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: Colors.black26),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: CustomPaint(
                        painter: SignaturePainter(v.signature!.strokes),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${v.signature!.signerName} · '
                    '${formatStamp(v.signature!.signedAt, offset)}',
                  ),
                  gap,
                ],
                if (!sealed)
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => SignatureScreen(visitId: v.id),
                            ),
                          ),
                    icon: const Icon(Icons.draw_outlined),
                    label: Text(
                      v.signature == null
                          ? 'Get customer signature'
                          : 'Sign again',
                    ),
                  ),
              ],
            ),
          ),
          _Findings(findings: findings),
          gap,
          if (!sealed)
            FilledButton(
              onPressed: _busy || !canComplete(findings)
                  ? null
                  : () => _complete(store, v),
              child: const Text('Complete visit'),
            ),
          if (sealed) ...[
            FilledButton.icon(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      final ok = await store.shareReport(v.id);
                      return ok
                          ? 'Report handed off.'
                          : 'Not confirmed as sent. If it did go, tap '
                                '"Mark as sent".';
                    }),
              icon: const Icon(Icons.share),
              label: const Text('Share report (PDF)'),
            ),
            if (v.handoffs.isEmpty) ...[
              gap,
              OutlinedButton(
                onPressed: _busy ? null : () => store.markHandedOff(v.id),
                child: const Text('Mark as sent'),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Future<void> _complete(VisitStore store, Visit v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Complete this visit?'),
        content: const Text(
          'The photos, notes and signature will be sealed and cannot be '
          'changed afterwards.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Not yet'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Complete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async {
      try {
        await store.complete(v.id);
        return 'Visit completed and sealed.';
      } on CompletionRefused catch (e) {
        return e.toString();
      }
    });
  }

  Future<void> _delete(VisitStore store, Visit v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this visit?'),
        content: Text(
          'Its photos and signature are deleted from this phone. '
          '${v.handoffs.isEmpty && v.isSealed ? 'Its report has NOT been sent yet. ' : ''}'
          'This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Navigator.of(context).pop();
    await store.deleteVisit(v.id);
  }
}

String _fixText(Visit v, GeoFix f, Duration offset) {
  final d = distanceFromSite(v, f);
  return [
    formatStamp(f.at, offset),
    formatLatLng(f.lat, f.lng),
    if (f.accuracyM != null) '±${f.accuracyM!.round()} m',
    if (d != null && v.hasExplicitSite) '${formatDistance(d)} from site',
    if (f.mocked) 'MOCK LOCATION',
  ].join(' · ');
}

class _JobCard extends StatelessWidget {
  const _JobCard({required this.visit});
  final Visit visit;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final v = visit;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(v.customerName, style: t.titleLarge),
            const SizedBox(height: 4),
            Text(
              [
                v.visitType.label,
                if (v.equipment.isNotEmpty) v.equipment,
              ].join(' · '),
            ),
            if (v.siteAddress.isNotEmpty) Text(v.siteAddress),
            if (v.hasExplicitSite)
              Text('Site: ${formatLatLng(v.siteLat!, v.siteLng!)}'),
            if (v.customerPhone.isNotEmpty) Text(v.customerPhone),
            if (v.complaint.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('Complaint: ${v.complaint}'),
            ],
          ],
        ),
      ),
    );
  }
}

class _SealCard extends StatelessWidget {
  const _SealCard({required this.visit, required this.offset});
  final Visit visit;
  final Duration offset;

  @override
  Widget build(BuildContext context) {
    final intact = sealIntact(visit);
    return Card(
      color: (intact ? AppTheme.okInk : AppTheme.blockInk).withValues(
        alpha: 0.12,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Completed ${formatStamp(visit.completedAt!, offset)}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              intact
                  ? 'Sealed. Evidence digest '
                        '${visit.evidenceDigest!.substring(0, 16)}… matches.'
                  : 'The stored record no longer matches its digest.',
            ),
            Text(
              visit.handoffs.isEmpty
                  ? 'Report not sent yet.'
                  : 'Sent ${formatStamp(visit.handoffs.last, offset)}'
                        '${visit.handoffs.length > 1 ? ' (${visit.handoffs.length} times)' : ''}.',
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.step,
    required this.title,
    required this.done,
    required this.child,
  });

  final int step;
  final String title;
  final bool done;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 14,
                backgroundColor: done ? AppTheme.okInk : scheme.outlineVariant,
                child: done
                    ? const Icon(Icons.check, size: 16, color: Colors.white)
                    : Text('$step', style: const TextStyle(fontSize: 13)),
              ),
              const SizedBox(width: 10),
              Text(title, style: Theme.of(context).textTheme.titleMedium),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _PhotoSection extends StatelessWidget {
  const _PhotoSection({
    required this.step,
    required this.visit,
    required this.stage,
    required this.busy,
    required this.onTake,
  });

  final int step;
  final Visit visit;
  final PhotoStage stage;
  final bool busy;
  final VoidCallback onTake;

  @override
  Widget build(BuildContext context) {
    final photos = visit.photosOf(stage);
    return _Section(
      step: step,
      title: '${stage.label} photos',
      done: photos.isNotEmpty,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (photos.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in photos)
                  _PhotoThumb(key: ValueKey(p.id), visit: visit, photo: p),
              ],
            ),
          if (photos.isNotEmpty) const SizedBox(height: 10),
          if (!visit.isSealed)
            OutlinedButton.icon(
              onPressed: busy ? null : onTake,
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text('Take ${stage.label.toLowerCase()} photo'),
            ),
        ],
      ),
    );
  }
}

/// Loads its JPEG once from the phone, not on every rebuild.
class _PhotoThumb extends StatefulWidget {
  const _PhotoThumb({required this.visit, required this.photo, super.key});
  final Visit visit;
  final PhotoEvidence photo;

  @override
  State<_PhotoThumb> createState() => _PhotoThumbState();
}

class _PhotoThumbState extends State<_PhotoThumb> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    VisitScope.read(context).repository.readPhoto(widget.photo.fileName).then((
      b,
    ) {
      if (mounted) setState(() => _bytes = b);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.photo;
    final located = p.fix != null && p.fix!.isValid;
    return Semantics(
      button: true,
      label: '${p.stage.label} photo${located ? '' : ', no location'}',
      child: InkWell(
        onTap: () => _details(context),
        child: SizedBox(
          width: 104,
          height: 104,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: _bytes == null
                    ? const ColoredBox(color: Colors.black12)
                    : Image.memory(_bytes!, fit: BoxFit.cover),
              ),
              Positioned(
                right: 4,
                bottom: 4,
                child: Icon(
                  located ? Icons.location_on : Icons.location_off,
                  size: 20,
                  color: located ? Colors.white : AppTheme.warnInk,
                  shadows: const [Shadow(blurRadius: 4)],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _details(BuildContext context) async {
    final store = VisitScope.read(context);
    final v = widget.visit;
    final p = widget.photo;
    final caption = TextEditingController(text: p.caption);
    final fix = p.fix;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(p.stage.label),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_bytes != null) Image.memory(_bytes!),
              const SizedBox(height: 8),
              Text(formatStamp(p.capturedAt, store.offset)),
              Text(
                fix == null || !fix.isValid
                    ? 'No location'
                    : _fixText(v, fix, store.offset),
              ),
              const SizedBox(height: 4),
              SelectableText(
                'SHA-256 ${p.sha256}',
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              if (!v.isSealed)
                TextField(
                  controller: caption,
                  decoration: const InputDecoration(labelText: 'Caption'),
                )
              else if (p.caption.isNotEmpty)
                Text(p.caption),
            ],
          ),
        ),
        actions: [
          if (!v.isSealed)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'delete'),
              child: const Text('Delete photo'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'close'),
            child: Text(v.isSealed ? 'Close' : 'Done'),
          ),
        ],
      ),
    );
    final text = caption.text;
    caption.dispose();
    if (v.isSealed) return;
    if (action == 'delete') {
      await store.removePhoto(v.id, p.id);
    } else if (text.trim() != p.caption) {
      await store.setCaption(v.id, p.id, text);
    }
  }
}

class _Findings extends StatelessWidget {
  const _Findings({required this.findings});
  final List<Finding> findings;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Checks', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          if (findings.isEmpty)
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.verified, color: AppTheme.okInk),
              title: Text('Everything is in place.'),
            ),
          for (final f in findings)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(
                f.severity == Severity.blocker
                    ? Icons.block
                    : Icons.warning_amber_rounded,
                color: f.severity == Severity.blocker
                    ? AppTheme.blockInk
                    : AppTheme.warnInk,
              ),
              title: Text(f.message),
              subtitle: Text(
                f.severity == Severity.blocker
                    ? 'Needed to complete'
                    : 'Printed on the report',
              ),
            ),
        ],
      ),
    );
  }
}
