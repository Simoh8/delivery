import 'package:flutter/material.dart';

import 'package:delivery/constants/job_status.dart';
import 'package:delivery/models/delivery_run.dart';
import 'package:delivery/models/order.dart';

/// One Delivery Run on Home: status, vehicle, progress, amount to collect and
/// its stops in order.
class RunCard extends StatelessWidget {
  final DeliveryRun run;
  final void Function(OrderItemModel stop) onOpenStop;

  const RunCard({super.key, required this.run, required this.onOpenStop});

  static Color _runColor(String status) => switch (status) {
        'In Progress' => Colors.blue,
        'Completed' => Colors.green,
        _ => Colors.orange,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(run.id, style: theme.textTheme.titleMedium)),
                Chip(
                  label: Text(run.status),
                  backgroundColor: _runColor(run.status).withValues(alpha: 0.15),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            Text([if (run.vehicle != null) run.vehicle!, run.date].join(' · '), style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: run.progress, minHeight: 6, borderRadius: BorderRadius.circular(3)),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(child: Text(run.progressLabel)),
                if (run.codTotal > 0) Text('Collect ${run.codLabel}', style: theme.textTheme.titleSmall),
              ],
            ),
            const Divider(),
            for (final stop in run.stops) _stopTile(context, stop),
          ],
        ),
      ),
    );
  }

  Widget _stopTile(BuildContext context, OrderItemModel stop) {
    final style = JobStatus.of(stop.status);
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(radius: 14, child: Text('${stop.stopSequence ?? '–'}')),
      title: Text(stop.customerName),
      subtitle: Text(
        [stop.deliveryAddress, if (stop.codExpected > 0) 'Collect ${stop.codLabel}'].join('\n'),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(style.icon, color: style.color, size: 18),
          const SizedBox(width: 4),
          Text(stop.pendingSync ? '${style.label} · pending' : style.label,
              style: TextStyle(color: style.color, fontSize: 12)),
        ],
      ),
      onTap: () => onOpenStop(stop),
    );
  }
}
