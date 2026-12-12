import 'package:flutter/material.dart';

import 'package:delivery/models/rider_profile.dart';

Color badgeColor(BadgeTone tone) => switch (tone) {
      BadgeTone.good => Colors.green,
      BadgeTone.warning => Colors.amber.shade800,
      BadgeTone.danger => Colors.red,
      BadgeTone.neutral => Colors.blueGrey,
    };

/// Rider details and driving licence (read-only).
class RiderDetailsCard extends StatelessWidget {
  final RiderProfile profile;

  const RiderDetailsCard({super.key, required this.profile});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final badge = profile.licenceBadge;
    final color = badgeColor(badge.tone);

    Widget row(IconData icon, String label, String? value) => ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon),
          title: Text(label),
          subtitle: Text(value ?? '—'),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Rider', style: theme.textTheme.titleMedium),
                row(Icons.badge, 'Name', profile.riderName),
                row(Icons.phone, 'Mobile', profile.mobile),
                row(Icons.two_wheeler, 'Default vehicle', profile.defaultVehicle),
                row(Icons.map, 'Zones', profile.zones.isEmpty ? null : profile.zones.join(', ')),
                row(Icons.verified, 'Verification', profile.verificationStatus),
              ],
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Driving licence', style: theme.textTheme.titleMedium)),
                    Chip(
                      key: const Key('licence-badge'),
                      label: Text(badge.label, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
                      backgroundColor: color.withValues(alpha: 0.12),
                      side: BorderSide(color: color),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                row(Icons.credit_card, 'Number', profile.licenceNumber),
                row(Icons.category, 'Class', profile.licenceClass),
                row(Icons.event, 'Expiry', profile.licenceExpiry),
                if (profile.licenceState == LicenceState.expired)
                  Text("You won't get new deliveries until your licence is renewed.",
                      style: TextStyle(color: color)),
                Text('Kept up to date by your Delivery Manager.', style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The rider's equipment (read-only).
class EquipmentSection extends StatelessWidget {
  final List<EquipmentItem> items;

  const EquipmentSection({super.key, required this.items});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Equipment', style: theme.textTheme.titleMedium),
            if (items.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('No equipment assigned to you.')),
            for (final e in items)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.inventory_2),
                title: Text(e.name),
                subtitle: Text([
                  e.type,
                  e.serialNumber == null ? e.code : '${e.code} · S/N ${e.serialNumber}',
                  e.holderLabel,
                ].where((s) => s.isNotEmpty).join('\n')),
                isThreeLine: true,
                trailing: Text(
                  e.condition,
                  style: TextStyle(color: e.isDamaged ? Colors.red : Colors.green, fontWeight: FontWeight.w600),
                ),
              ),
            Text('Report damage, loss or returns to the store.', style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
