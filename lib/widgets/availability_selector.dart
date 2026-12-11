import 'package:flutter/material.dart';

import 'package:delivery/models/availability.dart';
import 'package:delivery/state/availability_controller.dart';

/// Available / On Break / Off duty switch for the home screen. Busy is shown
/// read-only because the server sets and clears it.
class AvailabilitySelector extends StatefulWidget {
  final AvailabilityController controller;

  const AvailabilitySelector({super.key, required this.controller});

  @override
  State<AvailabilitySelector> createState() => _AvailabilitySelectorState();
}

class _AvailabilitySelectorState extends State<AvailabilitySelector> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    final message = widget.controller.takeMessage();
    if (message != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final busyIndicator = c.saving || (c.loading && c.current != null);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('Availability', style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                if (busyIndicator)
                  const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              ],
            ),
            const SizedBox(height: 8),
            _body(c),
          ],
        ),
      ),
    );
  }

  Widget _body(AvailabilityController c) {
    final current = c.current;
    if (current == null) {
      if (c.loading) return const LinearProgressIndicator();
      return Row(
        children: [
          Expanded(child: Text(c.loadError ?? "Couldn't load availability")),
          TextButton(onPressed: c.load, child: const Text('Retry')),
        ],
      );
    }

    if (c.isBusy) {
      final job = current.currentDeliveryJob;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Chip(
            avatar: const Icon(Icons.delivery_dining, size: 18),
            label: Text(job == null ? AvailabilityStatus.busy.label : '${AvailabilityStatus.busy.label} · $job'),
          ),
          const Text('Changes automatically when the delivery ends.'),
        ],
      );
    }

    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<AvailabilityStatus>(
        showSelectedIcon: false,
        segments: [
          for (final s in AvailabilityStatus.selectable) ButtonSegment(value: s, label: Text(s.label)),
        ],
        selected: {c.shown!},
        onSelectionChanged: c.canChange ? (selection) => c.select(selection.first) : null,
      ),
    );
  }
}
