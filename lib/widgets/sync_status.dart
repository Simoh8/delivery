import 'package:flutter/material.dart';

import 'package:delivery/constants/job_actions.dart';
import 'package:delivery/services/outbox.dart';

/// App-bar status of the outbox: Offline · N pending, Syncing…, or a sync
/// problem. Hidden when everything is sent.
class SyncChip extends StatelessWidget {
  final Outbox outbox;

  const SyncChip({super.key, required this.outbox});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: outbox,
      builder: (context, _) {
        final (String text, Color color, Widget icon)? state = outbox.syncing
            ? (
                'Syncing…',
                Colors.blue,
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              )
            : outbox.problems.isNotEmpty
                ? ('Sync problem', Colors.red, const Icon(Icons.sync_problem, size: 16, color: Colors.red))
                : outbox.pendingCount > 0
                    ? (
                        '${outbox.offline ? 'Offline · ' : ''}${outbox.pendingCount} pending',
                        Colors.orange,
                        const Icon(Icons.cloud_off, size: 16, color: Colors.orange),
                      )
                    : null;
        if (state == null) return const SizedBox.shrink();
        final (text, color, icon) = state;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: ActionChip(
            key: const Key('sync-chip'),
            avatar: icon,
            label: Text(text, style: TextStyle(color: color, fontSize: 12)),
            visualDensity: VisualDensity.compact,
            onPressed: () => showSyncSheet(context, outbox),
          ),
        );
      },
    );
  }
}

/// What's queued, what was refused, and "Sync now".
Future<void> showSyncSheet(BuildContext context, Outbox outbox) => showModalBottomSheet<void>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: outbox,
        builder: (context, _) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(16),
            children: [
              Text('Sync', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              if (outbox.pendingCount == 0 && outbox.problems.isEmpty) const Text('Everything is saved.'),
              for (final item in outbox.pending)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.cloud_upload),
                  title: Text('${JobActions.styles[item.action]?.label ?? item.action} · ${item.job}'),
                  subtitle: const Text('Waiting to sync'),
                ),
              for (final problem in outbox.problems)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.error, color: Colors.red),
                  title: Text(problem.label),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  if (outbox.problems.isNotEmpty)
                    TextButton(onPressed: outbox.dismissProblems, child: const Text('Dismiss')),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: outbox.syncing || outbox.pendingCount == 0 ? null : outbox.sync,
                    icon: const Icon(Icons.sync),
                    label: const Text('Sync now'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
