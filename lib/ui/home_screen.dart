import 'package:flutter/material.dart';

import '../domain/stamps.dart';
import '../domain/visit.dart';
import 'app_scope.dart';
import 'new_visit_screen.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'visit_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = VisitScope.of(context);
    final visits = store.book.ordered;
    final outbox = store.book.outbox.length;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Visit Proof'),
        actions: [
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _newVisit(context),
        icon: const Icon(Icons.add),
        label: const Text('New visit'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          if (store.saveError != null)
            _Banner(text: store.saveError!, colour: AppTheme.blockInk),
          if (store.book.settings.technician.isEmpty)
            _Banner(
              text:
                  'Add your name and your firm in Settings; they are printed '
                  'on every report.',
              colour: AppTheme.warnInk,
            ),
          if (outbox > 0)
            _Banner(
              text:
                  '$outbox report${outbox == 1 ? '' : 's'} waiting to be sent. '
                  'Open each and tap "Share report" when you have signal.',
              colour: theme.colorScheme.primary,
            ),
          if (visits.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 64),
              child: Column(
                children: [
                  Icon(
                    Icons.home_repair_service_outlined,
                    size: 64,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 16),
                  Text('No visits yet', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 8),
                  const Text(
                    'Start a visit at the customer\'s door: check in, take '
                    'before and after photos, get a signature.',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          for (final status in VisitStatus.values) ...[
            if (visits.any((v) => v.status == status))
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 20, 4, 6),
                child: Text(
                  _statusTitle(status),
                  style: theme.textTheme.titleMedium,
                ),
              ),
            for (final v in visits.where((v) => v.status == status))
              Card(
                child: ListTile(
                  minVerticalPadding: 12,
                  title: Text(v.customerName),
                  subtitle: Text(
                    '${v.reportNo} · ${v.visitType.label} · '
                    '${formatShort(v.createdAt, store.offset)}\n'
                    '${v.photosOf(PhotoStage.before).length} before · '
                    '${v.photosOf(PhotoStage.after).length} after · '
                    '${v.signature == null ? 'not signed' : 'signed'}',
                  ),
                  isThreeLine: true,
                  trailing: Icon(_statusIcon(status)),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => VisitScreen(visitId: v.id),
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  static String _statusTitle(VisitStatus s) => switch (s) {
    VisitStatus.open => 'In progress',
    VisitStatus.awaitingHandoff => 'Completed - waiting to send',
    VisitStatus.handedOff => 'Sent',
  };

  static IconData _statusIcon(VisitStatus s) => switch (s) {
    VisitStatus.open => Icons.edit_note,
    VisitStatus.awaitingHandoff => Icons.outbox_outlined,
    VisitStatus.handedOff => Icons.done_all,
  };

  Future<void> _newVisit(BuildContext context) async {
    final id = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const NewVisitScreen()));
    if (id == null || !context.mounted) return;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => VisitScreen(visitId: id)));
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.text, required this.colour});

  final String text;
  final Color colour;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      border: Border.all(color: colour, width: 1.5),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(text),
  );
}
